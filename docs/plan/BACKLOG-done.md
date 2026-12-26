# Backlog — Done archive

Older Done rows moved verbatim from [BACKLOG.md](BACKLOG.md) (`docs.backlog-archive`), order kept.

| ID | Finding | Closed by |
|---|---|---|
| T13 | H9: No tests; releases publish unchecked | `.github/workflows/ci.yml` and `tests/smoke.sh`, first used by v1.0.7 |
| T1 | C1: v1.0.6 template has a stray `e` line, so new services cannot start | v1.0.7 (`b212dc5`); published archive passes `tests/smoke.sh` |
| T2 | C2: Settings leak between services in `all` commands | Each service runs in its own subshell; `tests/regression.sh` T2 |
| T16 | M3: One failed preflight aborts the rest of `start all` | Closed with T2; `tests/regression.sh` T16 |
| T3 | C3: Health checker kills itself on a failed restart, so CRASH_COMMAND never runs | The health checker no longer kills itself and cleans up before it exits; `tests/regression.sh` T3 |
| T4 | C4: A stale PID file makes `stop` kill an unrelated process | PIDs are checked against a recorded boot ID and start time (`lib/status.sh` `live_pid`); `tests/regression.sh` T4 |
| T6 | H2: No locking: concurrent restarts leave untracked app copies | One `flock` per service (`lib/state.sh` `with_lock`); state files have a temp name per process; `tests/regression.sh` T6 |
| T5 | H1: CRASH_RESTART_MAX: 0 gives up after one retry, N never limits an app that dies slowly | Restarts are counted before each attempt and forgotten only after `CRASH_RESET_AFTER` seconds up (`lib/health.sh` `check_app`); with 0 the health checker keeps retrying; `tests/regression.sh` T5 |
| T32 | A failing SUCCESS_CHECK_COMMAND runs CRASH_COMMAND before the retries, and again if they all fail | Closed with T5: only the callers of `start_app` run the hook; `tests/regression.sh` T32 |
| T9 | H5: SUCCESS_CHECK_COMMAND has no timeout and `exit` in it ends wappman | It runs in its own shell with `SUCCESS_CHECK_TIMEOUT` (`lib/hooks.sh` `execute_post_start_command`); `tests/regression.sh` T9 |
| T7 | H3: `stop` leaves child processes running | The app runs in its own session and `stop` ends the whole session, also when the app itself is already dead (`lib/app.sh` `launch_app`, `app_session`, `stop_app`); `tests/regression.sh` T7 |
| T11 | H7: `del` can remove shared folders (service named `logs`, custom STATE_DIR) | `del` and `clean` remove only wappman's own files (`lib/state.sh` `state_files`), and `del` keeps what another service also uses (`lib/commands.sh` `service_paths`, `del_locked`); `tests/regression.sh` T11 |
| T28 | L4: `del` suggests a `-y` flag that does not exist | Closed with T11: the hint is gone; `tests/regression.sh` T28 |
| T8 | H4: `log-rotate` disconnects a running app from its log | The log is copied and emptied under a lock on the file, not renamed (`lib/commands.sh` `cmd_log_rotate`); `tests/regression.sh` T8 |
| T10 | H6: `start` hangs a caller that reads its output | The monitors write to the manager log instead of the caller's output (`lib/health.sh` `start_health_checker`, `lib/watcher.sh` `start_inotify_watcher`); `tests/regression.sh` T10 |
| T33 | Closing the terminal that ran only `start` ends the monitors | Closed with T10: each monitor has its own process group; `tests/regression.sh` T33 |
| T15 | M2: `restart-app` inside the minimum interval does nothing, reports success, and runs the hook | The interval is checked before the hook and again under the lock (`lib/app.sh` `started_recently`, `restart_app`), and `lib/commands.sh` `cmd_restart_app` reports it; `tests/regression.sh` T15 |
| T14 | M1: `restart-app all` reports success after a failed restart | `cmd_restart_app` checks the result; `tests/regression.sh` T14 |
| T27 | L3: `status <name>` shows a crashed app as stopped | `cmd_status` knows `crashed`; `tests/regression.sh` T27 |
| T17 | M4: `stop` waits for the timeout and leaves a `sleep` behind | The checker waits for its `sleep` in the background and ends it on a signal; `tests/regression.sh` T17 |
| T23 | M10: Monitors use `$$`, the wrong PID | Both monitors use `$BASHPID`; `tests/regression.sh` T23 |
| T19 | M6: WATCH_FILES entry with no directory part never triggers | `lib/watcher.sh` `build_watch_paths` adds `./`, as inotifywait reports it; `tests/regression.sh` T19 |
| T20 | M7: `APP_LOG_FILE=""` does not merge logs as documented | `lib/config.sh` `load_config` keeps an empty value, and `del` copes with it (`lib/commands.sh` `service_paths`, `del_locked`); `tests/regression.sh` T20 |
| T21 | M8: State values containing `&` are corrupted | `lib/state.sh` `write_state` no longer uses the value as a `sed` replacement; `tests/regression.sh` T21 |
| T12 | H8: macOS is claimed but broken; decided Linux-only | `README.md` says Linux only and bash 4.4+; `start` with file watching fails on 4.2 and 4.3 and works on 4.4 (tested) |
| T25 | L1: README install steps do not match the archive and folder names | `README.md` Method 3, checked with the published v1.2.3 archive |
| T26 | L2: README lists a `starting` state and automatic log rotation that do not exist | `README.md` Features and Service States |
| T29 | L5: Dead functions, unused variables, a duplicated line | Removed from `lib/app.sh`, `lib/hooks.sh`, `lib/config.sh` and `lib/commands.sh` |
| T18 | M5: A file change within the minimum interval is lost | `lib/watcher.sh` `start_inotify_watcher` keeps the restart until the interval has passed; `tests/regression.sh` T18 |
