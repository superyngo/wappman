#!/usr/bin/env bash
# Usage: tests/smoke.sh [path-to-wappman]
# A config generated from the template must start, report running, and stop.
set -euo pipefail

wappman="${1:-$(dirname "$0")/../wappman}"
tmp="$(mktemp -d)"
export XDG_CONFIG_HOME="$tmp/config" XDG_STATE_HOME="$tmp/state"
conf="$XDG_CONFIG_HOME/wappman/smoke.conf"

cleanup() {
    "$wappman" stop smoke >/dev/null 2>&1 || true
    rm -rf "$tmp"
}
trap cleanup EXIT

fail() {
    echo "FAIL: $1" >&2
    cat "$tmp/out" >&2
    exit 1
}

expect_status() {
    "$wappman" status smoke >"$tmp/out" 2>&1 || true
    grep -Eq "Status:[[:space:]]+$1" "$tmp/out" || fail "status is not $1"
}

EDITOR=true "$wappman" config smoke >"$tmp/out" 2>&1 </dev/null || fail "config"
sed -i.bak 's|^APP_EXEC=.*|APP_EXEC=/bin/sleep|; s|^APP_ARGS=.*|APP_ARGS=300|' "$conf"

# Output goes to a file: the monitors keep stdout open, so a pipe would hang.
"$wappman" start smoke >"$tmp/out" 2>&1 </dev/null || fail "start"
expect_status running
"$wappman" stop smoke >"$tmp/out" 2>&1 </dev/null || fail "stop"
expect_status stopped
echo "PASS: $wappman"
