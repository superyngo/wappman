W=/repo/wappman
printf '#!/bin/bash\nexec sleep 1000\n' > /tmp/app; chmod +x /tmp/app
t() { # label, WATCH_FILES, RESTART_FILE, edit cmd ; cwd=$T
  T=$(mktemp -d); export XDG_CONFIG_HOME=$T/c XDG_STATE_HOME=$T/s; mkdir -p $T/c/wappman $T/d; cd $T; touch w.cfg d/x.cfg "d/a&b.cfg" "d/p|q.cfg"
  printf 'APP_EXEC=/tmp/app\nHEALTH_CHECK_INTERVAL=0\nRESTART_MIN_INTERVAL=%s\nWATCH_FILES="%s"\nRESTART_FILE="%s"\n' "${5:-0}" "${2//@/$T}" "${3//@/$T}" > c/wappman/a.conf
  $W start a >/dev/null 2>&1 </dev/null; sleep 1; eval "$4"; sleep 3
  echo "$1: restarts=$(grep -c 'restarted successfully' s/wappman/logs/wappman_a.log)"
  grep -E 'LAST_EVENT' s/wappman/a/state/inotify.state | sed 's/^/    /'; $W stop a >/dev/null 2>&1; }
t "absolute path" "@/d/x.cfg" "" 'echo z >> d/x.cfg'
t "restart file" "" "@/d/trig" 'touch d/trig'
t "bare relative w.cfg" "w.cfg" "" 'echo z >> w.cfg'
t "same dir as '.' and absolute" "./w.cfg @/w.cfg" "" 'echo z >> w.cfg'
t "ampersand, 2 edits" "@/d/a&b.cfg" "" 'echo z >> "d/a&b.cfg"; sleep 3; echo z >> "d/a&b.cfg"'
t "2nd edit inside 10s debounce" "@/d/x.cfg" "" 'sleep 10; echo 1 >> d/x.cfg; sleep 3; echo 2 >> d/x.cfg' 10
