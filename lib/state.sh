#!/bin/bash
# lib/state.sh - State directory management
#
# Provides: init_state_dir(), own_pid(), lock_fd(), with_lock(), state_files(), read_state(),
#           write_state(), close_files()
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

# Print the PID of the calling shell, also in a subshell: call it as $(own_pid). Bash 3.2 has no $BASHPID
own_pid() {
  exec sh -c 'echo "$PPID"'
}

# Lock the open file descriptor $1. The shell holds the lock until it closes that file; macOS has no flock command.
# $2 is how to wait for it: -x forever, -n not at all, -w60 a minute. Fails if the lock is still busy then
lock_fd() {
  PERL_BADLANG=0 perl -MFcntl=:flock -e '
    my ($fd, $wait) = @ARGV;
    open(my $file, ">&=", $fd) or die "cannot use file descriptor $fd: $!\n";
    $SIG{ALRM} = sub { exit 1 };
    alarm $1 if $wait =~ /^-w(\d+)$/;
    exit(flock($file, LOCK_EX | ($wait eq "-n" ? LOCK_NB : 0)) ? 0 : 1);
  ' "$1" "$2"
}

# Run a function while holding the service's lock. $1 is how to wait for it, see lock_fd.
# Returns 75 if the lock is still busy then.
# A group, not a subshell: the function must see its own PID and set variables.
# Whatever outlives the function (app, monitors) needs close_files, and what runs long needs 9>&-, or it keeps the lock.
with_lock() {
  local wait="$1"
  shift
  { lock_fd 9 "$wait" || return 75; "$@"; } 9>"$STATE_DIR/lock"
}

# For a process that outlives wappman: close every open file above 2. Most are the caller's, who would otherwise
# wait for a pipe or a lock until that process ends
close_files() {
  local fd
  for fd in /dev/fd/*; do
    [ "${fd##*/}" -le 2 ] || eval "exec ${fd##*/}>&-"
  done
}

# List wappman's own files in STATE_DIR, except the lock. The folder may hold files of others too.
state_files() {
  local file
  for file in "$STATE_DIR"/{app,health,inotify,restart}.{pid,id,state,state.tmp*}; do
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
  local temp_file
  temp_file="${state_file}.tmp.$(own_pid)"
  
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
