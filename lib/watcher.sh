#!/bin/bash
# lib/watcher.sh - File watcher (inotify, on macOS a check each second) background process
#
# Provides: build_watch_paths(), watched_content(), app_saved_at(), watch_events(), start_inotify_watcher()
# Depends on: log(), read_state(), write_state(), restart_app(), started_recently(), close_files(),
#             WATCH_FILES, RESTART_FILE, STATE_DIR, RESTART_MIN_INTERVAL (globals)

build_watch_paths() {
  WATCH_PATHS=()
  WATCH_FILES_ARRAY=()
  local has_valid=false
  
  # Parse WATCH_FILES
  if [ -n "${WATCH_FILES:-}" ]; then
    read -r -a WATCH_FILES_ARRAY <<< "$WATCH_FILES"
    
    # inotifywait reports a file in the current folder as ./name
    local i
    for i in "${!WATCH_FILES_ARRAY[@]}"; do
      [[ "${WATCH_FILES_ARRAY[i]}" = */* ]] || WATCH_FILES_ARRAY[i]="./${WATCH_FILES_ARRAY[i]}"
    done
    
    for f in "${WATCH_FILES_ARRAY[@]}"; do
      if [ -f "$f" ]; then
        local dir
        dir="$(dirname "$f")"
        
        # Add directory to watch paths (unique)
        local exists=false
        for p in ${WATCH_PATHS[@]+"${WATCH_PATHS[@]}"}; do
          [ "$p" = "$dir" ] && exists=true && break
        done
        $exists || WATCH_PATHS+=("$dir")
        
        has_valid=true
      else
        log "WARNING: WATCH_FILES path not found, skipping: $f"
      fi
    done
  fi
  
  # Parse RESTART_FILE
  if [ -n "${RESTART_FILE:-}" ]; then
    [[ "$RESTART_FILE" = */* ]] || RESTART_FILE="./$RESTART_FILE"
    local restart_dir
    restart_dir="$(dirname "$RESTART_FILE")"
    
    if [ -d "$restart_dir" ]; then
      local exists=false
      for p in ${WATCH_PATHS[@]+"${WATCH_PATHS[@]}"}; do
        [ "$p" = "$restart_dir" ] && exists=true && break
      done
      $exists || WATCH_PATHS+=("$restart_dir")
      
      has_valid=true
    else
      log "WARNING: RESTART_FILE directory not found, skipping: $restart_dir"
    fi
  fi
  
  if ! $has_valid; then
    return 1
  fi
  
  return 0
}

# A checksum of the watched files
watched_content() {
  cat -- "${WATCH_FILES_ARRAY[@]}" 2>/dev/null </dev/null | cksum
}

# When the PID file of the app was written, in seconds
app_saved_at() {
  perl -e 'print +(stat shift)[9] || 0' "$STATE_DIR/app.pid"
}

# Print time|path|event for each change, on macOS also an empty line each second. Runs as the last command of a
# subshell, so that the program that finds the changes is a child of the watcher
watch_events() {
  if [[ "$OSTYPE" != darwin* ]]; then
    exec inotifywait -m \
      -e close_write -e moved_to -e delete_self \
      --timefmt '%s' --format '%T|%w%f|%e' \
      "${WATCH_PATHS[@]}" 2>&1
  fi
  # macOS has no inotify. A change counts once the file stays the same for a second, or it may be half written.
  # The empty lines are for the loop that reads this: bash 3.2 cannot tell a timeout of read from the end of the input
  exec perl -MTime::HiRes=stat -e '
    $| = 1;
    my $watcher = getppid;
    my $changed; # also when the file was renamed
    sub look { my @s = stat $_[0]; $changed = $s[10]; @s ? "@s[1, 7, 9]" : "" } # inode, size, time of writing
    my %known = map { $_ => look($_) } @ARGV;
    my (%new, %time);
    my $last = time;
    while (sleep 1) {
      exit if getppid != $watcher;
      print "\n";
      for my $file (keys %known) {
        my $now = look($file);
        if ($now eq "" or $now eq $known{$file}) {
          $known{$file} = $now;
          delete $new{$file};
        } elsif ($now eq ($new{$file} // "")) {
          $known{$file} = $now;
          print "$time{$file}|$file|changed\n";
        } else {
          $new{$file} = $now;
          # When it happened, not when it was seen: the app may have started in between
          $time{$file} = $changed > $last ? int $changed : $last;
        }
      }
      $last = time;
    }' -- ${WATCH_FILES_ARRAY[@]+"${WATCH_FILES_ARRAY[@]}"} ${RESTART_FILE:+"$RESTART_FILE"}
}

start_inotify_watcher() {
  private_file "$MANAGER_LOG_FILE"
  # Own process group (set -m), or closing the terminal that ran wappman would end the monitor.
  # No output to the caller: whoever reads it would wait until the monitor ends
  set -m
  (
    close_files
    local self
    self=$(own_pid)
    # Ensure this subshell and all children terminate together
    trap 'pkill -P $self; log "inotify watcher stopping"; exit 0' SIGTERM SIGINT
    
    log "inotify watcher started (pid=$self, watching ${#WATCH_PATHS[@]} paths)"
    
    local events_triggered=0
    
    # Why a restart is due, if one is; the interval may still hold it back
    local due=""
    # What the app has read, as far as we know; empty if we do not
    local seen
    seen=$(watched_content)
    
    # The watcher before this one may have left a restart that was still due, unless the app has started since
    if [ -n "$(read_state inotify RESTART_DUE)" ] &&
      [ "$(read_state inotify LAST_EVENT_TIME)" -ge "$(app_saved_at)" ]; then
      due=$(read_state inotify RESTART_DUE)
      seen=$(read_state inotify WATCHED_SEEN)
      log "inotify: a restart is still due"
    fi
    
    # While a restart is due, the loop looks each second whether it may be done
    local wait="-t 1"
    [[ "$OSTYPE" != darwin* ]] || wait=""
    
    # When the watcher is ended, bash reports that this command was killed, and since 5.3 prints all of it.
    # Only the loop keeps the log as its error output.
    exec 3>&2 2>/dev/null
    watch_events | while true; do
      
      local rc=0 time="" path="" ev=""
      IFS='|' read -r ${due:+$wait} time path ev || rc=$?
      # Above 128: nothing new within the second
      [ "$rc" -eq 0 ] || [ "$rc" -gt 128 ] || break
      
      local reason=""
      if [ -n "${RESTART_FILE:-}" ] && [ "$path" = "$RESTART_FILE" ]; then
        reason="restart_file"
      else
        local f
        for f in "${WATCH_FILES_ARRAY[@]}"; do
          [ "$path" != "$f" ] || reason="file_change:$(basename "$path")"
        done
      fi
      
      if [ -n "$reason" ]; then
        events_triggered=$((events_triggered + 1))
        write_state inotify \
          "EVENTS_TRIGGERED=$events_triggered" \
          "LAST_EVENT_TIME=$time" \
          "LAST_EVENT_PATH=$path"
        
        # Events wait here while a restart runs: the app may have started after this one
        if [ "$time" -lt "$(app_saved_at)" ]; then
          log "inotify: $path ($ev) -> no restart, the app was started after that"
          seen=""
          [ "$reason" != "restart_file" ] || rm -f "$RESTART_FILE" 2>/dev/null || true
          continue
        fi
        
        if started_recently "$time"; then
          log "inotify: $path ($ev) -> restart once ${RESTART_MIN_INTERVAL}s have passed since the last start"
          [ "$reason" = "restart_file" ] || reason="postponed_$reason"
        else
          log "inotify: $path ($ev) -> restart"
        fi
        [ "$due" = "restart_file" ] || due="$reason"
        write_state inotify "RESTART_DUE=$due" "WATCHED_SEEN=$seen"
      fi
      
      if [ -z "$due" ] || started_recently; then
        continue
      fi
      
      # An app that writes its own file at every start must not be restarted forever
      local content
      content=$(watched_content)
      if [[ "$due" = postponed_* ]] && [ "$content" = "$seen" ]; then
        log "inotify: no restart, the watched files are as they were at the last one"
        due=""
        write_state inotify "RESTART_DUE="
        continue
      fi
      due="${due#postponed_}"
      seen="$content"
      
      # Always attempt restart, even if app is in crashed state
      rc=0
      restart_app "$due" || rc=$?
      [ "$rc" -ne 3 ] || continue
      [ "$rc" -eq 0 ] || log "inotify: restart attempt failed, but continuing to monitor"
      [ "$due" != "restart_file" ] || rm -f "$RESTART_FILE" 2>/dev/null || true
      due=""
      write_state inotify "RESTART_DUE="
    done 2>&3 3>&-
  ) </dev/null >>"$MANAGER_LOG_FILE" 2>&1 &
  set +m
  
  local inotify_pid=$!
  save_pid inotify "$inotify_pid"
  
  # Write state after getting the actual PID
  write_state inotify \
    "STATUS=running" \
    "PID=$inotify_pid" \
    "WATCH_COUNT=${#WATCH_PATHS[@]}" \
    "WATCH_FILES=${WATCH_FILES:-}" \
    "RESTART_FILE=${RESTART_FILE:-}"
}
