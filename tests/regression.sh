#!/usr/bin/env bash
# Usage: tests/regression.sh [path-to-wappman]
# One check per fixed bug, named after its row in docs/plan/BACKLOG.md. On macOS, checks of the file watcher
# and of other things that only Linux has are skipped, and listed as such.
set -uo pipefail

wappman="$(readlink -f "${1:-$(dirname "$0")/../wappman}")"
root="$(cd "$(mktemp -d)" && pwd -P)"
failed=0
victims=()
linux=false
[ "$(uname -s)" != Linux ] || linux=true

# The same tools on Linux and macOS
limit() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; } # seconds, command...
new_session() { exec perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' "$@"; } # only with &: $! is the session
lock_fd() { perl -e 'open(F, ">&=", $ARGV[0]) && flock(F, 2) or exit 1' "$1"; }
is_free() { perl -e 'open(F, ">>", $ARGV[0]) && flock(F, 6) or exit 1' "$1"; } # a lock file
mode() { perl -e 'printf "%o\n", (stat $ARGV[0])[2] & 07777' "$1"; }
an_hour_old() { perl -e '$t = time - 3600; utime $t, $t, @ARGV' "$1"; }
lines() { awk 'END { print NR }'; }
processes() { pgrep -f "$1" | lines; }
open_file() { # pid, file descriptor
    if $linux; then readlink "/proc/$1/fd/$2"; else lsof -a -p "$1" -d "$2" -Fn | sed -n 's/^n//p'; fi
}
terminal() { # seconds, shell command: run it as the only command of a terminal, which closes when it ends
    if $linux; then limit "$1" script -qec "$2" /dev/null; else limit "$1" script -q /dev/null /bin/sh -c "$2"; fi
}
watch() { ! $linux || echo "WATCH_FILES=$1"; }
# macOS inspects a new program for 0.3 s when it first runs, longer than wappman waits to see whether an app dies.
# Changing the content later does not repeat that.
first_run() { printf '#!/bin/sh\n' >"$1"; chmod +x "$1"; "$1"; }
skip() { echo "skip  $1 (Linux only)"; }

# Every case gets its own config and state directories.
new_case() {
    tmp="$root/$1"
    export XDG_CONFIG_HOME="$tmp/config" XDG_STATE_HOME="$tmp/state"
    conf="$XDG_CONFIG_HOME/wappman"
    mkdir -p "$conf"
    first_run "$tmp/app"
    # A script, not a link to sleep: Ubuntu 26.04's sleep refuses to run under another name
    printf '#!/bin/sh\nexec sleep 300\n' >"$tmp/app"
    chmod +x "$tmp/app"
}

# Output goes to a file, so that a monitor that keeps stdout open (T10) cannot hang the other checks.
run() { limit 60 "$wappman" "$@" >"$tmp/out" 2>&1 </dev/null; }

service() { # name, extra config lines
    printf 'APP_EXEC=%s/app\nHEALTH_CHECK_INTERVAL=0\n%s\n' "$tmp" "${2:-}" >"$conf/$1.conf"
}

state() { echo "$XDG_STATE_HOME/wappman/$1/state"; }
pid_of() { cat "$(state "$1")/${2:-app}.pid" 2>/dev/null; }
runs() { run status "$1"; grep -A1 '^Application:' "$tmp/out" | grep -q 'running'; }

check() { # description, command...
    local what="$1"
    shift
    if "$@"; then
        echo "ok    $what"
    else
        echo "FAIL  $what"
        sed 's/^/      | /' "$tmp/out"
        failed=1
    fi
}
not() { ! "$@"; }
alive() { kill -0 "$@" 2>/dev/null; }

cleanup() {
    local dir
    for dir in "$root"/*/; do
        XDG_CONFIG_HOME="$dir/config" XDG_STATE_HOME="$dir/state" limit 60 "$wappman" stop all >/dev/null 2>&1 </dev/null
    done
    [ "${#victims[@]}" -eq 0 ] || kill "${victims[@]}" 2>/dev/null
    rm -rf "$root"
}
trap cleanup EXIT

new_case T2
service a "CRASH_COMMAND='touch $tmp/hook-a'"
service b
check "T2: start all starts every service" run start all
check "T2: first service runs" runs a
check "T2: second service runs" runs b
run stop b
run status all
check "T2: status all shows the stopped service as stopped" grep -Eq '^b +🔴 stopped' "$tmp/out"
run stop all
service b "APP_EXEC=/bin/false
STATE_DIR=$tmp/b"
run start all
check "T2: a service does not run another service's hook" not test -e "$tmp/hook-a"

new_case T2-broken
echo 'HEALTH_CHECK_INTERVAL=0' >"$conf/a.conf"
service b
check "T2: start all reports a broken config" not run start all
check "T2: a broken config does not stop the next service" runs b
run status all
check "T2: status all lists a broken config" grep -Eq '^a .*n/a' "$tmp/out"
check "T2: status all goes on after a broken config" grep -Eq '^b +🟢 running' "$tmp/out"

new_case T16
service a "STATE_DIR=/dev/null/state"
service b
check "T16: start all reports a failed preflight" not run start all
check "T16: a failed preflight does not stop the next service" runs b

new_case T3
service a "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0
CRASH_RESTART_MAX=2
CRASH_COMMAND='echo fired >>$tmp/hook'"
run start a
rm "$tmp/app"
kill "$(pid_of a)"
for _ in $(seq 20); do
    grep -qs '^STATUS=stopped' "$(state a)/health.state" && break
    sleep 1
done
check "T3: crash hook runs once" test "$(cat "$tmp/hook" 2>/dev/null)" = fired
check "T3: app is marked crashed" grep -q '^STATUS=crashed' "$(state a)/app.state"
check "T3: health checker is marked stopped" grep -q '^STATUS=stopped' "$(state a)/health.state"
check "T3: health.pid is gone" not test -e "$(state a)/health.pid"

# Leave PID files behind as after a hard kill, with every recorded PID now owned by an unrelated process.
# "old" also drops the .id files, as left by v1.0.7 and earlier.
recycle_pids() {
    local dir proc old
    dir="$(state a)"
    sleep 1 # start times have a resolution of 10 ms
    first=${#victims[@]}
    for proc in app health inotify; do
        old="$(pid_of a "$proc")"
        [ -n "$old" ] || continue
        kill -9 "$old"
        sleep 300 &
        victims+=("$!")
        echo "$!" >"$dir/$proc.pid"
        if [ "$1" = old ]; then
            rm -f "$dir/$proc.id"
            an_hour_old "$dir/$proc.pid"
        elif [ -f "$dir/$proc.id" ]; then
            sed -i.bak "s/^[0-9]*/$!/" "$dir/$proc.id"
        fi
    done
}
victims_alive() { alive "${victims[@]:first}" && [ "$(jobs -rp | wc -l)" -eq "${#victims[@]}" ]; }

for kind in new old; do
    new_case "T4-$kind"
    service a "HEALTH_CHECK_INTERVAL=60"
    run start a
    recycle_pids "$kind"
    check "T4 ($kind): status does not trust a reused PID" not runs a
    run stop a
    check "T4 ($kind): stop leaves unrelated processes alone" victims_alive
    run start a
    recycle_pids "$kind"
    check "T4 ($kind): start works after a reused PID" run start a
    check "T4 ($kind): unrelated processes survive start" victims_alive
done

new_case T4-upgrade
service a
run start a
rm -f "$(state a)"/*.id
pid="$(pid_of a)"
check "T4: a service started by an older version is seen as running" runs a
echo "$pid  " >"$(state a)/app.id"
check "T38: also one started by v1.0.8 on macOS" runs a
rm "$(state a)/app.id"
run stop a
check "T4: a service started by an older version can be stopped" not alive "$pid"
run start a
run stop a
run clean a
check "T4: clean leaves nothing but the lock" test "$(ls -A "$(state a)")" = lock

# The app counts its starts, dies at once while $tmp/bad exists, and follows $tmp/plan if there is one.
counting_app() { # shell code run at each start
    cat >"$tmp/app" <<APP
#!/bin/bash
echo x >>'$tmp/starts'
[ ! -e '$tmp/bad' ] || exit 1
${1:-}
while :; do sleep 0.2; done
APP
}
starts() { lines <"$tmp/starts"; }
hooks() { cat "$tmp/hook" 2>/dev/null | lines; }
copies() { processes "$tmp/app"; }
is() { # actual, expected: like test, but says what it got
    [ "$1" = "$2" ] || { echo "got '$1', expected '$2'" >>"$tmp/out"; return 1; }
}
wait_for() { # seconds, command...
    local tries="$(($1 * 5))"
    shift
    while [ "$tries" -gt 0 ]; do
        "$@" && return
        sleep 0.2
        tries=$((tries - 1))
    done
    return 1
}
status_is() { grep -qs "^STATUS=$1" "$(state a)/app.state"; }
at_once() { # command: three callers at the same time
    local _ pids=()
    for _ in 1 2 3; do
        limit 60 "$wappman" "$1" a >>"$tmp/out" 2>&1 </dev/null &
        pids+=("$!")
    done
    wait "${pids[@]}"
}

for round in 1 2 3; do
    for command in start restart-app; do
        new_case "T6-$command-$round"
        counting_app
        service a "RESTART_MIN_INTERVAL=0"
        [ "$command" = start ] || run start a
        at_once "$command"
        check "T6: three $command at once leave one copy ($round)" is "$(copies)" 1
        check "T6: three $command at once print no file errors ($round)" not grep -q -E 'No such file|File exists' "$tmp/out"
        run stop a
        check "T6: stop leaves no copy after three $command ($round)" is "$(copies)" 0
    done
done

new_case T6-stop
counting_app
service a "RESTART_MIN_INTERVAL=0
RESTART_DELAY=3"
run start a
limit 60 "$wappman" restart-app a >/dev/null 2>&1 </dev/null &
restart=$!
sleep 1
check "T6: the lock is held during a restart" not is_free "$(state a)/lock"
run stop a
wait "$restart"
sleep 1
check "T6: stop during a restart leaves no copy" is "$(copies)" 0

new_case T6-health
counting_app "[ ! -e '$tmp/once' ] || { rm '$tmp/once'; exit 1; }"
service a "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0
RESTART_DELAY=2
CRASH_RESTART_MAX=3"
run start a
touch "$tmp/once"
run restart-app a
sleep 4
check "T6: a health check does not join a running restart" is "$(starts)" 3
check "T6: the running app does not hold the lock" is_free "$(state a)/lock"

new_case T6-hook
counting_app
service a "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0
STOP_TIMEOUT=5
CRASH_RESTART_MAX=1
CRASH_COMMAND='rm -f $tmp/bad; $wappman start a >$tmp/hook-out 2>&1 </dev/null; echo \$? >$tmp/hook'"
run start a
touch "$tmp/bad"
kill "$(pid_of a)"
wait_for 15 test -s "$tmp/hook"
sleep 2
check "T6: a crash hook can start the service again" is "$(cat "$tmp/hook" 2>/dev/null)" 0
check "T6: the service started by the hook runs" is "$(copies)" 1
check "T6: the service started by the hook has a health checker" alive "$(pid_of a health)"

new_case T5-unlimited
counting_app
service a "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0
CRASH_RESTART_MAX=0
CRASH_COMMAND='echo x >>$tmp/hook'"
run start a
touch "$tmp/bad"
kill "$(pid_of a)"
sleep 8
check "T5: 0 keeps retrying" test "$(starts)" -ge 5
check "T5: the crash hook runs once per outage" is "$(hooks)" 1
shows_restarting() { run status all; grep -Eq '^a .*restarting' "$tmp/out"; }
# It says stopped for a moment during each attempt
check "T5: status all shows restarting" wait_for 5 shows_restarting
rm "$tmp/bad"
check "T5: 0 recovers when the app can start again" wait_for 5 runs a
touch "$tmp/bad"
kill "$(pid_of a)"
sleep 2
run stop a
check "T5: stop works while retrying" not alive "$(pid_of a health)"
was="$(starts)"
sleep 2
check "T5: no more retries after stop" is "$(starts)" "$was"

new_case T5-start
counting_app
service a "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0
CRASH_COMMAND='echo x >>$tmp/hook'"
touch "$tmp/bad"
check "T5: start reports an app that does not start" not run start a
check "T5: the hook runs once for a failed start" is "$(hooks)" 1
rm "$tmp/bad"
check "T5: a failed start is retried in the background" wait_for 5 runs a

new_case T5-no-health
counting_app
service a
touch "$tmp/bad"
run start a
check "T5: without health checks a failed start is final" status_is crashed

# Dies 1 s after each start. The second interval is longer than CRASH_RESET_AFTER: the time until the health check
# notices must not count as uptime.
for interval in 1 3; do
    new_case "T5-limit-$interval"
    counting_app "sleep 0.7; exit 1"
    service a "HEALTH_CHECK_INTERVAL=$interval
RESTART_MIN_INTERVAL=0
CRASH_RESTART_MAX=2
CRASH_RESET_AFTER=2
RESTART_COMMAND='echo x >>$tmp/restarts'
CRASH_COMMAND='echo x >>$tmp/hook'"
    run start a
    check "T5: an app that dies slowly ends as crashed (interval $interval)" wait_for 15 status_is crashed
    check "T5: it was restarted twice (interval $interval)" is "$(starts)" 3
    sleep 1
    check "T5: it runs the crash hook once (interval $interval)" is "$(hooks)" 1
    check "T5: it runs RESTART_COMMAND once per restart (interval $interval)" is "$(lines <"$tmp/restarts")" 2
done

new_case T5-reset
counting_app
service a "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0
CRASH_RESTART_MAX=1
CRASH_RESET_AFTER=2"
run start a
for _ in 1 2 3; do
    kill "$(pid_of a)"
    sleep 6
done
check "T5: the count resets after a stable time" is "$(starts)" 4
check "T5: the app still runs" runs a

new_case T5-first-start
counting_app
service a "CRASH_RESTART_MAX=2"
touch "$tmp/bad"
run start a
check "T5: start makes one attempt and two retries" is "$(starts)" 3

new_case T32
counting_app
service a "CRASH_RESTART_MAX=2
SUCCESS_CHECK_COMMAND=false
CRASH_COMMAND='echo x >>$tmp/hook'"
run start a
check "T32: a failing success check runs the crash hook once" is "$(hooks)" 1
check "T32: after all retries" is "$(starts)" 3

new_case T9
counting_app
service a "HEALTH_CHECK_INTERVAL=1
SUCCESS_CHECK_COMMAND='exit 1'
CRASH_RESTART_MAX=1"
check "T9: exit in the success check is a failed check" not run start a
check "T9: the app is marked crashed" status_is crashed
service b "CRASH_RESTART_MAX=1
SUCCESS_CHECK_TIMEOUT=1
SUCCESS_CHECK_COMMAND='sleep 30'"
SECONDS=0
run start b
check "T9: a hanging success check is a failed check" grep -q '^STATUS=crashed' "$(state b)/app.state"
check "T9: it ends after the timeout" test "$SECONDS" -lt 15
service c "SUCCESS_CHECK_COMMAND='test \"\$WAPPMAN_SERVICE_NAME\" = c'"
check "T9: a good success check passes" run start c
service d "MY_URL=ok
export MY_URL
SUCCESS_CHECK_COMMAND='test \"\$MY_URL\" = ok'"
check "T9: the success check sees exported config variables" run start d

# The app is a wrapper script: the real program is its child, which notes a stop signal in $tmp/term.
wrapper_app() { # how the wrapper runs $tmp/child, shell code at the start of the child
    printf '#!/bin/bash\n%s\n' "$1" >"$tmp/app"
    first_run "$tmp/child"
    cat >"$tmp/child" <<CHILD
#!/bin/bash
trap 'echo x >>"$tmp/term"; exit' TERM
${2:-}
while :; do sleep 0.2; done
CHILD
    chmod +x "$tmp/child"
}
children() { processes "$tmp/child"; }

new_case T7
wrapper_app "$tmp/child
true"
service a RESTART_MIN_INTERVAL=0
run start a
run restart-app a
check "T7: restart-app leaves one child" is "$(children)" 1
run stop a
check "T7: stop leaves no child of a wrapper script" is "$(children)" 0
check "T7: the children were asked to stop" is "$(cat "$tmp/term" 2>/dev/null | lines)" 2

if $linux; then
    new_case T7-group
    wrapper_app "perl -e 'setpgrp; exec @ARGV' $tmp/child
true"
    service a
    run start a
    run stop a
    check "T7: stop finds a child with its own process group" is "$(children)" 0
else
    skip "T7: stop finds a child with its own process group"
fi

new_case T7-stubborn
wrapper_app "$tmp/child & wait" "trap '' TERM"
service a STOP_TIMEOUT=1
run start a
run stop a
check "T7: a child that ignores the stop signal is killed" is "$(children)" 0

new_case T7-crash
wrapper_app "$tmp/child & wait"
service a "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0"
run start a
first="$(pid_of a)"
kill -9 "$first"
restarted() { [ "$(pid_of a)" != "$first" ] && runs a; }
check "T7: the health checker restarts a dead wrapper" wait_for 10 restarted
check "T7: its old child is gone" is "$(children)" 1
run stop a

new_case T7-dead-wrapper
wrapper_app "$tmp/child & wait"
service a
run start a
kill -9 "$(pid_of a)"
check "T7: clean refuses while a child is left" not run clean a
run start a
check "T7: start removes the child of a dead wrapper" is "$(children)" 1
kill -9 "$(pid_of a)"
run stop a
check "T7: stop finds the child of a dead wrapper" is "$(children)" 0
check "T7: and counts it" grep -q 'Stopped 1 component' "$tmp/out"

new_case T7-exits
wrapper_app "$tmp/child &"
service a CRASH_RESTART_MAX=1
run start a
check "T7: a failed start leaves no child" is "$(children)" 0

# app.pid holds the ID of a dead process, whose session now belongs to somebody else
new_case T7-stranger
wrapper_app true
service a
run start a
new_session bash -c "'$tmp/child' & wait" &
stranger=$!
disown
sleep 0.5
echo "$stranger" >"$(state a)/app.pid"
kill -9 "$stranger"
run stop a
check "T7: stop leaves a stranger's process alone" is "$(children)" 1
pkill -9 -f "$tmp/child"

# Older versions start the app in the session of the shell that called them
new_case T7-upgrade
service a
run start a
run stop a
new_session bash -c "('$tmp/app' & echo \$! >'$(state a)/app.pid'); sleep 100" &
caller=$!
victims+=("$caller")
sleep 0.5
rm -f "$(state a)/app.id"
pid="$(pid_of a)"
run stop a
check "T7: stop ends an app started by an older version" not alive "$pid"
check "T7: but not the shell that started it" alive "$caller"

for command in restart restart-app; do
    new_case "T7-self-$command"
    counting_app "[ \"\$(wc -l <'$tmp/starts')\" -gt 1 ] || { sleep 1; '$wappman' $command a >'$tmp/self' 2>&1; }"
    service a RESTART_MIN_INTERVAL=0
    run start a
    started_twice() { [ "$(starts)" = 2 ] && runs a; }
    check "T7: an app can $command itself" wait_for 10 started_twice
done

new_case T7-no-shebang
printf '[[ $1 == "x y" ]] && while :; do sleep 0.2; done\n' >"$tmp/app"
service a "APP_ARGS='\"x y\"'"
run start a
check "T7: a script without #! still runs in bash" runs a

# del asks for confirmation, so it needs a terminal
del() { # name, answer
    (sleep 1; echo "${2:-y}"; sleep 1) | terminal 60 "'$wappman' del $1" >"$tmp/out" 2>&1
}
own_folder() { # a folder with files of the user, some named like state files
    mkdir -p "$tmp/mine/sub"
    touch "$tmp/mine/"{notes.txt,mysql.pid,user.id,game.state} "$tmp/mine/sub/deep.txt"
}
own_files='game.state mysql.pid notes.txt sub user.id'
files_in() { ls -A "$1" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }

new_case T11-default
service a
service b
run start a
run stop a
run start b
run stop b
touch "$XDG_STATE_HOME/wappman/logs/wappman_a.2026-01-01.log" "$XDG_STATE_HOME/wappman/logs/app_a.2026-01-01.12.log"
before="$(cd "$tmp" && find . | sort)"
del a n
check "T11: del without a yes deletes nothing" is "$(cd "$tmp" && find . | sort)" "$before"
del a
check "T11: del removes the config" not test -e "$conf/a.conf"
check "T11: del removes the state folder" not test -e "$XDG_STATE_HOME/wappman/a"
check "T11: del removes only its own logs" is "$(files_in "$XDG_STATE_HOME/wappman/logs")" "app_b.log wappman_b.log"
check "T11: del leaves the other service alone" test -f "$(state b)/app.state"
check "T28: del without a terminal fails" not run del b
check "T28: and does not suggest -y" not grep -q -e '-y' "$tmp/out"
check "T28: and deletes nothing" test -f "$conf/b.conf"

new_case T11-folder
own_folder
service a "STATE_DIR=$tmp/mine"
run start a
run stop a
touch "$tmp/mine/app.state.tmp" "$tmp/mine/health.state.tmp.12"
run clean a
check "T11: clean removes only wappman's files" is "$(files_in "$tmp/mine")" "${own_files/ mysql/ lock mysql}"
own_folder
run start a
run stop a
del a
check "T11: del keeps other files in the state folder" is "$(files_in "$tmp/mine")" "$own_files"
check "T11: del keeps its subfolders" test -f "$tmp/mine/sub/deep.txt"
check "T11: del says that the folder stays" grep -q "Kept: *$tmp/mine" "$tmp/out"
check "T11: del still removes the config" not test -e "$conf/a.conf"

new_case T11-link
own_folder
ln -s "$tmp/mine" "$tmp/link"
service a "STATE_DIR=$tmp/link/"
run start a
run stop a
del a
check "T11: del keeps other files behind a link" is "$(files_in "$tmp/mine")" "$own_files"

new_case T11-parent
service a "STATE_DIR=$XDG_STATE_HOME/wappman"
service b
run start b
del a
check "T11: del keeps the state of a service in a subfolder" runs b
check "T11: del keeps the logs in a subfolder" test -f "$XDG_STATE_HOME/wappman/logs/wappman_b.log"

new_case T11-logs
for name in logs web; do
    EDITOR=true run config "$name"
    sed -i.bak "s|^APP_EXEC=.*|APP_EXEC=$tmp/app|" "$conf/$name.conf"
    run start "$name"
    run stop "$name"
done
del logs
check "T11: del of a service named logs keeps other logs" is "$(files_in "$XDG_STATE_HOME/wappman/logs")" "app_web.log wappman_web.log"

# b names the same files in another way
new_case T11-shared
mkdir "$tmp/shared"
ln -s "$tmp/shared" "$tmp/link"
service a "MANAGER_LOG_FILE=$tmp/shared/m.log
STATE_DIR=$tmp/shared/state"
service b "APP_LOG_FILE=$tmp/link/m.log
STATE_DIR=$tmp/link/state/"
echo 'exit 1' >"$conf/c.conf"
run start b
run stop b
touch "$tmp/shared/m.2026-01-01.log"
del a
check "T11: del keeps a log of another service" is "$(files_in "$tmp/shared")" "m.2026-01-01.log m.log state"
check "T11: del keeps the state files of another service" test -f "$tmp/shared/state/app.state"
check "T11: del says who uses them" is "$(grep -c "Kept: .*'b'" "$tmp/out")" 2
check "T11: del warns about a config it cannot read" grep -q "WARNING: .*'c'" "$tmp/out"
check "T11: del removes the rest" not test -e "$conf/a.conf"

# An app that prints numbered lines
printer() {
    printf '#!/bin/bash\nwhile sleep 0.02; do echo "line $((++i))"; done\n' >"$tmp/app"
}
prints_to() { limit 5 bash -c 'until grep -qs "^line" "$0"; do sleep 0.1; done' "$1"; }
printed() { cat "$logs"/* | grep '^line' | sort -u | lines; }
last_line() { cat "$logs"/* | sed -n 's/^line //p' | sort -n | tail -1; }

new_case T8
logs="$XDG_STATE_HOME/wappman/logs"
printer
service a
run start a
prints_to "$logs/app_a.log"
run log-rotate a
check "T8: app output reaches the current log after log-rotate" prints_to "$logs/app_a.log"
check "T8: the old output is in the dated log" prints_to "$logs/app_a.$(date +%F).log"
run log-rotate a
check "T8: a second log-rotate rotates again" prints_to "$logs/app_a.$(date +%F).1.log"
mv "$logs/app_a.$(date +%F).log" "$logs/app_a.2020-01-01.log"
run log-rotate a
check "T8: log-rotate deletes a log past retention" not test -e "$logs/app_a.2020-01-01.log"
check "T8: the app does not write to a deleted log" is "$(open_file "$(pid_of a)" 1)" "$logs/app_a.log"
echo 'not empty, or it is not rotated' >>"$logs/wappman_a.log"
"$wappman" log a >"$tmp/follow" 2>&1 </dev/null &
follow=$!
victims+=("$follow")
sleep 0.5
run log-rotate a
sleep 1.5
echo 'new line' >>"$logs/wappman_a.log"
sleep 1.5
check "T8: wappman log keeps following after log-rotate" grep -q 'new line' "$tmp/follow"

new_case T8-one-file
logs="$tmp/logs"
printer
service a "MANAGER_LOG_FILE=$logs/a.log
APP_LOG_FILE=$logs/a.log"
run start a
prints_to "$logs/a.log"
run log-rotate a
check "T8: the same with one file for both logs" prints_to "$logs/a.log"

new_case T8-link
mkdir "$tmp/real"
touch "$tmp/real/a.log"
ln -s "$tmp/real/a.log" "$tmp/a.log"
printer
service a "APP_LOG_FILE=$tmp/a.log"
run start a
prints_to "$tmp/a.log"
run log-rotate a
check "T8: a log that is a link stays one" test -L "$tmp/a.log"

# Two services that share a log
new_case T8-parallel
logs="$tmp/logs"
printer
service a "APP_LOG_FILE=$logs/app.log"
service b "APP_LOG_FILE=$logs/app.log"
run start a
for _ in 1 2 3 4 5; do
    sleep 0.3
    pids=()
    for name in a a a b b; do
        limit 60 "$wappman" log-rotate "$name" >>"$tmp/out" 2>&1 </dev/null &
        pids+=("$!")
    done
    wait "${pids[@]}"
done
run stop a
check "T8: simultaneous rotations lose nothing" is "$(printed)" "$(last_line)"

# A file size limit stands in for a full disk
new_case T8-full
logs="$XDG_STATE_HOME/wappman/logs"
printer
service a
run start a
prints_to "$logs/app_a.log"
run stop a
before="$(cat "$logs/app_a.log")"
(trap '' XFSZ; ulimit -f 0; "$wappman" log-rotate a 2>&1 </dev/null; echo "rc=$?") | cat >"$tmp/out"
check "T8: a failed copy gives an error code" grep -qx 'rc=1' "$tmp/out"
check "T8: a failed copy keeps the log" is "$(cat "$logs/app_a.log")" "$before"
check "T8: a failed copy leaves no partial file" is "$(files_in "$logs")" "app_a.log wappman_a.log"

# Runs wappman with its output read through a pipe; fails if the reader has to wait for the monitors
piped() { limit 15 bash -c '"$0" "$@" 2>&1 | cat' "$wappman" "$@" >"$tmp/out" </dev/null; }
in_terminal() { terminal 20 "'$wappman' $*" >"$tmp/out" 2>&1 </dev/null; sleep 1; }

new_case T10
touch "$tmp/watched"
service health "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0"
service bad "APP_EXEC=/bin/false
HEALTH_CHECK_INTERVAL=1
CRASH_RESTART_MAX=0"
check "T10: start with a health checker returns to a reader" piped start health
check "T10: the health checker runs after that" alive "$(pid_of health health)"
check "T10: restart-monitor returns to a reader" piped restart-monitor health
check "T10: restart returns to a reader" piped restart health
kill -9 "$(pid_of health health)"
check "T10: restart-app that starts a dead monitor returns to a reader" piped restart-app health
check "T10: that monitor runs" alive "$(pid_of health health)"
if $linux; then
    service watch "WATCH_FILES=$tmp/watched"
    check "T10: start with a file watcher returns to a reader" piped start watch
    check "T10: the file watcher runs after that" alive "$(pid_of watch inotify)"
else
    skip "T10: the same with a file watcher"
fi
check "T10: start of an app that fails returns to a reader" piped start bad
run stop bad
kill -9 "$(pid_of health health)"
rm -r "$XDG_STATE_HOME/wappman/logs"
run restart-monitor health
check "T10: a monitor starts without a log folder" alive "$(pid_of health health)"

new_case T33
touch "$tmp/watched"
service a "HEALTH_CHECK_INTERVAL=1
$(watch "$tmp/watched")"
in_terminal start a
check "T33: the app runs after its terminal closed" runs a
check "T33: the health checker runs after its terminal closed" alive "$(pid_of a health)"
if $linux; then
    check "T33: the file watcher runs after its terminal closed" alive "$(pid_of a inotify)"
else
    skip "T33: the file watcher runs after its terminal closed"
fi

new_case T15
service a "RESTART_MIN_INTERVAL=60
RESTART_COMMAND='echo x >>$tmp/hook'"
run start a
pid="$(pid_of a)"
check "T15: restart-app within the minimum interval gives an error code" not run restart-app a
check "T15: and says that nothing was restarted" grep -q '^ERROR: Not restarted' "$tmp/out"
check "T15: restart-app all reports it too" not run restart-app all
check "T15: a skipped restart does not run RESTART_COMMAND" is "$(hooks)" 0
check "T15: a skipped restart leaves the app alone" is "$(pid_of a)" "$pid"
sed -i.bak 's/^RESTART_MIN_INTERVAL=.*/RESTART_MIN_INTERVAL=1/' "$conf/a.conf"
sleep 1
check "T15: restart-app works after the interval" run restart-app a
check "T15: it runs RESTART_COMMAND once" is "$(hooks)" 1
check "T15: it replaces the app" not is "$(pid_of a)" "$pid"

new_case T14
counting_app
service a "HEALTH_CHECK_INTERVAL=60
RESTART_MIN_INTERVAL=0
CRASH_RESTART_MAX=1"
run start a
touch "$tmp/bad"
check "T14: restart-app all gives an error code after a failed restart" not run restart-app all
check "T14: and reports the failure" grep -q '^ERROR: Failed to restart' "$tmp/out"
check "T14: and no success" not grep -q '^Application restarted' "$tmp/out"
run status a
check "T27: status shows a crashed app as crashed" grep -q '^  Status:   crashed' "$tmp/out"

new_case T17
touch "$tmp/watched"
service a "HEALTH_CHECK_INTERVAL=977
$(watch "$tmp/watched")"
run start a
sleep 0.5
check "T23: the state file has the PID of the health checker" grep -qx "PID=$(pid_of a health)" "$(state a)/health.state"
if $linux; then
    check "T23: the log has the PID of the file watcher" grep -q "inotify watcher started (pid=$(pid_of a inotify)," "$XDG_STATE_HOME/wappman/logs/wappman_a.log"
else
    skip "T23: the log has the PID of the file watcher"
fi
run stop a
check "T17: stop does not have to kill the health checker" not grep -q 'Force killing' "$tmp/out"
check "T17: stop leaves no sleep behind" is "$(processes 'sleep 977')" 0

# The app is then a child of the health checker
new_case T17-app
counting_app
service a "HEALTH_CHECK_INTERVAL=1
RESTART_MIN_INTERVAL=0"
run start a
kill "$(pid_of a)"
restarted() { [ "$(starts)" = 2 ] && status_is running; }
wait_for 10 restarted
checker="$(pid_of a health)"
kill "$checker"
check "T17: the health checker ends" wait_for 3 not alive "$checker"
check "T17: an app that it restarted runs on" alive "$(pid_of a)"

if $linux; then
    new_case T19
    counting_app
    touch "$tmp/watched"
    service a "RESTART_MIN_INTERVAL=0
    WATCH_FILES=watched
    RESTART_FILE=trigger"
    (cd "$tmp" && run start a)
    sleep 1
    echo x >"$tmp/watched"
    started() { [ "$(starts)" = "$1" ] && status_is running; }
    check "T19: a watched file without a folder triggers a restart" wait_for 10 started 2
    sleep 0.5
    echo x >"$tmp/trigger"
    check "T19: so does a restart file without a folder" wait_for 10 started 3
else
    skip "T19: watched files without a folder"
fi

new_case T20
logs="$XDG_STATE_HOME/wappman/logs"
printer
service a 'APP_LOG_FILE=""'
service b 'APP_LOG_FILE=""'
run start a
check "T20: an empty APP_LOG_FILE sends app output to the manager log" prints_to "$logs/wappman_a.log"
run stop a
check "T20: there is no app log" is "$(files_in "$logs")" wappman_a.log
# del must not look for logs with an empty name
mkdir "$tmp/folder"
touch "$tmp/folder/.2026-01-01"
(cd "$tmp/folder" && del a)
check "T20: del works when another service has no app log either" not test -e "$conf/a.conf"
(cd "$tmp/folder" && del b)
check "T20: del works for the only service" not test -e "$conf/b.conf"
check "T20: del keeps other files in the current folder" test -e "$tmp/folder/.2026-01-01"

new_case T21
keeps_value() ( # what write_state stored is what read_state returns
    STATE_DIR="$tmp"
    . "$(dirname "$wappman")/lib/state.sh"
    write_state x "KEY=old" "OTHER=1"
    write_state x "KEY=$1"
    is "$(read_state x KEY)" "$1" && is "$(read_state x OTHER)" 1
)
check "T21: state keeps a value with &" keeps_value 'a&b'
check "T21: state keeps a value with |" keeps_value 'a|b'
check "T21: state keeps a value with a backslash" keeps_value 'a\1b\n'

# The app notes what is in the watched file at each start
reader() { # extra config lines, shell code run at each start
    echo v1 >"$tmp/watched"
    counting_app "cat '$tmp/watched' >>'$tmp/read'
${2:-}"
    service a "WATCH_FILES=$tmp/watched
RESTART_FILE=$tmp/trigger
$1"
    run start a
    sleep 0.5
}
has_read() { is "$(paste -sd' ' "$tmp/read")" "$1"; }

if $linux; then
    new_case T18
    reader "RESTART_MIN_INTERVAL=3
    RESTART_COMMAND='echo x >>$tmp/hook'"
    for i in 2 3 4; do echo "v$i" >"$tmp/watched"; sleep 0.2; done
    check "T18: a change within the minimum interval restarts the app later" wait_for 10 has_read "v1 v4"
    sleep 1
    echo x >"$tmp/trigger"
    sleep 0.5
    check "T18: a restart file stays until its restart" test -e "$tmp/trigger"
    check "T18: a restart file within the interval restarts the app later" wait_for 10 has_read "v1 v4 v4"
    check "T18: the restart file is gone after that" wait_for 5 not test -e "$tmp/trigger"
    sleep 4
    check "T18: several changes give one restart" has_read "v1 v4 v4"
    check "T18: and run RESTART_COMMAND once" is "$(hooks)" 2
    echo v5 >"$tmp/watched"
    wait_for 10 has_read "v1 v4 v4 v5"
    sleep 0.5
    echo v6 >"$tmp/watched"
    sleep 0.5
    run stop a
    sleep 4
    check "T18: stop also ends a restart that waits" has_read "v1 v4 v4 v5"
else
    skip "T18: a change within the minimum interval"
fi

if $linux; then
    new_case T18-delay
    reader "RESTART_MIN_INTERVAL=3
    RESTART_DELAY=2"
    sleep 3
    echo v2 >"$tmp/watched"
    sleep 1
    echo v3 >"$tmp/watched"
    wait_for 10 has_read "v1 v3"
    sleep 7
    check "T18: a change that the app has already read gives no second restart" has_read "v1 v3"
    echo v4 >"$tmp/watched"
    sleep 1
    echo v5 >"$tmp/watched"
    wait_for 10 has_read "v1 v3 v5"
    sleep 1
    echo v4 >"$tmp/watched"
    check "T18: going back to the content before that restarts the app" wait_for 10 has_read "v1 v3 v5 v4"
else
    skip "T18: a change during the restart delay"
fi

if $linux; then
    new_case T18-own
    reader "RESTART_MIN_INTERVAL=2" "(sleep 1; echo own >'$tmp/watched') &"
    sleep 10
    check "T18: an app that writes its own watched file is not restarted forever" has_read "v1 own"
else
    skip "T18: an app that writes its own watched file"
fi

logs() { echo "$XDG_STATE_HOME/wappman/logs"; }

new_case T22
umask 022
EDITOR=true run config a
check "T22: only the owner can read a new config" is "$(mode "$conf/a.conf")" 600
printf '#!/bin/sh\necho x >"%s/by-app"\nexec sleep 300\n' "$tmp" >"$tmp/app"
service a "APP_ARGS='--token SECRET1'
SUCCESS_CHECK_COMMAND='echo x >$tmp/by-hook; : SECRET2'
RESTART_MIN_INTERVAL=0"
mkdir -p "$(state a)"
touch "$(state a)/lock"
run start a
check "T22: only the owner can read new logs" is "$(mode "$(logs)/wappman_a.log") $(mode "$(logs)/app_a.log")" "600 600"
check "T22: only the owner can open the lock, also one from an older version" is "$(mode "$(state a)/lock")" 600
check "T22: files that the app and hooks create keep their normal mode" is "$(mode "$tmp/by-app") $(mode "$tmp/by-hook")" "644 644"
check "T22: the start is in the log" grep -q 'start app: ' "$(logs)/wappman_a.log"
check "T22: arguments and the check command are not" not grep -q SECRET "$(logs)/wappman_a.log"
chmod 640 "$(logs)/wappman_a.log"
run log-rotate a
run restart-app a
check "T22: a log keeps a mode that was set by hand" is "$(mode "$(logs)/wappman_a.log")" 640
rm -r "$(logs)"
run restart-app a
check "T22: logs that were deleted come back as private" is "$(mode "$(logs)/wappman_a.log") $(mode "$(logs)/app_a.log")" "600 600"

if $linux; then
    new_case T36
    reader "RESTART_MIN_INTERVAL=6"
    sleep 1
    echo v2 >"$tmp/watched"
    sleep 1
    run restart-monitor a
    check "T36: a restart that waits is not forgotten by restart-monitor" wait_for 12 has_read "v1 v2"
    sleep 7
    check "T36: and is done only once" has_read "v1 v2"
    run restart-monitor a
    sleep 2
    check "T36: restart-monitor alone gives no restart" has_read "v1 v2"
    echo v3 >"$tmp/watched"
    wait_for 10 has_read "v1 v2 v3"
    sleep 1
    echo v4 >"$tmp/watched"
    sleep 1
    run stop a
    run restart-monitor a
    sleep 8
    check "T36: stop also ends a restart that restart-monitor would take over" has_read "v1 v2 v3"
else
    skip "T36: restart-monitor while a restart waits"
fi

new_case T34
service a "$(watch "$tmp/app")"
sed -i.bak 's/^HEALTH_CHECK_INTERVAL=0/HEALTH_CHECK_INTERVAL=60/' "$conf/a.conf"
printf '#!/bin/sh\nls /dev/fd >"%s/fds"\nexec sleep 300\n' "$tmp" >"$tmp/app"
holding() { ( lock_fd 7; exec 12<"$tmp/app"; run "$@" ) 7>"$tmp/caller-lock"; } # a caller with a lock and another open file
holding start a
check "T34: a lock held by the caller of start is free afterwards" is_free "$tmp/caller-lock"
check "T34: the app gets no other open files" not grep -Eqx '7|9|12' "$tmp/fds"
holding restart-monitor a
check "T34: also after restart-monitor" is_free "$tmp/caller-lock"
run status a
check "T34: app and monitors run" is "$(grep -c 'running ' "$tmp/out")" "$($linux && echo 3 || echo 2)"

new_case T35
counting_app
service a "RESTART_MIN_INTERVAL=5
RESTART_COMMAND='echo x >>$tmp/hook; sleep 1'"
run start a
sleep 5
at_once restart-app
check "T35: three restart-app at once restart the app once" is "$(starts)" 2
check "T35: and run RESTART_COMMAND once" is "$(hooks)" 1
run stop a
service a "RESTART_MIN_INTERVAL=0
RESTART_COMMAND='echo x >>$tmp/hook; sleep 1'"
run start a
at_once restart-app
check "T35: without an interval, each restart has its own hook" is "$(starts) $(hooks)" "6 4"
check "T35: nothing is left of the restarts" not test -e "$(state a)/restart.pid"
run stop a
service a "RESTART_MIN_INTERVAL=0
RESTART_COMMAND='echo x >>$tmp/hook; $wappman restart-app a; $wappman status a >$tmp/from-hook'"
run start a
check "T35: a hook that asks for a restart does not block the restart" run restart-app a
check "T35: it is refused" is "$(starts) $(hooks)" "8 5"
check "T35: a hook can call wappman" grep -q 'Status:   running' "$tmp/from-hook"
service a "RESTART_MIN_INTERVAL=0
RESTART_COMMAND='$wappman stop a'"
run restart-app a
check "T35: a hook can stop the service" not runs a
check "T35: the stopped app is not started again" is "$(starts)" 8

new_case T35-hook-killed
counting_app
service a "RESTART_MIN_INTERVAL=0
RESTART_COMMAND='sleep 4'"
run start a
"$wappman" restart-app a >/dev/null 2>&1 </dev/null &
sleep 1
kill -9 "$!"
wait "$!" 2>/dev/null
check "T35: a restart that was killed does not block the next" run restart-app a
check "T35: which restarts the app" is "$(starts)" 2

new_case T31
run --version
check "T31: --version prints the version" grep -Eqx 'wappman [0-9]+\.[0-9]+\.[0-9]+' "$tmp/out"

if $linux; then
    new_case T37
    counting_app
    echo 1 >"$tmp/watched"
    service a "RESTART_MIN_INTERVAL=0
    WATCH_FILES=$tmp/watched"
    run start a
    sleep 1
    echo 2 >"$tmp/watched"
    check "T37: a changed file restarts the app" wait_for 10 restarted
    run restart-monitor a
    run stop a
    check "T37: ending the watcher writes only log lines" not grep -v '^\[' "$XDG_STATE_HOME/wappman/logs/wappman_a.log"
else
    skip "T37: the log after the watcher ends"
fi

# Bash 3.2 and macOS lack these. Nothing but this check sees them on Linux
new_case T38
used() { grep -nE 'mapfile|readarray|BASHPID|(declare|local) -[An]|(^|[^[:alnum:]_:=])(flock|setsid|timeout) +["$0-9-]' "$wappman" "$(dirname "$wappman")"/lib/*.sh | grep -v ':[0-9]*: *#' >"$tmp/out"; }
check "T38: no command or syntax that macOS lacks" not used
timed() { # expected exit code, arguments of limit_time
    local expected="$1" rc=0
    shift
    ( . "$(dirname "$wappman")/lib/hooks.sh"; limit_time "$@" ) >"$tmp/out" 2>&1 </dev/null || rc=$?
    is "$rc" "$expected"
}
check "T38: a time limit keeps the exit code" timed 7 5 0 sh -c 'exit 7'
check "T38: 0 is no time limit" timed 0 0 0 sleep 1
check "T38: 124 after the limit, also for a child" timed 124 1 0 sh -c 'sleep 988 & wait'
check "T38: which is gone then" is "$(processes 'sleep 988')" 0
check "T38: 137 if it ignores the signal" timed 137 1 1 sh -c 'trap "" TERM; sleep 988; sleep 988'
locks_out() { # an old wappman may still run: its lock and ours must exclude each other
    ( . "$(dirname "$wappman")/lib/state.sh"; exec 9>"$tmp/lock"; lock_fd 9 -n; ! lock_fd 8 "$1" 8>"$tmp/lock" ) &&
        { ! $linux || (exec 9>"$tmp/lock"; flock -n 9; . "$(dirname "$wappman")/lib/state.sh"; ! lock_fd 8 "$1" 8>"$tmp/lock"); }
}
check "T38: a lock that is taken is not given out twice" locks_out -n
check "T38: also after waiting for a second" locks_out -w1

exit "$failed"
