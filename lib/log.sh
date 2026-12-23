#!/bin/bash
# lib/log.sh - Logging utility
#
# Provides: private_file(), log()
# Depends on: MANAGER_LOG_FILE (global)

# Create a file that only its owner can read, unless it exists. Not umask for all of wappman: the app and the
# hooks would inherit it
private_file() {
  mkdir -p "$(dirname "$1")"
  [ -e "$1" ] || (umask 077; : >> "$1")
}

log() {
  private_file "$MANAGER_LOG_FILE"
  echo "[$(date '+%F %T')] $*" >> "$MANAGER_LOG_FILE"
}
