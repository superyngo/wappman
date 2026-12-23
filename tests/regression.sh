#!/usr/bin/env bash
# Usage: tests/regression.sh [path-to-wappman]
# One check per fixed bug, named after its row in docs/plan/BACKLOG.md. Linux only.
set -uo pipefail

wappman="$(readlink -f "${1:-$(dirname "$0")/../wappman}")"
root="$(mktemp -d)"
failed=0
victims=()

# Every case gets its own config and state directories.
new_case() {
    tmp="$root/$1"
    export XDG_CONFIG_HOME="$tmp/config" XDG_STATE_HOME="$tmp/state"
    conf="$XDG_CONFIG_HOME/wappman"
    mkdir -p "$conf"
    # A script, not a link to sleep: Ubuntu 26.04's sleep refuses to run under another name
    printf '#!/bin/sh\nexec sleep 300\n' >"$tmp/app"
    chmod +x "$tmp/app"
}

# Output goes to a file: the monitors keep stdout open, so a pipe would hang.
run() { timeout 60 "$wappman" "$@" >"$tmp/out" 2>&1 </dev/null; }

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
        XDG_CONFIG_HOME="$dir/config" XDG_STATE_HOME="$dir/state" timeout 60 "$wappman" stop all >/dev/null 2>&1 </dev/null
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
            touch -d '1 hour ago' "$dir/$proc.pid"
        elif [ -f "$dir/$proc.id" ]; then
            sed -i "s/^[0-9]*/$!/" "$dir/$proc.id"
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
run stop a
check "T4: a service started by an older version can be stopped" not alive "$pid"
run start a
run stop a
run clean a
check "T4: clean leaves no files" test -z "$(ls -A "$(state a)")"

exit "$failed"
