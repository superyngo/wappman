#!/bin/bash
# Audit reproductions; runs inside a container. W = script under test.
W=/repo/wappman
new() { T=$(mktemp -d); export XDG_CONFIG_HOME=$T/c XDG_STATE_HOME=$T/s; mkdir -p $T/c/wappman; C=$T/c/wappman; S=$T/s/wappman; echo; echo "##### $*"; }
printf '#!/bin/bash\necho up $$\nexec sleep 1000\n' > /tmp/app; printf '#!/bin/bash\nexit 3\n' > /tmp/bad
printf '#!/bin/bash\nsleep 7777\n' > /tmp/wrapper; printf '#!/bin/bash\nsleep 1\nexit 1\n' > /tmp/slowcrash
printf '#!/bin/bash\nwhile :; do echo tick; sleep 0.2; done\n' > /tmp/ticker
chmod +x /tmp/app /tmp/bad /tmp/wrapper /tmp/slowcrash /tmp/ticker
q() { timeout 60 $W "$@" >$T/out 2>&1 </dev/null; echo "rc($*)=$?"; }

new "E1 released v1.0.6 template: config then start"
EDITOR=true /rel/wappman-v1.0.6/wappman config a >/dev/null; sed -i 's|^APP_EXEC=.*|APP_EXEC=/tmp/app|' $C/a.conf
/rel/wappman-v1.0.6/wappman start a 2>&1 | head -5; echo "rc=${PIPESTATUS[0]}"

new "E2 config leakage across 'all' (minimal confs, README style)"
echo 'APP_EXEC=/tmp/app
HEALTH_CHECK_INTERVAL=0
CRASH_COMMAND="echo A-crash"' > $C/a.conf
echo 'APP_EXEC=/tmp/ticker
HEALTH_CHECK_INTERVAL=0' > $C/b.conf
q start all; cat $T/out | grep -E '═══ |ERROR|started|WARN'; find $S -name '*.pid'
q status b; grep -E 'State dir|Status' $T/out | head -2
q status all; cat $T/out
q stop all
new "E2b conf without APP_EXEC inherits previous service"
echo 'APP_EXEC=/tmp/app
STATE_DIR=$XDG_STATE_HOME/A
HEALTH_CHECK_INTERVAL=0' > $C/a.conf; echo 'STATE_DIR=$XDG_STATE_HOME/B' > $C/b.conf
q start all; grep -E '═══ |ERROR|Application started' $T/out; pgrep -fa 'sleep 1000'; q stop all

new "E3 health-detected crash: CRASH_COMMAND + state"
cat > $C/a.conf <<X
APP_EXEC=$T/flip
HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0
CRASH_RESTART_MAX=2
CRASH_COMMAND='touch $T/CRASH_FIRED'
X
cp /tmp/app $T/flip; q start a; cp /tmp/bad $T/flip2; mv $T/flip2 $T/flip; kill $(cat $S/a/state/app.pid); sleep 6
ls $T/CRASH_FIRED 2>&1; cat $S/a/state/app.state; tail -5 $S/logs/wappman_a.log; q status all; cat $T/out

new "E4 CRASH_RESTART_MAX=0 documented unlimited"
echo "APP_EXEC=/tmp/bad
HEALTH_CHECK_INTERVAL=1" > $C/a.conf; q start a; sleep 4; grep -cE 'start app|starting app' $S/logs/wappman_a.log; q status all; tail -1 $T/out
new "E4b CRASH_RESTART_MAX=2 with app that dies after 1s"
echo "APP_EXEC=/tmp/slowcrash
HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0
CRASH_RESTART_MAX=2" > $C/a.conf; q start a; sleep 15; grep -c 'start app' $S/logs/wappman_a.log; q stop a

new "E5 stale PID file kills unrelated process"
echo "APP_EXEC=/tmp/app" > $C/a.conf; sleep 5555 & V=$!; mkdir -p $S/a/state; echo $V > $S/a/state/app.pid
q start a; grep ERROR $T/out; q stop a; sleep .2; kill -0 $V 2>/dev/null && echo "victim alive" || echo "VICTIM KILLED"

new "E6 stop leaves children of wrapper"
echo "APP_EXEC=/tmp/wrapper
HEALTH_CHECK_INTERVAL=0" > $C/a.conf; q start a; q stop a; pgrep -fa 'sleep 7777'; pkill -f 'sleep 7777'

new "E7 start holds caller's pipe"
echo "APP_EXEC=/tmp/app" > $C/a.conf; time (timeout 8 bash -c "$W start a | cat >/dev/null"; echo "rc=$? (124=hung)"); 
echo "stop latency:"; sed -i '$a HEALTH_CHECK_INTERVAL=120' $C/a.conf; q stop a; q start a; time q stop a; grep Force $T/out; pgrep -fa 'sleep 120'

new "E8 log-rotate on running app"
echo "APP_EXEC=/tmp/ticker
HEALTH_CHECK_INTERVAL=0" > $C/a.conf; q start a; sleep 1; q log-rotate a; sleep 2; wc -c $S/logs/*; q stop a

new "E9 APP_LOG_FILE='' merge"
echo 'APP_EXEC=/tmp/app
APP_LOG_FILE=""
HEALTH_CHECK_INTERVAL=0' > $C/a.conf; q start a; grep -E 'App (log|output)' $T/out; q stop a

new "E10 restart-app all on failing app; preflight abort in all"
for s in a b; do echo "APP_EXEC=$T/$s
STATE_DIR=$T/$s.st
HEALTH_CHECK_INTERVAL=0
RESTART_MIN_INTERVAL=0" > $C/$s.conf; cp /tmp/app $T/$s; done
q start all; for s in a b; do cp /tmp/bad $T/x; mv $T/x $T/$s; done
# a watcher-less service must still look "running": app alive
q restart-app all; grep -E '═══ |restarted|WARN|ERROR' $T/out
new "E10b first service preflight failure in 'start all'"
for s in a b; do echo "APP_EXEC=/tmp/app
STATE_DIR=$T/$s.st
HEALTH_CHECK_INTERVAL=0" > $C/$s.conf; done; mkdir -p $T/logs; echo "STATE_DIR=/proc/nope" >> $C/a.conf
q start all; grep -E '═══ |ERROR|started' $T/out

new "E11 debounce: restart-app right after start"
echo "APP_EXEC=/tmp/app
RESTART_MIN_INTERVAL=30
RESTART_COMMAND='touch $T/HOOK'
HEALTH_CHECK_INTERVAL=0" > $C/a.conf; q start a; p=$(cat $S/a/state/app.pid); q restart-app a; cat $T/out; [ $p = $(cat $S/a/state/app.pid) ] && echo "SAME PID (not restarted)"; ls $T/HOOK; q stop a

new "E12 success check with exit / hang"
echo "APP_EXEC=/tmp/app
HEALTH_CHECK_INTERVAL=0
SUCCESS_CHECK_COMMAND='exit 1'" > $C/a.conf; q start a; cat $T/out; cat $S/a/state/app.state; pgrep -fa 'sleep 1000'; q stop a
sed -i "s/'exit 1'/'sleep 999'/" $C/a.conf; echo STOP_TIMEOUT=2 >> $C/a.conf; timeout 8 $W start a >/dev/null 2>&1; echo "hang rc=$? (124=hung)"; q stop a

new "E13 watcher: relative path, special chars, reported pids"
cd $T; echo x > w.cfg; echo y > 'a&b.cfg'
echo "APP_EXEC=/tmp/app
RESTART_MIN_INTERVAL=0
HEALTH_CHECK_INTERVAL=1
WATCH_FILES='w.cfg $T/a&b.cfg'" > $C/a.conf; q start a; sleep 1; echo z >> w.cfg; sleep 2; echo "restarts after relative-path edit: $(grep -c 'restarted successfully' $S/logs/wappman_a.log)"
echo z >> 'a&b.cfg'; sleep 3; echo "restarts after abs edit: $(grep -c 'restarted successfully' $S/logs/wappman_a.log)"
echo "health.pid=$(cat $S/a/state/health.pid) logged/state=$(grep ^PID $S/a/state/health.state)"; cat $S/a/state/inotify.state; q stop a; pgrep -a inotifywait; cd /

new "E14 service named logs + del scope"
EDITOR=true $W config logs >/dev/null; EDITOR=true $W config other >/dev/null; mkdir -p $S/logs; echo keep > $S/logs/wappman_other.log
sed -i 's|^APP_EXEC=.*|APP_EXEC=/tmp/app|' $C/*.conf; script -qec "$W del logs" /dev/null <<< y | tail -4; ls $S/logs 2>&1
new "E15 perms"; echo "APP_EXEC=/tmp/app
APP_ARGS='--token S3CRET'
HEALTH_CHECK_INTERVAL=0" > $C/a.conf; EDITOR=true $W config p >/dev/null; q start a; ls -l $C/p.conf $S/logs/*; grep -c S3CRET $S/logs/wappman_a.log; q stop a
new "E16 concurrent restart-app"
echo "APP_EXEC=/tmp/app
RESTART_MIN_INTERVAL=0
HEALTH_CHECK_INTERVAL=0" > $C/a.conf; pkill -f 'sleep 1000'; sleep .5; q start a; for i in 1 2 3; do $W restart-app a >/dev/null 2>&1 & done; sleep 7; echo "app instances: $(pgrep -fc 'sleep 1000')"; q stop a; echo "after stop: $(pgrep -fc 'sleep 1000')"
