# Backlog
Status: In progress

The one living record of open work. Rows move to Done with the commit that closed them and are
never deleted. Evidence is file + symbol, never a line number. `Verified` is the date the row was
last checked against the tree — not when it was opened.

## Open

T1–T31 come from the [2026-12-23 code audit](../audit/2026-12-23-code-audit.md), whose finding ID opens each row.
T32 was found while fixing T3, T33 and T34 while fixing T10, T35 while fixing T15, T36 while fixing T18, T37 while checking T30.
T38 to T40 come from the update to v1.3.0 on the owner's Mac.
Effort: S is one function or file, M is several.
The rows closed after v1.2.5 went out together as v1.3.0, as the owner asked.

| ID | Opened | Verified | Pri | Finding | Evidence | Effort | Acceptance |
|---|---|---|---|---|---|---|---|
| T39 | 2026-12-24 | 2026-12-24 | P3 | CI does not test macOS. Put off by the owner: GitHub has few macOS runners | `.github/workflows/ci.yml` `test` | S | A macOS job runs the smoke and regression tests; until then they are run by hand on a Mac before a release |
| T41 | 2026-12-24 | 2026-12-24 | P3 | When the wappman process that runs a hook is ended, for example by a hook that stops its own service, the temporary file with the output of the hook stays behind | `lib/hooks.sh` `run_hook`; one empty file per run of `tests/regression.sh` on a Mac | S | No new file in the temporary folder after `tests/regression.sh` |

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
| T22 | M9: Configs and logs are world-readable; APP_ARGS is logged | New files are created with mode 600 (`lib/log.sh` `private_file`), the lock is always 600 (`lib/state.sh` `init_state_dir`), and the log has only the number of arguments; `tests/regression.sh` T22 |
| T36 | `restart-monitor` while a restart waits for the minimum interval forgets that restart, so the app keeps the old file content | The waiting restart is kept in the state file and the next watcher takes it over (`lib/watcher.sh` `start_inotify_watcher`); `tests/regression.sh` T36 |
| T34 | The app and monitors keep other open files of the caller: a pipe on fd 3 hangs, a `flock` stays held | The app and both monitors close every open file above 2 (`lib/state.sh` `close_files`); `tests/regression.sh` T34 |
| T35 | Several `restart-app` at the same moment restart the app once, but each runs RESTART_COMMAND | Hook and restart are claimed together, and other callers wait (`lib/app.sh` `claim_restart`, `restart_app`); `tests/regression.sh` T35 |
| T31 | L7: No `--version` | `WAPPMAN_VERSION` in `wappman`; the release workflow compares it with the tag; `tests/regression.sh` T31 |
| T30 | L6: Hook running, process stopping and rotated-log patterns are duplicated | One hook runner (`lib/hooks.sh` `run_hook`), one stop routine for the monitors (`lib/app.sh` `stop_monitor`), one list of rotated logs (`lib/commands.sh` `log_files`); all regression tests pass before and after |
| T24 | M11: Release workflow hides copy errors, has a dead notes fallback, and a movable action tag | `.github/workflows/release.yml` `create-release`: its scripts fail on each fault when run locally, and v1.3.0 was published with it, complete with notes and archive |
| T37 | Ending the file watcher writes `Terminated` into the manager log, and with bash 5.3 also about 20 lines of its own code | Only the loop of the watcher writes its errors to the log (`lib/watcher.sh` `start_inotify_watcher`); `tests/regression.sh` T37 |
| T38 | Since v1.1.0 no service starts on macOS, and the error suggests packages that do not help | One version for both systems ([ADR 0002](../adr/0002-linux-and-macos.md)); smoke and regression tests pass on Linux and macOS; `tests/regression.sh` T38, and T4 for the upgrade from v1.0.8 |
| T40 | File watching does not work on macOS, which has no inotify | There Perl compares the files each second (`lib/watcher.sh` `watch_events`, [ADR 0003](../adr/0003-file-watching-on-macos.md)); `tests/regression.sh` T40, and the other file watching checks now run on macOS too |
