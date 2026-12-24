#!/bin/bash
# lib/health.sh - Health checker background process
#
# Provides: start_health_checker()
# Depends on: log(), read_state(), write_state(), restart_app(),
#             with_lock(), close_files(), live_pid(), save_pid(),
#             STATE_DIR, HEALTH_CHECK_INTERVAL, CRASH_RESET_AFTER (globals)

# One look at the app, under the lock. Returns 0 if it runs, 1 if it is down, 2 if it was given up
check_app() {
  if [ "$(read_state app STATUS)" = "crashed" ]; then
    rm -f "$STATE_DIR/health.pid"
    write_state health "STATUS=stopped" "PID="
    return 2
  fi
  live_pid app > /dev/null || return 1
  
  # Forget earlier crashes once the app has been up long enough. Only an app seen alive proves that:
  # one that is found dead may have died long before this check
  if [ -n "$(read_state app CRASH_ALERTED)" ] || [ "$(read_state app CRASH_RESTART_COUNT)" != 0 ]; then
    local start_time
    start_time=$(read_state app START_TIME)
    if [ "$(( $(date +%s) - ${start_time:-0} ))" -ge "$CRASH_RESET_AFTER" ]; then
      write_state app "CRASH_RESTART_COUNT=0" "CRASH_ALERTED="
      log "health check: app is stable, crash count reset"
    fi
  fi
}

start_health_checker() {
  private_file "$MANAGER_LOG_FILE"
  # Own process group (set -m), or closing the terminal that ran wappman would end the monitor.
  # No output to the caller: whoever reads it would wait until the monitor ends
  set -m
  (
    close_files
    # Only the sleep: an app that this checker restarted is its child too
    local nap="" self
    self=$(own_pid)
    trap '[ -z "$nap" ] || kill "$nap" 2>/dev/null; log "health checker stopping"; exit 0' SIGTERM SIGINT
    
    write_state health "STATUS=running" "PID=$self" "INTERVAL=$HEALTH_CHECK_INTERVAL"
    log "health checker started (pid=$self, interval=${HEALTH_CHECK_INTERVAL}s)"
    
    local checks_ok=0
    local checks_fail=0
    
    while true; do
      # In the background: bash handles a signal only after a foreground command ends
      sleep "$HEALTH_CHECK_INTERVAL" &
      nap=$!
      wait "$nap" || true
      nap=""
      
      # Another command is starting, stopping or restarting this service: leave it alone
      local rc=0
      with_lock -n check_app || rc=$?
      
      if [ "$rc" -eq 75 ]; then
        log "health check: skipped, another command is working on this service"
      elif [ "$rc" -eq 2 ]; then
        log "health check: app is in crashed state, health checker stopping"
        exit 0
      elif [ "$rc" -ne 0 ]; then
        log "health check: app not running, triggering restart..."
        checks_fail=$((checks_fail + 1))
        write_state health "CHECKS_FAIL=$checks_fail" "LAST_CHECK_TIME=$(date +%s)"
        
        # restart_app will handle failure, and may set app to crashed state
        # Use || true to prevent subshell exit on failure due to set -e
        restart_app "health_check" || true
        
        # After giving up, this checker is no longer the recorded one; a crash hook may have started another
        if [ "$(cat "$STATE_DIR/health.pid" 2>/dev/null)" != "$self" ]; then
          log "health check: app was given up, health checker stopping"
          exit 0
        fi
      else
        checks_ok=$((checks_ok + 1))
        write_state health "CHECKS_OK=$checks_ok" "LAST_CHECK_TIME=$(date +%s)"
      fi
    done
  ) </dev/null >>"$MANAGER_LOG_FILE" 2>&1 &
  set +m
  
  local health_pid=$!
  save_pid health "$health_pid"
}
