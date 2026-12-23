#!/bin/bash
# lib/state.sh - State directory management
#
# Provides: init_state_dir(), with_lock(), state_files(), read_state(), write_state()
# Depends on: STATE_DIR (global)

init_state_dir() {
  mkdir -p "$STATE_DIR" 2>/dev/null || {
    echo "ERROR: Failed to create state directory: $STATE_DIR"
    exit 1
  }
  # Whoever can read the lock can hold it. Older versions made it readable
  : >> "$STATE_DIR/lock"
  chmod 600 "$STATE_DIR/lock"
}

# Run a function while holding the service's lock. $1 is how to wait for it, as an option of flock:
# -x forever, -n not at all, -w60 a minute. Returns 75 if the lock is still busy then.
# A group, not a subshell: the function must see its own $BASHPID and set variables.
# Whatever outlives the function (app, monitors) or runs long needs 9>&-, or it keeps the lock.
with_lock() {
  local wait="$1"
  shift
  { flock "$wait" 9 || return 75; "$@"; } 9>"$STATE_DIR/lock"
}

# List wappman's own files in STATE_DIR, except the lock. The folder may hold files of others too.
state_files() {
  local file
  for file in "$STATE_DIR"/{app,health,inotify}.{pid,id,state,state.tmp*}; do
    [ ! -f "$file" ] || echo "$file"
  done
}

read_state() {
  local component="$1"
  local key="$2"
  local state_file="$STATE_DIR/${component}.state"
  
  if [ -f "$state_file" ]; then
    grep "^${key}=" "$state_file" 2>/dev/null | cut -d= -f2- || echo ""
  else
    echo ""
  fi
}

write_state() {
  local component="$1"
  shift
  local state_file="$STATE_DIR/${component}.state"
  local temp_file="${state_file}.tmp.$BASHPID"
  
  # Remove existing temp file if present
  [ -f "$temp_file" ] && rm -f "$temp_file"
  
  # Read existing state
  if [ -f "$state_file" ]; then
    cp "$state_file" "$temp_file"
  else
    : > "$temp_file"
  fi
  
  # Update key-value pairs
  for pair in "$@"; do
    local key="${pair%%=*}"
    local value="${pair#*=}"
    
    { grep -v "^${key}=" "$temp_file" || true; echo "${key}=${value}"; } > "${temp_file}.2"
    mv "${temp_file}.2" "$temp_file"
  done
  
  # Atomic write
  mv "$temp_file" "$state_file"
}
