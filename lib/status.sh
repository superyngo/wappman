#!/bin/bash
# lib/status.sh - Status checking utilities
#
# Provides: save_pid(), live_pid(), is_running(), get_uptime()
# Depends on: STATE_DIR (global)

# PID, boot ID and start time (clock ticks since boot): together they identify one process
process_id() {
  local pid="$1" boot="" stat=""
  local -a fields=()
  read -r boot 2>/dev/null < /proc/sys/kernel/random/boot_id || true
  read -r -d '' stat 2>/dev/null < "/proc/$pid/stat" || true
  # The process name may contain spaces and parentheses; start time is the 20th field after it
  read -r -a fields <<< "${stat##*) }"
  echo "$pid $boot ${fields[19]:-}"
}

# Record a component's PID, plus an .id file that tells it from a later process with the same PID
save_pid() {
  local proc="$1" pid="$2"
  process_id "$pid" > "$STATE_DIR/${proc}.id"
  echo "$pid" > "$STATE_DIR/${proc}.pid"
}

# Print a component's PID, only if that process is alive and is the one that was recorded
live_pid() {
  local pid_file="$STATE_DIR/$1.pid"
  local pid saved
  pid=$(cat "$pid_file" 2>/dev/null || true)
  if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
    return 1
  fi

  saved=$(cat "$STATE_DIR/$1.id" 2>/dev/null || true)
  if [ "${saved%% *}" = "$pid" ]; then
    [ "$saved" = "$(process_id "$pid")" ] || return 1
  else
    # Recorded by v1.0.7 or older, without an .id: a process younger than its PID file is another one
    local file_age process_age
    file_age=$(( $(date +%s) - $(stat -c %Y "$pid_file" 2>/dev/null || date +%s) ))
    process_age=$(ps -o etimes= -p "$pid" 2>/dev/null || true)
    [ "$(( ${process_age:-$file_age} + 2 ))" -ge "$file_age" ] || return 1
  fi
  echo "$pid"
}

is_running() {
  for proc in app health inotify; do
    if live_pid "$proc" > /dev/null; then
      return 0
    fi
  done
  return 1
}

get_uptime() {
  local start_time="$1"
  
  if [ -z "$start_time" ] || [ "$start_time" = "0" ]; then
    echo "N/A"
    return
  fi
  
  local now
  now=$(date +%s)
  local uptime=$((now - start_time))
  
  local hours=$((uptime / 3600))
  local minutes=$(( (uptime % 3600) / 60 ))
  local seconds=$((uptime % 60))
  
  if [ "$hours" -gt 0 ]; then
    echo "${hours}h ${minutes}m ${seconds}s"
  elif [ "$minutes" -gt 0 ]; then
    echo "${minutes}m ${seconds}s"
  else
    echo "${seconds}s"
  fi
}
