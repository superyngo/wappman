# Backlog
Status: In progress

The one living record of open work. Rows move to Done with the commit that closed them and are
never deleted. Evidence is file + symbol, never a line number. `Verified` is the date the row was
last checked against the tree — not when it was opened.

## Open

T1–T31 come from the [2026-12-23 code audit](../audit/2026-12-23-code-audit.md), whose finding ID opens each row.
T32 was found while fixing T3, T33 and T34 while fixing T10, T35 while fixing T15.
Effort: S is one function or file, M is several.

| ID | Opened | Verified | Pri | Finding | Evidence | Effort | Acceptance |
|---|---|---|---|---|---|---|---|
| T12 | 2026-12-23 | 2026-12-23 | P2 | H8: macOS is claimed but broken; decided Linux-only | `README.md` Overview, Requirements; `lib/config.sh` `preflight_check` | S | README (both languages) says Linux-only with a true minimum bash version |
| T17 | 2026-12-23 | 2026-12-23 | P2 | M4: `stop` waits for the timeout and leaves a `sleep` behind | `lib/health.sh` `start_health_checker` | S | `stop` ends within 2 s with a 120 s interval, no leftover `sleep` |
| T18 | 2026-12-23 | 2026-12-23 | P2 | M5: A file change within the minimum interval is lost | `lib/app.sh` `restart_app`; `lib/watcher.sh` `start_inotify_watcher` | M | The app ends up restarted after the last change |
| T19 | 2026-12-23 | 2026-12-23 | P2 | M6: WATCH_FILES entry with no directory part never triggers | `lib/watcher.sh` `build_watch_paths` | S | It triggers, or `start` rejects it |
| T20 | 2026-12-23 | 2026-12-23 | P2 | M7: `APP_LOG_FILE=""` does not merge logs as documented | `lib/config.sh` `load_config` | S | App output goes to the manager log |
| T21 | 2026-12-23 | 2026-12-23 | P2 | M8: State values containing `&` are corrupted | `lib/state.sh` `write_state` | S | Values with `&`, `\|` and `\` read back unchanged |
| T22 | 2026-12-23 | 2026-12-23 | P2 | M9: Configs and logs are world-readable; APP_ARGS is logged | `lib/config.sh` `create_config_template`; `lib/log.sh` `log`; `lib/app.sh` `start_app` | S | New configs and logs are 0600; arguments are not logged |
| T23 | 2026-12-23 | 2026-12-23 | P2 | M10: Monitors use `$$`, the wrong PID | `lib/health.sh` `start_health_checker`; `lib/watcher.sh` `start_inotify_watcher` | S | Recorded PID equals the monitor PID; the trap signals only its own children |
| T24 | 2026-12-23 | 2026-12-23 | P2 | M11: Release workflow hides copy errors, has a dead notes fallback, and a movable action tag | `.github/workflows/release.yml` `create-release` | S | Missing file or empty notes fails the job; action pinned to a commit |
| T25 | 2026-12-23 | 2026-12-23 | P3 | L1: README install steps do not match the archive and folder names | `README.md` Method 3, both languages | S | Steps work as written on the latest release |
| T26 | 2026-12-23 | 2026-12-23 | P3 | L2: README lists a `starting` state and automatic log rotation that do not exist | `README.md` Service States, Features | S | README matches behaviour |
| T29 | 2026-12-23 | 2026-12-23 | P3 | L5: Dead functions, unused variables, a duplicated line | `lib/app.sh` `shutdown_on_crash`, `shutdown_all`; `lib/hooks.sh` `execute_post_start_command` | S | Removed |
| T30 | 2026-12-23 | 2026-12-23 | P3 | L6: Hook running, process stopping and rotated-log patterns are duplicated | `lib/hooks.sh`; `lib/app.sh`; `lib/commands.sh` | M | One hook runner and one stop routine |
| T31 | 2026-12-23 | 2026-12-23 | P3 | L7: No `--version` | `wappman` `main` | S | `wappman --version` prints the release version |
| T34 | 2026-12-23 | 2026-12-23 | P2 | The app and monitors keep other open files of the caller: a pipe on fd 3 hangs, a `flock` stays held | `lib/app.sh` `launch_app`; `lib/health.sh` `start_health_checker`; `lib/watcher.sh` `start_inotify_watcher` | S | A lock held by the caller of `start` is free once the caller ends |
| T35 | 2026-12-23 | 2026-12-23 | P3 | Several `restart-app` at the same moment restart the app once, but each runs RESTART_COMMAND | `lib/app.sh` `restart_app` | M | The hook runs once per restart, and can still call wappman |

## Pending verification

Landed, but the check needs a platform or pipeline not available locally.

| Item | Closed by | Verifies when | Fallback |
|---|---|---|---|

## Awaiting external

Blocked on a person or third party. **Not counted as open** — no amount of local work closes it.

| Item | Blocked on | Ready when |
|---|---|---|

## Watching

Known, deliberately not scheduled — each with the reason it is not a defect *yet*, the **trigger**
that would promote it to Open, and the date it was last re-read.

| Item | Why not now | Trigger | Re-read |
|---|---|---|---|
| `stop` can end a monitor between launching the app and saving its PID (`lib/app.sh` `start_app`), leaving a copy it cannot find | The gap is a few instructions; not seen in 20 rounds of `stop` during concurrent restarts | A report, or a failing T6 check | 2026-12-23 |

## Done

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
