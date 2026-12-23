#!/bin/bash
# lib/app.sh - Application lifecycle management
#
# Provides: get_args_array(), keeps_retrying(), crash_limit_reached(),
#           launch_app(), start_app(), app_session(), stop_app(),
#           started_recently(), restart_app(),
#           handle_failed_app_start(), ensure_monitors_running(),
#           ensure_inotify_running(), shutdown_on_crash(), shutdown_all()
# Depends on: log(), read_state(), write_state(), init_state_dir(),
#             execute_post_start_command(), execute_crash_command(),
#             start_health_checker(), start_inotify_watcher(), build_watch_paths(),
#             with_lock(), live_pid(), save_pid(),
#             APP_EXEC, APP_ARGS, APP_LOG_FILE, MANAGER_LOG_FILE,
#             STATE_DIR, STOP_TIMEOUT, RESTART_DELAY, RESTART_MIN_INTERVAL,
#             CRASH_RESTART_MAX, HEALTH_CHECK_INTERVAL (globals)

get_args_array() {
  eval "$1=()"
  if [ -n "${APP_ARGS:-}" ]; then
    eval "$1=($APP_ARGS)"
  fi
}

# True if a failure is never final: no limit, and a health checker to make the next attempt
keeps_retrying() {
  [ "$CRASH_RESTART_MAX" -eq 0 ] && [ "${HEALTH_CHECK_INTERVAL:-0}" -gt 0 ]
}

# True if the health checker has used up CRASH_RESTART_MAX
crash_limit_reached() {
  local count
  count=$(read_state app CRASH_RESTART_COUNT)
  [ "$CRASH_RESTART_MAX" -gt 0 ] && [ "${count:-0}" -ge "$CRASH_RESTART_MAX" ]
}

# Run APP_EXEC in the background, in a session of its own whose ID is the app's PID ($!), so that stop_app
# finds everything the app started. bash, not setsid, runs the file: it also accepts scripts without #!
launch_app() {
  local output_log="$1"
  shift
  WAPPMAN_APP_STATE_DIR="$STATE_DIR" setsid "$BASH" -c 'exec "$0" "$@"' "$APP_EXEC" "$@" >> "$output_log" 2>&1 9>&- &
}

# Unified failure restart handler (completely independent of health check)
# This function handles all restart attempts within CRASH_RESTART_MAX limit
# The caller passes how many restarts were already used. The count is not reset on success:
# check_app does that once the app has been up for CRASH_RESET_AFTER seconds
# Returns 0 if app started successfully, 1 if all attempts failed
handle_failed_app_start() {
  local reason="${1:-unknown}"
  local initial_crash_count="${2:-0}"
  
  log "failure-restart: entering failure restart flow (reason=$reason, initial_crash_count=$initial_crash_count)"
  log "failure-restart: this flow is independent of health check"
  
  local crash_count=$initial_crash_count
  local max_attempts=$CRASH_RESTART_MAX
  
  # If CRASH_RESTART_MAX is 0 (unlimited), retry at most once here. The health checker makes the other
  # attempts, one per check: a loop would hold the lock, and stop could never get it
  if [ "$max_attempts" -eq 0 ]; then
    max_attempts=1
  fi
  
  # Attempt restarts within the limit
  while [ "$crash_count" -lt "$max_attempts" ]; do
    crash_count=$((crash_count + 1))
    
    log "failure-restart: attempt $crash_count/$max_attempts"
    
    # Apply restart delay if configured
    if [ "${RESTART_DELAY:-0}" -gt 0 ]; then
      log "failure-restart: waiting ${RESTART_DELAY}s before attempt"
      sleep "$RESTART_DELAY" 9>&-
    fi
    
    # Stop any existing app process
    stop_app
    
    # Try to start app (raw start without using start_app to avoid recursion)
    local -a args_array=()
    get_args_array args_array
    
    log "failure-restart: starting app: $APP_EXEC ${args_array[*]:-}"
    
    local app_output_log
    if [ -n "$APP_LOG_FILE" ]; then
      app_output_log="$APP_LOG_FILE"
    else
      app_output_log="$MANAGER_LOG_FILE"
    fi
    
    mkdir -p "$(dirname "$app_output_log")"
    
    launch_app "$app_output_log" ${args_array[@]+"${args_array[@]}"}
    
    local app_pid=$!
    save_pid app "$app_pid"
    
    # Sanity check
    sleep 0.2
    if ! kill -0 "$app_pid" 2>/dev/null; then
      log "failure-restart: app failed to start (pid=$app_pid exited immediately)"
      write_state app "STATUS=crashed" "CRASH_RESTART_COUNT=$crash_count"
      continue
    fi
    
    local now
    now=$(date +%s)
    write_state app \
      "STATUS=running" \
      "PID=$app_pid" \
      "START_TIME=$now" \
      "LAST_START_TIME=$now" \
      "CRASH_RESTART_COUNT=$crash_count"
    
    log "failure-restart: app process started (pid=$app_pid)"
    
    # Execute post-start verification (success check)
    # Pass the original reason as the trigger for the success check
    if ! execute_post_start_command "${reason}_restart_attempt"; then
      log "failure-restart: post-start verification failed on attempt $crash_count"
      write_state app "STATUS=crashed" "CRASH_RESTART_COUNT=$crash_count"
      continue
    fi
    
    # Success!
    log "failure-restart: app started successfully after $crash_count attempt(s)"
    return 0
  done
  
  # All attempts failed
  log "failure-restart: all restart attempts exhausted (tried $crash_count times)"
  write_state app "STATUS=crashed" "CRASH_RESTART_COUNT=$crash_count"
  return 1
}

start_app() {
  local -a args_array=()
  get_args_array args_array
  
  # Log app file info before starting
  if [ -f "$APP_EXEC" ]; then
    local app_size
    local app_atime
    local app_mtime
    local app_ctime
    
    # Get file size (in bytes)
    app_size=$(stat -c%s "$APP_EXEC" 2>/dev/null || stat -f%z "$APP_EXEC" 2>/dev/null || echo "unknown")
    
    # Get access time
    app_atime=$(stat -c%x "$APP_EXEC" 2>/dev/null || stat -f%Sa -t "%Y-%m-%d %H:%M:%S" "$APP_EXEC" 2>/dev/null || echo "unknown")
    
    # Get modification time
    app_mtime=$(stat -c%y "$APP_EXEC" 2>/dev/null || stat -f%Sm -t "%Y-%m-%d %H:%M:%S" "$APP_EXEC" 2>/dev/null || echo "unknown")
    
    # Get change time
    app_ctime=$(stat -c%z "$APP_EXEC" 2>/dev/null || stat -f%Sc -t "%Y-%m-%d %H:%M:%S" "$APP_EXEC" 2>/dev/null || echo "unknown")
    
    log "app file info: size=${app_size} bytes, atime=${app_atime}, mtime=${app_mtime}, ctime=${app_ctime}"
  fi
  
  log "start app: $APP_EXEC ${args_array[*]:-}"
  
  # 決定應用程式的日誌輸出位置
  local app_output_log
  if [ -n "$APP_LOG_FILE" ]; then
    app_output_log="$APP_LOG_FILE"
    log "app output will be logged to: $APP_LOG_FILE"
  else
    app_output_log="$MANAGER_LOG_FILE"
  fi
  
  # 確保日誌目錄存在
  mkdir -p "$(dirname "$app_output_log")"
  
  launch_app "$app_output_log" ${args_array[@]+"${args_array[@]}"}
  
  local app_pid=$!
  save_pid app "$app_pid"
  
  # Sanity check
  sleep 0.2
  if ! kill -0 "$app_pid" 2>/dev/null; then
    log "ERROR: app failed to start (pid=$app_pid exited immediately)"
    return 1
  fi
  
  local now
  now=$(date +%s)
  write_state app \
    "STATUS=running" \
    "PID=$app_pid" \
    "START_TIME=$now" \
    "LAST_START_TIME=$now"
  
  log "app started successfully (pid=$app_pid)"
  
  # 執行啟動後驗證命令
  if ! execute_post_start_command "initial_start"; then
    log "ERROR: post-start verification failed"
    return 1
  fi
  
  return 0
}

# True if the process, or anything in its session, still runs. Zombies do not count
app_alive() {
  ps -eo pid=,sid=,stat= | awk -v id="$1" '($1 == id || $2 == id) && $3 !~ /^Z/ { found = 1 } END { exit !found }'
}

# Print the PID of the app if it, or anything it started, still runs
app_session() {
  live_pid app && return
  
  # The app itself is dead. By now its PID may be the session of somebody else: look for our mark
  local pid member
  pid=$(cat "$STATE_DIR/app.pid" 2>/dev/null || true)
  [ -n "$pid" ] || return 1
  for member in $(pgrep -s "$pid" || true); do
    if grep -qzFx "WAPPMAN_APP_STATE_DIR=$STATE_DIR" "/proc/$member/environ" 2>/dev/null; then
      echo "$pid"
      return
    fi
  done
  return 1
}

# Versions before 1.2.0 did not give the app its own session: then only the app gets the signal
signal_app() {
  pkill "-$1" -s "$2" 2>/dev/null || kill "-$1" "$2" 2>/dev/null || true
}

stop_app() {
  local pid_file="$STATE_DIR/app.pid"
  
  if [ ! -f "$pid_file" ]; then
    write_state app "STATUS=stopped" "PID="
    return 0
  fi
  
  local pid
  pid=$(app_session || true)
  
  if [ -z "$pid" ]; then
    rm -f "$pid_file" 2>/dev/null || true
    write_state app "STATUS=stopped" "PID="
    return 0
  fi
  
  log "stopping app (pid=$pid)"
  signal_app TERM "$pid"
  
  local waited=0
  while [ "$waited" -lt "$STOP_TIMEOUT" ] && app_alive "$pid"; do
    sleep 1
    waited=$((waited + 1))
  done
  
  if app_alive "$pid"; then
    log "force killing app (pid=$pid, timeout after ${STOP_TIMEOUT}s)"
    signal_app KILL "$pid"
    sleep 0.5
  else
    log "app stopped gracefully after ${waited}s"
  fi
  
  rm -f "$pid_file" 2>/dev/null || true
  write_state app "STATUS=stopped" "PID="
  return 0
}

# True if the app was started less than RESTART_MIN_INTERVAL seconds ago
started_recently() {
  local last_start
  last_start=$(read_state app LAST_START_TIME)
  (( $(date +%s) - ${last_start:-0} < RESTART_MIN_INTERVAL ))
}

# The hooks run without the lock, so that they can call wappman for this service.
# Returns 3 if the app was started too recently, 1 if it failed
restart_app() {
  local reason="${1:-manual}"
  local wait="-x"
  local rc=0
  
  # A health check does not queue up behind another restart
  [ "$reason" != "health_check" ] || wait="-n"
  
  if started_recently; then
    log "restart skipped: app was started less than ${RESTART_MIN_INTERVAL}s ago (reason=$reason)"
    return 3
  fi
  
  # Execute restart command hook before restarting
  if [ "$reason" != "health_check" ] || ! crash_limit_reached; then
    execute_restart_command "$reason"
  fi
  
  with_lock "$wait" restart_app_locked "$reason" || rc=$?
  
  if [ "$rc" -eq 75 ]; then
    log "restart skipped: another command is already working on this service (reason=$reason)"
    return 0
  fi
  
  if [ "$rc" -eq 2 ]; then
    execute_crash_command "restart_failed_after_retries" "$(read_state app CRASH_RESTART_COUNT)"
  fi
  
  [ "$rc" -ne 2 ] || rc=1
  return "$rc"
}

# Returns 2 if the restart failed and the crash hook has to run, 1 if it failed without that,
# 3 if the app was started too recently
restart_app_locked() {
  local reason="$1"
  
  # Things may have changed while waiting for the lock
  if ! is_running; then
    log "restart skipped: service was stopped (reason=$reason)"
    return 1
  fi
  if [ "$reason" = "health_check" ] && live_pid app > /dev/null; then
    log "restart skipped: app is running again (reason=$reason)"
    return 0
  fi
  
  # Again: another restart may have finished while waiting
  if started_recently; then
    log "restart skipped: app was started less than ${RESTART_MIN_INTERVAL}s ago (reason=$reason)"
    return 3
  fi
  local now
  now=$(date +%s)
  
  # Only restarts by the health checker count as crash restarts; any other one is a new opportunity
  local crash_count=0
  local limit_reached=false
  if [[ "$reason" == "health_check" ]]; then
    crash_count=$(read_state app CRASH_RESTART_COUNT)
    crash_count=${crash_count:-0}
    if crash_limit_reached; then
      limit_reached=true
    else
      crash_count=$((crash_count + 1))
    fi
    log "restart: health check restart, crash_count=$crash_count, max=$CRASH_RESTART_MAX"
  fi
  write_state app "CRASH_RESTART_COUNT=$crash_count"
  
  # Apply restart delay if configured
  if ! $limit_reached && [ "${RESTART_DELAY:-0}" -gt 0 ]; then
    log "restart delayed: waiting ${RESTART_DELAY}s before restart (reason=${reason})"
    sleep "$RESTART_DELAY" 9>&-
  fi
  
  # Stop app
  stop_app
  
  # Try to start app
  local app_started=false
  if $limit_reached; then
    log "restart: no attempts left"
  elif start_app; then
    app_started=true
  else
    # Start failed, enter failure restart flow
    log "restart: initial start failed, entering failure restart flow"
    if handle_failed_app_start "$reason" "$crash_count"; then
      app_started=true
    fi
  fi
  
  # Handle based on final app status
  if ! $app_started; then
    # All restart attempts failed
    crash_count=$(read_state app CRASH_RESTART_COUNT)
    
    log "CRITICAL: app restart failed after all attempts (crash_count=$crash_count, reason=$reason)"
    
    # Ensure app is stopped
    stop_app
    
    if keeps_retrying; then
      local alerted
      alerted=$(read_state app CRASH_ALERTED)
      write_state app "STATUS=restarting" "CRASH_ALERTED=1"
      ensure_monitors_running
      log "retrying at the next health check (CRASH_RESTART_MAX=0)"
      [ -n "$alerted" ] || return 2
      return 1
    fi
    
    # Stop health checker (no app to monitor), unless it is the caller: it exits by itself
    local health_pid
    health_pid=$(live_pid health || true)
    if [ -n "$health_pid" ]; then
      if [ "$health_pid" != "$BASHPID" ]; then
        log "stopping health checker (pid=$health_pid) due to app failure"
        kill "$health_pid" 2>/dev/null || true
        sleep 0.5
        if kill -0 "$health_pid" 2>/dev/null; then
          kill -9 "$health_pid" 2>/dev/null || true
        fi
      fi
      rm -f "$STATE_DIR/health.pid" 2>/dev/null || true
      write_state health "STATUS=stopped" "PID="
    fi
    
    # Ensure inotify is running (if configured)
    ensure_inotify_running
    
    write_state app "STATUS=crashed" "CRASH_REASON=restart_failed" "CRASH_TIME=$(date +%s)"
    
    log "system in degraded mode: app crashed, health checker stopped, file watcher active"
    return 2
  fi
  
  # App started successfully
  local count
  count=$(read_state app RESTART_COUNT)
  count=${count:-0}
  count=$((count + 1))
  
  write_state app \
    "RESTART_COUNT=$count" \
    "LAST_RESTART_TIME=$now" \
    "LAST_RESTART_REASON=$reason"
  
  log "app restarted successfully (reason=$reason, count=$count)"
  
  # Ensure monitors are running
  ensure_monitors_running
  
  return 0
}

# Ensure both monitors are running (called after successful restart)
ensure_monitors_running() {
  # Check and restart health checker if needed
  if [ "${HEALTH_CHECK_INTERVAL:-0}" -gt 0 ]; then
    local health_pid
    health_pid=$(live_pid health || true)
    
    if [ -z "$health_pid" ]; then
      log "restarting health checker (was not running)"
      start_health_checker
    fi
  fi
  
  # Check and restart inotify if needed
  ensure_inotify_running
}

# Ensure inotify is running if configured
ensure_inotify_running() {
  # Only restart if watch paths are configured
  if ! build_watch_paths; then
    return 0
  fi
  
  local inotify_pid
  inotify_pid=$(live_pid inotify || true)
  
  if [ -z "$inotify_pid" ]; then
    log "restarting file watcher (was not running)"
    start_inotify_watcher
  fi
}

shutdown_on_crash() {
  local reason="${1:-max restarts exceeded}"
  
  log "CRITICAL: crash shutdown triggered (reason: $reason)"
  log "stopping app and health checker, keeping file watcher running"
  
  # Stop health checker
  local health_pid
  health_pid=$(cat "$STATE_DIR/health.pid" 2>/dev/null || true)
  if [ -n "$health_pid" ] && kill -0 "$health_pid" 2>/dev/null; then
    log "stopping health checker (pid=$health_pid)"
    kill "$health_pid" 2>/dev/null || true
    sleep 0.5
    if kill -0 "$health_pid" 2>/dev/null; then
      kill -9 "$health_pid" 2>/dev/null || true
    fi
    rm -f "$STATE_DIR/health.pid" 2>/dev/null || true
    write_state health "STATUS=stopped" "PID="
  fi
  
  # Stop app
  stop_app
  
  write_state app "STATUS=crashed" "CRASH_REASON=$reason" "CRASH_TIME=$(date +%s)"
  
  log "app and health checker stopped, system in degraded mode (file watcher still active)"
}

shutdown_all() {
  local reason="${1:-manual shutdown}"
  
  log "CRITICAL: shutting down all components (reason: $reason)"
  
  # Stop health checker
  local health_pid
  health_pid=$(cat "$STATE_DIR/health.pid" 2>/dev/null || true)
  if [ -n "$health_pid" ] && kill -0 "$health_pid" 2>/dev/null; then
    log "stopping health checker (pid=$health_pid)"
    kill "$health_pid" 2>/dev/null || true
    sleep 0.5
    if kill -0 "$health_pid" 2>/dev/null; then
      kill -9 "$health_pid" 2>/dev/null || true
    fi
    rm -f "$STATE_DIR/health.pid" 2>/dev/null || true
    write_state health "STATUS=stopped" "PID="
  fi
  
  # Stop inotify watcher
  local inotify_pid
  inotify_pid=$(cat "$STATE_DIR/inotify.pid" 2>/dev/null || true)
  if [ -n "$inotify_pid" ] && kill -0 "$inotify_pid" 2>/dev/null; then
    log "stopping inotify watcher (pid=$inotify_pid)"
    pkill -P "$inotify_pid" 2>/dev/null || true
    kill "$inotify_pid" 2>/dev/null || true
    sleep 0.5
    if kill -0 "$inotify_pid" 2>/dev/null; then
      pkill -9 -P "$inotify_pid" 2>/dev/null || true
      kill -9 "$inotify_pid" 2>/dev/null || true
    fi
    rm -f "$STATE_DIR/inotify.pid" 2>/dev/null || true
    write_state inotify "STATUS=stopped" "PID="
  fi
  
  # Stop app
  stop_app
  
  write_state app "STATUS=shutdown" "SHUTDOWN_REASON=$reason" "SHUTDOWN_TIME=$(date +%s)"
  
  log "all components stopped (reason: $reason)"
}
