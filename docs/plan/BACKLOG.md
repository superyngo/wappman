# Backlog
Status: In progress

The one living record of open work. Rows move to Done with the commit that closed them and are
never deleted. Evidence is file + symbol, never a line number. `Verified` is the date the row was
last checked against the tree — not when it was opened.

## Open

T1–T31 come from the [2026-12-23 code audit](../audit/2026-12-23-code-audit.md), whose finding ID opens each row.
Effort: S is one function or file, M is several.

| ID | Opened | Verified | Pri | Finding | Evidence | Effort | Acceptance |
|---|---|---|---|---|---|---|---|
| T1 | 2026-12-23 | 2026-12-23 | P0 | C1: v1.0.6 template has a stray `e` line, so new services cannot start; fixed on main, unreleased | `lib/config.sh` `create_config_template` at tag v1.0.6 | S | v1.0.7 released; its archive passes config-then-start; notes explain repairing old configs |
| T2 | 2026-12-23 | 2026-12-23 | P0 | C2: Settings leak between services in `all` commands | `wappman` `execute_for_all`; `lib/commands.sh` `cmd_status_all`; `lib/config.sh` `load_config` | S | With minimal configs, `start all` starts each service and `status all` matches each `status` |
| T3 | 2026-12-23 | 2026-12-23 | P0 | C3: Health checker kills itself on a failed restart, so CRASH_COMMAND never runs | `lib/app.sh` `restart_app`; `lib/health.sh` `start_health_checker` | S | Hook runs once and state is `crashed` after a health-detected crash |
| T4 | 2026-12-23 | 2026-12-23 | P0 | C4: A stale PID file makes `stop` kill an unrelated process | `lib/status.sh` `is_running`; `lib/app.sh` `stop_app`; `lib/commands.sh` `cmd_stop` | M | A PID file naming another process is ignored by `start` and `stop` |
| T5 | 2026-12-23 | 2026-12-23 | P1 | H1: CRASH_RESTART_MAX: 0 gives up after one retry, N never limits an app that dies slowly | `lib/app.sh` `handle_failed_app_start`, `restart_app` | M | 0 retries without limit; N stops after N; count resets after 60 s up, configurable |
| T6 | 2026-12-23 | 2026-12-23 | P1 | H2: No locking: concurrent restarts leave untracked app copies | `lib/app.sh` `restart_app`; `lib/state.sh` `write_state` | M | Concurrent `restart-app` calls leave exactly one instance |
| T7 | 2026-12-23 | 2026-12-23 | P1 | H3: `stop` leaves child processes running | `lib/app.sh` `start_app`, `stop_app`; `lib/commands.sh` `cmd_stop` | M | No child of a wrapper script survives `stop` |
| T8 | 2026-12-23 | 2026-12-23 | P1 | H4: `log-rotate` disconnects a running app from its log | `lib/commands.sh` `cmd_log_rotate` | S | App output reaches the current log after rotation |
| T9 | 2026-12-23 | 2026-12-23 | P1 | H5: SUCCESS_CHECK_COMMAND has no timeout and `exit` in it ends wappman | `lib/hooks.sh` `execute_post_start_command` | S | `exit 1` and a hanging check both count as a failed check |
| T10 | 2026-12-23 | 2026-12-23 | P1 | H6: `start` hangs a caller that reads its output | `lib/health.sh` `start_health_checker`; `lib/watcher.sh` `start_inotify_watcher` | S | `wappman start x \| cat` returns |
| T11 | 2026-12-23 | 2026-12-23 | P1 | H7: `del` can remove shared folders (service named `logs`, custom STATE_DIR) | `lib/commands.sh` `cmd_del` | S | `del` removes only the files of that service |
| T12 | 2026-12-23 | 2026-12-23 | P2 | H8: macOS is claimed but broken; decided Linux-only | `README.md` Overview, Requirements; `lib/config.sh` `preflight_check` | S | README (both languages) says Linux-only with a true minimum bash version |
| T13 | 2026-12-23 | 2026-12-23 | P0 | H9: No tests; releases publish unchecked | `.github/workflows/release.yml`; `test.sh` | S | CI runs shellcheck and a config-then-start test, and a release needs both to pass |
| T14 | 2026-12-23 | 2026-12-23 | P2 | M1: `restart-app all` reports success after a failed restart | `lib/commands.sh` `cmd_restart_app` | S | Failure is printed and exit code is non-zero |
| T15 | 2026-12-23 | 2026-12-23 | P2 | M2: `restart-app` inside the minimum interval does nothing, reports success, and runs the hook | `lib/app.sh` `restart_app` | S | A skipped restart says so and does not run RESTART_COMMAND |
| T16 | 2026-12-23 | 2026-12-23 | P2 | M3: One failed preflight aborts the rest of `start all` | `lib/config.sh` `preflight_check` | S | Remaining services still start |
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
| T27 | 2026-12-23 | 2026-12-23 | P3 | L3: `status <name>` shows a crashed app as stopped | `lib/commands.sh` `cmd_status` | S | It shows `crashed` |
| T28 | 2026-12-23 | 2026-12-23 | P3 | L4: `del` suggests a `-y` flag that does not exist | `lib/commands.sh` `cmd_del` | S | Flag exists or the message is gone |
| T29 | 2026-12-23 | 2026-12-23 | P3 | L5: Dead functions, unused variables, a duplicated line | `lib/app.sh` `shutdown_on_crash`, `shutdown_all`; `lib/hooks.sh` `execute_post_start_command` | S | Removed |
| T30 | 2026-12-23 | 2026-12-23 | P3 | L6: Hook running, process stopping and rotated-log patterns are duplicated | `lib/hooks.sh`; `lib/app.sh`; `lib/commands.sh` | M | One hook runner and one stop routine |
| T31 | 2026-12-23 | 2026-12-23 | P3 | L7: No `--version` | `wappman` `main` | S | `wappman --version` prints the release version |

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

## Done

| ID | Finding | Closed by |
|---|---|---|
