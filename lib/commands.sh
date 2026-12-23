#!/bin/bash
# lib/commands.sh - CLI command implementations
#
# Provides: cmd_start(), cmd_stop(), cmd_restart(), cmd_restart_app(),
#           cmd_restart_monitor(), cmd_clean(), cmd_log(), cmd_status(),
#           cmd_list(), cmd_config(), cmd_status_all(), show_usage()
# Depends on: All other modules (this is the top-level orchestration layer)

cmd_list() {
  local services=()
  while IFS= read -r svc; do
    [ -n "$svc" ] && services+=("$svc")
  done < <(list_services)

  if [ "${#services[@]}" -eq 0 ]; then
    echo "No services configured."
    echo "Use '$0 config <SERVICE_NAME>' to create a new service configuration."
    return 0
  fi

  echo "Configured services:"
  for svc in "${services[@]}"; do
    echo "  $svc"
  done
}

cmd_config() {
  local is_new=false
  if [ ! -f "$CONF" ]; then
    is_new=true
    create_config_template
    echo "✓ Configuration template created: $CONF"
  fi

  local editor="${EDITOR:-${VISUAL:-vi}}"
  echo "Opening $CONF with $editor..."
  "$editor" "$CONF"

  if $is_new; then
    echo ""
    echo "Next steps:"
    echo "  1. Set APP_EXEC to your application path in the config"
    echo "  2. Run: $0 start $SERVICE_NAME"
  fi
}

cmd_status_all() {
  local services=()
  while IFS= read -r svc; do
    [ -n "$svc" ] && services+=("$svc")
  done < <(list_services)

  if [ "${#services[@]}" -eq 0 ]; then
    echo "No services configured."
    return 0
  fi

  # Header
  printf "%-20s  %-12s  %-12s  %-12s\n" "SERVICE" "APP" "HEALTH" "WATCHER"
  printf "%-20s  %-12s  %-12s  %-12s\n" "───────────────────" "────────────" "────────────" "────────────"

  for svc in "${services[@]}"; do
    SERVICE_NAME="$svc"
    resolve_conf

    # The subshell keeps one service's settings, or a broken config, from reaching the next
    (
      load_config >/dev/null 2>&1 || exit 1

      local app_indicator health_indicator inotify_indicator

      # App status
      local app_pid
      app_pid=$(live_pid app || true)
      local app_status
      app_status=$(read_state app STATUS 2>/dev/null || true)

      if [ -n "$app_pid" ]; then
        app_indicator="🟢 running"
      elif [ "$app_status" = "crashed" ]; then
        app_indicator="🔴 crashed"
      elif [ "$app_status" = "restarting" ] && live_pid health > /dev/null; then
        app_indicator="🟡 restarting"
      else
        app_indicator="🔴 stopped"
      fi

      # Health checker status
      local health_status
      health_status=$(read_state health STATUS 2>/dev/null || true)

      if [ "$health_status" = "disabled" ]; then
        health_indicator="🟡 disabled"
      else
        local health_pid
        health_pid=$(live_pid health || true)
        if [ -n "$health_pid" ]; then
          health_indicator="🟢 running"
        else
          health_indicator="🔴 stopped"
        fi
      fi

      # File watcher status
      local inotify_status
      inotify_status=$(read_state inotify STATUS 2>/dev/null || true)

      if [ "$inotify_status" = "disabled" ]; then
        inotify_indicator="🟡 disabled"
      else
        local inotify_pid
        inotify_pid=$(live_pid inotify || true)
        if [ -n "$inotify_pid" ]; then
          inotify_indicator="🟢 running"
        else
          inotify_indicator="🔴 stopped"
        fi
      fi

      printf "%-20s  %-12s  %-12s  %-12s\n" "$svc" "$app_indicator" "$health_indicator" "$inotify_indicator"
    ) || printf "%-20s  %-12s  %-12s  %-12s\n" "$svc" "⚫ n/a" "⚫ n/a" "⚫ n/a"
  done
}

cmd_start() {
  echo "Starting $SERVICE_NAME..."
  echo ""
  
  preflight_check
  init_state_dir
  
  # The hook runs without the lock, so that it can call wappman for this service
  local rc=0
  with_lock -x start_service || rc=$?
  if [ "$rc" -eq 2 ] && [ -n "${CRASH_COMMAND:-}" ]; then
    echo "○ Executing crash command"
    execute_crash_command "startup_failed_after_retries" "$(read_state app CRASH_RESTART_COUNT)"
  fi
  [ "$rc" -eq 0 ]
}

# The part of cmd_start under the lock. Returns 2 if the app did not start
start_service() {
  if is_running; then
    echo "ERROR: Already running. Use 'status' to check or 'stop' first."
    return 1
  fi
  
  # A dead app may have left processes behind
  stop_app
  
  # Clean up restart trigger file if exists
  if [ -n "${RESTART_FILE:-}" ] && [ -f "$RESTART_FILE" ]; then
    rm -f "$RESTART_FILE"
    echo "○ Cleaned up existing restart trigger file"
  fi
  
  write_state app "CRASH_RESTART_COUNT=0" "CRASH_ALERTED="
  
  # Try to start app
  local app_started=false
  if start_app; then
    app_started=true
  else
    # Initial start failed, enter failure restart flow
    echo "○ Initial startup failed, entering failure restart flow..."
    if handle_failed_app_start "initial_start_failed" 0; then
      app_started=true
    fi
  fi
  
  # Handle based on final app status
  if ! $app_started; then
    # All restart attempts failed
    echo "ERROR: Failed to start application"
    
    # Ensure app is stopped
    stop_app
    
    # Ensure health checker is stopped (should not monitor crashed apps)
    local health_pid
    health_pid=$(live_pid health || true)
    if [ -n "$health_pid" ]; then
      log "stopping health checker (pid=$health_pid) - app in crashed state"
      kill "$health_pid" 2>/dev/null || true
      sleep 0.5
      if kill -0 "$health_pid" 2>/dev/null; then
        kill -9 "$health_pid" 2>/dev/null || true
      fi
      rm -f "$STATE_DIR/health.pid" 2>/dev/null || true
      write_state health "STATUS=stopped" "PID="
    fi
    
    # Keep trying in the background, or set crashed state
    if keeps_retrying; then
      write_state app "STATUS=restarting" "CRASH_ALERTED=1"
      start_health_checker
      echo "✓ Health checker started: it tries again every ${HEALTH_CHECK_INTERVAL}s, until the application starts or you run 'stop'"
    else
      write_state app "STATUS=crashed" "CRASH_REASON=startup_failed" "CRASH_TIME=$(date +%s)"
    fi
    
    # Start file watcher only (no health checker for crashed apps)
    if build_watch_paths; then
      start_inotify_watcher
      local inotify_pid
      inotify_pid=$(cat "$STATE_DIR/inotify.pid" 2>/dev/null)
      echo "✓ File watcher started (pid=$inotify_pid)"
    else
      write_state inotify "STATUS=disabled"
      echo "○ File watcher disabled (no valid watch paths configured)"
    fi
    
    echo ""
    echo "Application startup failed. System in degraded mode."
    echo "Manager log: $MANAGER_LOG_FILE"
    if [ -n "$APP_LOG_FILE" ]; then
      echo "App log:     $APP_LOG_FILE"
    else
      echo "App output:  merged with manager log"
    fi
    return 2
  fi
  
  # App started successfully
  local app_pid
  app_pid=$(cat "$STATE_DIR/app.pid" 2>/dev/null)
  echo "✓ Application started (pid=$app_pid)"
  
  # Start health checker
  if [ "${HEALTH_CHECK_INTERVAL:-0}" -gt 0 ]; then
    start_health_checker
    local health_pid
    health_pid=$(cat "$STATE_DIR/health.pid" 2>/dev/null)
    echo "✓ Health checker started (pid=$health_pid, interval=${HEALTH_CHECK_INTERVAL}s)"
  else
    write_state health "STATUS=disabled"
    echo "○ Health checker disabled (HEALTH_CHECK_INTERVAL=0)"
  fi
  
  # Start inotify watcher
  if build_watch_paths; then
    start_inotify_watcher
    local inotify_pid
    inotify_pid=$(cat "$STATE_DIR/inotify.pid" 2>/dev/null)
    echo "✓ File watcher started (pid=$inotify_pid)"
    echo "  Monitoring paths:"
    for path in "${WATCH_PATHS[@]}"; do
      echo "    - $path"
    done
    if [ -n "${WATCH_FILES:-}" ]; then
      echo "  Watch files: ${WATCH_FILES}"
    fi
    if [ -n "${RESTART_FILE:-}" ]; then
      echo "  Restart trigger: ${RESTART_FILE}"
    fi
  else
    write_state inotify "STATUS=disabled"
    echo "○ File watcher disabled (no valid watch paths configured)"
  fi
  
  echo ""
  echo "All components started successfully."
  echo "Manager log: $MANAGER_LOG_FILE"
  if [ -n "$APP_LOG_FILE" ]; then
    echo "App log:     $APP_LOG_FILE"
  else
    echo "App output:  merged with manager log"
  fi
  echo "Use '$0 status $SERVICE_NAME' to check, '$0 stop $SERVICE_NAME' to stop."
}

cmd_stop() {
  echo "Stopping $SERVICE_NAME..."
  echo ""
  
  init_state_dir
  
  STOPPED=0
  
  # Monitors first, without the lock: this ends a restart that one of them is doing
  stop_components health inotify
  
  with_lock -n true || echo "Waiting for another wappman command on $SERVICE_NAME to finish..."
  # Monitors again: that other command may have started them
  if ! with_lock -w60 stop_components health inotify app; then
    echo "ERROR: Another wappman command is still working on $SERVICE_NAME. Nothing more was stopped; try again."
    return 1
  fi
  
  echo ""
  if [ "$STOPPED" -gt 0 ]; then
    echo "Stopped $STOPPED component(s)."
  else
    echo "No components were running."
  fi
}

# Stop the given components in order, counting them in STOPPED
stop_components() {
  # No restart is due any more
  [ ! -f "$STATE_DIR/inotify.state" ] || write_state inotify "RESTART_DUE="
  
  local proc
  for proc in "$@"; do
    local pid_file="$STATE_DIR/${proc}.pid"
    
    if [ ! -f "$pid_file" ]; then
      continue
    fi
    
    local pid
    if [ "$proc" = "app" ]; then
      pid=$(app_session || true)
    else
      pid=$(live_pid "$proc" || true)
    fi
    
    if [ -z "$pid" ]; then
      rm -f "$pid_file" 2>/dev/null || true
      continue
    fi
    
    echo "Stopping $proc (pid=$pid)..."
    
    if [ "$proc" = "app" ]; then
      stop_app
      STOPPED=$((STOPPED + 1))
      continue
    fi
    
    # For inotify, kill all child processes first
    if [ "$proc" = "inotify" ]; then
      # Kill all children of the subshell
      pkill -P "$pid" 2>/dev/null || true
      sleep 0.3
    fi
    
    # Then kill the main process
    kill "$pid" 2>/dev/null || true
    
    # Wait for graceful shutdown
    local waited=0
    while [ "$waited" -lt "$STOP_TIMEOUT" ] && kill -0 "$pid" 2>/dev/null; do
      sleep 1
      waited=$((waited + 1))
    done
    
    # Force kill if still running
    if kill -0 "$pid" 2>/dev/null; then
      echo "  Force killing $proc..."
      if [ "$proc" = "inotify" ]; then
        # Force kill all children first
        pkill -9 -P "$pid" 2>/dev/null || true
      fi
      kill -9 "$pid" 2>/dev/null || true
      sleep 0.5
    fi
    
    # Final cleanup for inotify - ensure no orphaned inotifywait
    if [ "$proc" = "inotify" ]; then
      pkill -9 -P "$pid" 2>/dev/null || true
    fi
    
    rm -f "$pid_file" 2>/dev/null || true
    write_state "$proc" "STATUS=stopped" "PID="
    STOPPED=$((STOPPED + 1))
  done
  return 0
}

cmd_restart() {
  cmd_stop || return 1
  sleep 1
  cmd_start
}

cmd_restart_app() {
  init_state_dir
  
  if ! is_running; then
    echo "ERROR: Manager not running. Use 'start' first."
    return 1
  fi
  
  echo "Restarting application only..."
  local rc=0
  restart_app "manual" || rc=$?
  if [ "$rc" -eq 3 ]; then
    echo "ERROR: Not restarted: the application was started less than ${RESTART_MIN_INTERVAL}s ago (RESTART_MIN_INTERVAL)."
    return 1
  elif [ "$rc" -ne 0 ]; then
    echo "ERROR: Failed to restart the application. See the manager log: $MANAGER_LOG_FILE"
    return 1
  fi
  echo "Application restarted."
}

cmd_restart_monitor() {
  init_state_dir
  with_lock -x restart_monitor_locked
}

restart_monitor_locked() {
  echo "Restarting monitor components (health checker and file watcher)..."
  echo ""
  
  # Stop monitors
  local stopped=0
  for proc in health inotify; do
    local pid_file="$STATE_DIR/${proc}.pid"
    
    if [ ! -f "$pid_file" ]; then
      continue
    fi
    
    local pid
    pid=$(live_pid "$proc" || true)
    
    if [ -z "$pid" ]; then
      rm -f "$pid_file" 2>/dev/null || true
      continue
    fi
    
    echo "Stopping $proc (pid=$pid)..."
    
    # For inotify, kill all child processes first
    if [ "$proc" = "inotify" ]; then
      pkill -P "$pid" 2>/dev/null || true
      sleep 0.3
    fi
    
    # Then kill the main process
    kill "$pid" 2>/dev/null || true
    
    # Wait for graceful shutdown
    local waited=0
    while [ "$waited" -lt "$STOP_TIMEOUT" ] && kill -0 "$pid" 2>/dev/null; do
      sleep 1
      waited=$((waited + 1))
    done
    
    # Force kill if still running
    if kill -0 "$pid" 2>/dev/null; then
      echo "  Force killing $proc..."
      if [ "$proc" = "inotify" ]; then
        pkill -9 -P "$pid" 2>/dev/null || true
      fi
      kill -9 "$pid" 2>/dev/null || true
      sleep 0.5
    fi
    
    # Final cleanup for inotify
    if [ "$proc" = "inotify" ]; then
      pkill -9 -P "$pid" 2>/dev/null || true
    fi
    
    rm -f "$pid_file" 2>/dev/null || true
    write_state "$proc" "STATUS=stopped" "PID="
    stopped=$((stopped + 1))
  done
  
  if [ "$stopped" -gt 0 ]; then
    echo "Stopped $stopped monitor(s)."
  fi
  
  echo ""
  sleep 1
  
  # Start monitors
  local started=0
  
  # Start health checker
  if [ "$HEALTH_CHECK_INTERVAL" -gt 0 ]; then
    echo "Starting health checker..."
    start_health_checker
    started=$((started + 1))
  fi
  
  # Start inotify watcher
  if build_watch_paths; then
    echo "Starting file watcher..."
    start_inotify_watcher
    started=$((started + 1))
  fi
  
  echo ""
  if [ "$started" -gt 0 ]; then
    echo "Started $started monitor(s)."
  else
    echo "No monitors configured to start."
  fi
}

cmd_clean() {
  init_state_dir
  with_lock -x clean_locked
}

clean_locked() {
  echo "Cleaning state directory..."
  echo ""
  
  # Check if anything is running
  if is_running || app_session > /dev/null; then
    echo "ERROR: Components are still running. Please stop first."
    echo "Run: $0 stop $SERVICE_NAME"
    return 1
  fi
  
  # Remove all state files, but not the lock: whoever waits for it would then hold another one
  local removed=0 files file
  mapfile -t files < <(state_files)
  for file in "${files[@]}"; do
    rm -f "$file"
    echo "Removed: $(basename "$file")"
    removed=$((removed + 1))
  done
  
  echo ""
  if [ "$removed" -gt 0 ]; then
    echo "Cleaned $removed file(s) from state directory."
  else
    echo "State directory is already clean."
  fi
}

cmd_log() {
  echo "Monitoring wappman log (Ctrl+C to exit)..."
  echo "Log file: $MANAGER_LOG_FILE"
  echo ""
  
  # Create log file if it doesn't exist
  if [ ! -f "$MANAGER_LOG_FILE" ]; then
    private_file "$MANAGER_LOG_FILE"
    echo "Log file created."
  fi
  
  exec tail -f "$MANAGER_LOG_FILE"
}

cmd_status() {
  init_state_dir
  
  echo "wappman status: $SERVICE_NAME"
  echo "═══════════════════════════════════════════════════════════"
  echo ""
  
  # Configuration Info
  echo "Configuration:"
  echo "  Service:      $SERVICE_NAME"
  echo "  Config file:  $CONF"
  echo "  State dir:    $STATE_DIR"
  local exec_cmd="$APP_EXEC"
  if [ -n "$APP_ARGS" ]; then
    exec_cmd="$exec_cmd $APP_ARGS"
  fi
  echo "  Command:      $exec_cmd"
  if [ -n "$SUCCESS_CHECK_COMMAND" ]; then
    echo "  Check CMD:    $SUCCESS_CHECK_COMMAND"
  fi
  if [ -n "$CRASH_COMMAND" ]; then
    echo "  Crash CMD:    $CRASH_COMMAND"
  fi
  echo "  Manager log:  $MANAGER_LOG_FILE"
  if [ -n "$APP_LOG_FILE" ]; then
    echo "  App log:      $APP_LOG_FILE"
  else
    echo "  App log:      (merged with manager log)"
  fi
  echo ""
  
  # Application status
  echo "Application:"
  local app_pid
  app_pid=$(live_pid app || true)
  
  if [ -n "$app_pid" ]; then
    local start_time
    start_time=$(read_state app START_TIME)
    local uptime
    uptime=$(get_uptime "$start_time")
    local restart_count
    restart_count=$(read_state app RESTART_COUNT)
    restart_count=${restart_count:-0}
    
    # Extract restart events from log
    local log_restart_count=0
    local log_health_restarts=0
    local log_file_restarts=0
    local log_manual_restarts=0
    
    if [ -f "$MANAGER_LOG_FILE" ]; then
      log_restart_count=$(grep -c "app restarted successfully" "$MANAGER_LOG_FILE" 2>/dev/null || true)
      log_restart_count=${log_restart_count:-0}
      
      log_health_restarts=$(grep "app restarted successfully" "$MANAGER_LOG_FILE" 2>/dev/null | grep -c "reason=health_check" 2>/dev/null || true)
      log_health_restarts=${log_health_restarts:-0}
      
      log_file_restarts=$(grep "app restarted successfully" "$MANAGER_LOG_FILE" 2>/dev/null | grep -cE "reason=(file_change|restart_file)" 2>/dev/null || true)
      log_file_restarts=${log_file_restarts:-0}
      
      log_manual_restarts=$(grep "app restarted successfully" "$MANAGER_LOG_FILE" 2>/dev/null | grep -c "reason=manual" 2>/dev/null || true)
      log_manual_restarts=${log_manual_restarts:-0}
    fi
    
    echo "  Status:   running     (pid=$app_pid)"
    echo "  Uptime:   $uptime"
    echo "  Restarts: $restart_count (total from log: $log_restart_count)"
    
    if [ "$log_restart_count" -gt 0 ]; then
      echo "    ├─ Health check: $log_health_restarts"
      echo "    ├─ File change:  $log_file_restarts"
      echo "    └─ Manual:       $log_manual_restarts"
    fi
    
    if [ "$restart_count" -gt 0 ]; then
      local last_reason
      last_reason=$(read_state app LAST_RESTART_REASON)
      echo "  Last restart: ${last_reason:-unknown}"
    fi
  elif [ "$(read_state app STATUS)" = "restarting" ] && live_pid health > /dev/null; then
    echo "  Status:   restarting  (next attempt at the next health check)"
  elif [ "$(read_state app STATUS)" = "crashed" ]; then
    echo "  Status:   crashed"
  else
    echo "  Status:   stopped"
  fi
  
  echo ""
  
  # Health checker status
  echo "Health Checker:"
  local health_status
  health_status=$(read_state health STATUS)
  
  if [ "$health_status" = "disabled" ]; then
    echo "  Status:   disabled"
  else
    local health_pid
    health_pid=$(live_pid health || true)
    
    if [ -n "$health_pid" ]; then
      local interval
      interval=$(read_state health INTERVAL)
      local checks_ok
      checks_ok=$(read_state health CHECKS_OK)
      local checks_fail
      checks_fail=$(read_state health CHECKS_FAIL)
      
      echo "  Status:   running     (pid=$health_pid)"
      echo "  Interval: ${interval:-N/A}s"
      echo "  Checks:   OK=${checks_ok:-0} FAIL=${checks_fail:-0}"
    else
      echo "  Status:   stopped"
    fi
  fi
  
  echo ""
  
  # File watcher status
  echo "File Watcher:"
  local inotify_status
  inotify_status=$(read_state inotify STATUS)
  
  if [ "$inotify_status" = "disabled" ]; then
    echo "  Status:   disabled"
  else
    local inotify_pid
    inotify_pid=$(live_pid inotify || true)
    
    if [ -n "$inotify_pid" ]; then
      local events
      events=$(read_state inotify EVENTS_TRIGGERED)
      local stored_watch_files
      stored_watch_files=$(read_state inotify WATCH_FILES)
      local stored_restart_file
      stored_restart_file=$(read_state inotify RESTART_FILE)
      
      echo "  Status:   running     (pid=$inotify_pid)"
      echo "  Events:   ${events:-0} triggered"
      echo "  Monitoring:"
      
      # Rebuild watch paths to show current monitoring
      if build_watch_paths; then
        for path in "${WATCH_PATHS[@]}"; do
          echo "    - $path"
        done
      fi
      
      # Show watch files
      if [ -n "$stored_watch_files" ]; then
        echo "  Watch files:"
        for f in $stored_watch_files; do
          if [ -f "$f" ]; then
            echo "    ✓ $f"
          else
            echo "    ✗ $f (not found)"
          fi
        done
      fi
      
      # Show restart trigger file
      if [ -n "$stored_restart_file" ]; then
        if [ -f "$stored_restart_file" ]; then
          echo "  Restart trigger: $stored_restart_file ✓"
        else
          echo "  Restart trigger: $stored_restart_file (will be monitored when created)"
        fi
      fi
    else
      echo "  Status:   stopped"
    fi
  fi
  
  echo ""
  echo "═══════════════════════════════════════════════════════════"
}

cmd_log_rotate() {
  local failed=0
  local rotated=0
  local deleted=0
  local today
  today=$(date +%Y-%m-%d)

  # Collect log files to rotate
  local log_files=()
  log_files+=("$MANAGER_LOG_FILE")
  if [ -n "${APP_LOG_FILE:-}" ] && [ "$APP_LOG_FILE" != "$MANAGER_LOG_FILE" ]; then
    log_files+=("$APP_LOG_FILE")
  fi

  echo "Log rotation for $SERVICE_NAME (retain=${LOG_RETAIN_DAYS} days)"
  echo ""

  # Rotate current logs
  for lf in "${log_files[@]}"; do
    if [ ! -f "$lf" ]; then
      echo "  Skip (not found): $lf"
      continue
    fi

    # Lock the log itself: another service can share it, and a second rotation would overwrite the copy
    {
      flock 8

      # Only rotate if file is non-empty
      if [ ! -s "$lf" ]; then
        echo "  Skip (empty):     $lf"
        continue
      fi

      local dir base ext rotated_name
      dir=$(dirname "$lf")
      base=$(basename "$lf")

      # Split filename into name and extension
      if [[ "$base" == *.* ]]; then
        ext=".${base##*.}"
        base="${base%.*}"
      else
        ext=""
      fi

      rotated_name="${dir}/${base}.${today}${ext}"

      # If today's rotated file already exists, append a counter
      if [ -f "$rotated_name" ]; then
        local counter=1
        while [ -f "${dir}/${base}.${today}.${counter}${ext}" ]; do
          counter=$((counter + 1))
        done
        rotated_name="${dir}/${base}.${today}.${counter}${ext}"
      fi

      # Copy and empty, not mv: a running app keeps writing to the file it has open
      if ! { cp -p "$lf" "$rotated_name" && : > "$lf"; }; then
        rm -f "$rotated_name"
        echo "  Failed (kept):    $lf"
        failed=1
        continue
      fi
      echo "  Rotated: $lf → $(basename "$rotated_name")"
      rotated=$((rotated + 1))
    } 8<"$lf" || failed=1
  done

  echo ""

  # Delete old rotated logs beyond retention period
  for lf in "${log_files[@]}"; do
    local dir base ext
    dir=$(dirname "$lf")
    base=$(basename "$lf")

    if [[ "$base" == *.* ]]; then
      ext=".${base##*.}"
      base="${base%.*}"
    else
      ext=""
    fi

    # Find rotated files matching the pattern: base.YYYY-MM-DD[.N].ext
    for old_file in "${dir}/${base}".????-??-??${ext} "${dir}/${base}".????-??-??.?${ext} "${dir}/${base}".????-??-??.??${ext}; do
      [ -f "$old_file" ] || continue

      # Extract date from filename
      local fname
      fname=$(basename "$old_file")
      local date_part
      date_part=$(echo "$fname" | grep -oP '\d{4}-\d{2}-\d{2}' | head -1)
      [ -n "$date_part" ] || continue

      # Calculate age in days
      local file_epoch today_epoch age_days
      file_epoch=$(date -d "$date_part" +%s 2>/dev/null) || continue
      today_epoch=$(date -d "$today" +%s)
      age_days=$(( (today_epoch - file_epoch) / 86400 ))

      if [ "$age_days" -ge "$LOG_RETAIN_DAYS" ]; then
        rm -f "$old_file"
        echo "  Deleted (${age_days}d old): $(basename "$old_file")"
        deleted=$((deleted + 1))
      fi
    done
  done

  echo ""
  echo "Done: $rotated file(s) rotated, $deleted old file(s) deleted."
  return "$failed"
}

cmd_del() {
  echo "Deleting service: $SERVICE_NAME"
  echo ""

  init_state_dir
  with_lock -x del_locked
}

# List a log file and its rotated copies
log_files() {
  local dir base ext="" file
  dir=$(dirname "$1")
  base=$(basename "$1")
  if [[ "$base" == *.* ]]; then
    ext=".${base##*.}"
    base="${base%.*}"
  fi
  for file in "$1" "$dir/$base".????-??-??{,.?,.??}"$ext"; do
    [ ! -f "$file" ] || echo "$file"
  done
}

# The same file can be configured under different names
real_path() {
  readlink -f -- "$1" || echo "$1"
}

# List the paths that another service uses. Fails if its config cannot be read.
service_paths() (
  # This service's settings would hide the defaults of the other one
  unset APP_EXEC MANAGER_LOG_FILE APP_LOG_FILE STATE_DIR
  SERVICE_NAME="$1"
  resolve_conf
  load_config >/dev/null 2>&1 </dev/null 9>&- || exit 1
  real_path "$MANAGER_LOG_FILE"
  [ -z "$APP_LOG_FILE" ] || real_path "$APP_LOG_FILE"
  real_path "$STATE_DIR"
)

del_locked() {
  # Check if anything is running
  if is_running || app_session > /dev/null; then
    echo "ERROR: Components are still running. Please stop first."
    echo "Run: $0 stop $SERVICE_NAME"
    return 1
  fi

  # Who else uses which path
  local -A used_by=()
  local svc paths path
  while IFS= read -r svc; do
    [ "$svc" != "$SERVICE_NAME" ] || continue
    paths=$(service_paths "$svc") || true
    if [ -z "$paths" ]; then
      echo "WARNING: Cannot read the configuration of '$svc'. Check that it does not use the files below."
      continue
    fi
    while IFS= read -r path; do
      used_by["$path"]="$svc"
    done <<< "$paths"
  done < <(list_services)

  # Collect the files to delete
  local files=() kept=() found user
  for path in "$MANAGER_LOG_FILE" ${APP_LOG_FILE:+"$APP_LOG_FILE"}; do
    mapfile -t found < <(log_files "$path")
    user="${used_by["$(real_path "$path")"]:-}"
    if [ -z "$user" ]; then
      files+=("${found[@]}")
    elif [ "${#found[@]}" -gt 0 ]; then
      kept+=("$path (also used by '$user')")
    fi
    [ "$APP_LOG_FILE" != "$MANAGER_LOG_FILE" ] || break
  done
  user="${used_by["$(real_path "$STATE_DIR")"]:-}"
  if [ -z "$user" ]; then
    mapfile -t found < <(state_files)
    files+=("${found[@]}" "$STATE_DIR/lock")
  else
    kept+=("$STATE_DIR (also used by '$user')")
  fi
  files+=("$CONF")

  echo "The following will be deleted:"
  printf '  %s\n' "${files[@]}"
  [ "${#kept[@]}" -eq 0 ] || printf '  Kept: %s\n' "${kept[@]}"
  echo ""

  # Confirm if interactive
  if [ -t 0 ]; then
    read -p "Are you sure? [y/N] " answer
    case "$answer" in
      [yY]|[yY][eE][sS]) ;;
      *)
        echo "Aborted."
        return 0
        ;;
    esac
  else
    echo "ERROR: del asks for confirmation. Run it in a terminal."
    return 1
  fi

  echo ""

  local file
  for file in "${files[@]}"; do
    rm -f "$file"
    echo "  Deleted: $file"
  done

  # Remove the state folder and its parent, but only if they are empty
  if [ -z "$user" ]; then
    if rmdir "$STATE_DIR" 2>/dev/null; then
      echo "  Deleted: $STATE_DIR/"
      rmdir "$(dirname "$STATE_DIR")" 2>/dev/null || true
    else
      echo "  Kept: $STATE_DIR (a link, or contains other files)"
    fi
  fi

  echo ""
  echo "Service '$SERVICE_NAME' has been deleted."
}

show_usage() {
  cat << EOF
Usage: $0 <command> <SERVICE_NAME|all>

Commands:
  list                          List all configured services
  config  <SERVICE_NAME>        Create or edit a service configuration
  start   <SERVICE_NAME|all>    Start service (app, health checker, file watcher)
  stop    <SERVICE_NAME|all>    Stop service
  restart <SERVICE_NAME|all>    Restart service (stop + start)
  restart-app <SERVICE_NAME|all>    Restart application only (keep monitors)
  restart-monitor <SERVICE_NAME|all> Restart monitors (health checker, file watcher)
  status  <SERVICE_NAME|all>    Show service status (all = overview table)
  log     <SERVICE_NAME>        Monitor service log file (tail -f)
  log-rotate <SERVICE_NAME|all> Rotate log files and delete old ones
  clean   <SERVICE_NAME|all>    Clean state files (must stop first)
  del     <SERVICE_NAME>        Delete service (config, state, logs)
  --version                     Show the version of wappman

Configuration:
  Service configs are stored in: ${CONF_DIR}/

Examples:
  $0 config myapp          # Create/edit config for 'myapp'
  $0 start myapp           # Start 'myapp' service
  $0 status all            # Show all services status overview
  $0 stop all              # Stop all services

EOF
}
