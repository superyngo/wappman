# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### 2026-12-26

- docs: older Done rows of the backlog are in `docs/plan/BACKLOG-done.md`
- docs: update to repo-guides 5.6.1 (instructions v9): facts about the host or another repo are found through the host index
- docs: a session start reads the three most recent changelog days, not the whole file (`CONTEXT.md` §Reading order)

### 2026-12-25

- docs: update to repo-guides 5.4.0

## [1.4.0] - 2026-12-24

**After upgrading, run `wappman restart-monitor <name>` for each running service with file watching.**
That one run still writes the old lines into the log.

**On macOS, after upgrading from v1.0.x, run `wappman restart <name>` for each running service.** Until then its old health
checker goes on, and `stop` does not find the processes that the app started.

### Changed

- wappman now needs Perl, also on Linux. It no longer needs `flock` and `setsid` from util-linux, nor `timeout`.

### Fixed

- wappman works on macOS again, with the tools that macOS has. From v1.1.0 to v1.3.0, `start` refused every service there and
  suggested packages that did not help. File watching needs no package there: wappman checks the files each second.
- `stop` and `restart-monitor` no longer write `Terminated`, or with bash 5.3 about 20 lines of wappman's own code, into the
  manager log of a service with file watching.

## [1.3.0] - 2026-12-23

**After upgrading, run `wappman restart-monitor <name>` for each running service with a health check or file watching.**
An app that is running keeps the caller's open files until it is restarted.

### Added

- `wappman --version` prints the version.

### Changed

- The release workflow stops if a file or the notes of the version are missing, or if the tag is not the version that
  `--version` prints. The actions it uses are pinned to commits.
- Internal: the hooks share one runner and the monitors one stop routine. Nothing changes for users.

### Security

- New config and log files can be read only by their owner (mode 600). They used to get the default mode, usually 644, so
  other users could read them if the folder was open to them. Existing files keep their mode; to close them, run
  `chmod 600 ~/.config/wappman/*.conf ~/.local/state/wappman/logs/*` (adjust it if you changed the paths).
- The manager log no longer contains `APP_ARGS` and `SUCCESS_CHECK_COMMAND`; `status <name>` still shows them. Old logs keep
  what was written: delete them if they contain a password.
- Another user can no longer hold a service's lock file, which made commands such as `restart-app` hang. This also fixes the
  mode of existing lock files.

### Fixed

- Several restarts of one service at the same moment run `RESTART_COMMAND` once for each restart that is done. It used to
  run for each caller, even if the app was restarted only once. The hook can still call wappman, but a `restart-app` for
  its own service is now refused; it used to run the hook again and again.
- The app and the monitors no longer keep files open that belong to the program that called wappman. A lock (`flock`) that
  this program held stayed taken, and a pipe other than its output never ended. An app that was given an open file on
  purpose no longer gets it; it lost it anyway when wappman restarted it.
- `restart-monitor` no longer forgets a restart that waits for `RESTART_MIN_INTERVAL` after a file change. The app used to
  keep the old file content until the next change.

## [1.2.5] - 2026-12-23

**After upgrading, run `wappman restart-monitor <name>` for each running service with file watching.**

### Fixed

- A watched file or `RESTART_FILE` changed within `RESTART_MIN_INTERVAL` of the last start now restarts the app once the
  interval has passed. The change used to be ignored, so the app kept the old content. Several changes give one restart.
  An app that writes new content to its own watched file after every start is now restarted again and again; the interval
  used to hide that. If it writes the same content each time, it is not.

## [1.2.4] - 2026-12-23

**After upgrading, run `wappman restart-monitor <name>` for each running service with a health check or file watching.**
That one run can take 10 seconds.

### Changed

- `restart-app` within `RESTART_MIN_INTERVAL` of the last start now says that nothing was restarted and gives exit code 1.
  It used to report success, and ran `RESTART_COMMAND` although the app was not restarted.
- `APP_LOG_FILE=""` now merges the app's output with the manager log, as documented. It used to go to the default file
  `app_<name>.log`; that file stays, and `del` no longer deletes it.

### Fixed

- `restart-app all` no longer reports success after a failed restart, and `restart-app <name>` now prints why it ends with
  an error.
- `status <name>` shows a crashed app as `crashed`, like `status all`, not as `stopped`.
- `stop` and `restart-monitor` no longer wait until `STOP_TIMEOUT` for the health checker, and leave no `sleep` process
  behind.
- The state file and the log show the real PIDs of the monitors.
- `WATCH_FILES` and `RESTART_FILE` also work with a file name without a folder. It means the folder in which you run wappman.
- State values with `&`, `|` or `\`, such as the path of a watched file, are stored correctly.
- README: wappman runs on Linux only and needs bash 4.4 or later (it said Linux/Unix and 4.0; file watching fails on older
  versions). The install steps for a downloaded release now match its file and folder names, and a `starting` state and
  automatic log rotation, which never existed, are gone.

## [1.2.3] - 2026-12-23

**After upgrading, run `wappman restart-monitor <name>` for each running service with a health check or file watching.**
Monitors started by an older version keep the old behaviour, and one that a closed terminal ended stays down until then.

### Fixed

- `start`, `restart`, `restart-monitor` and `restart-app` no longer hang a caller that reads their output, such as
  `wappman start x | cat` or `out=$(wappman start x)`. The health checker and file watcher kept that output open. They
  now write to the manager log.
- The health checker and file watcher keep running when the terminal that ran only `wappman start` closes, as with
  `ssh -t host wappman start x`. They used to end silently, and a crashed app was then not restarted.
- The automatic tests now also cover the file watcher; `inotifywait` was missing there.

## [1.2.2] - 2026-12-23

**After upgrading, run `wappman restart-app <name>` for each running service whose log was rotated by an older version.**
Its app still writes to the old file.

### Fixed

- `log-rotate` no longer disconnects a running app from its log. New output used to go to the dated file, and was lost
  when that file was deleted after `LOG_RETAIN_DAYS`. It now copies the log and then empties it, which needs free space
  for the copy. Lines written in the instant between the two steps can be lost.
- `wappman log` keeps showing new lines after a rotation, and a log that is a symlink stays one.
- `log-rotate` leaves the log as it is and returns an error code if it cannot be copied.

## [1.2.1] - 2026-12-23

### Fixed

- `del` removes only wappman's own files. It used to remove the whole STATE_DIR with everything in it, and for a service
  named `logs` the logs of all services. A state folder that holds other files now stays.
- `del` keeps logs and state files that another service also uses, and names that service.
- `clean` no longer removes `.pid`, `.id` and `.state` files that are not wappman's.
- `del` without a terminal no longer suggests a `-y` flag, which does not exist.

## [1.2.0] - 2026-12-23

**After upgrading, run `wappman restart <name>` for each running service whose APP_EXEC is a script.** That first restart
can still leave a child of the old app running, so check once with `ps`.

### Changed

- `stop`, `restart` and `restart-app` end every process the app started, also helpers that a script leaves running on
  purpose. Only a process that creates its own session (`setsid`, a daemon) stays.
- Apps run in a session of their own, without a terminal: they cannot ask for input through `/dev/tty`.
- `setsid` from util-linux and `ps` and `pkill` from procps are required. Minimal container images may lack procps.

### Fixed

- `stop` and restarts no longer leave the real program running when APP_EXEC is a wrapper script. This includes a wrapper
  that has died or that exits at once, after which each restart added another copy.
- `clean` and `del` refuse while a process started by the app is still running.

## [1.1.0] - 2026-12-23

**After upgrading, run `wappman restart <name>` for each running service.** Health checkers and file watchers started by
an older version do not use the new lock, and can still start a second copy of the app during `restart-app`.

### Added

- `CRASH_RESET_AFTER` (default 60): seconds an app must stay up before its restart count goes back to 0.
- `SUCCESS_CHECK_TIMEOUT` (default 30): time limit for SUCCESS_CHECK_COMMAND. Raise it if your check takes longer.
- `status` shows `restarting` while wappman keeps trying to bring an app back.

### Changed

- `CRASH_RESTART_MAX=0`, the default, now really retries without limit, at every health check. A service whose first start
  fails is also retried in the background; `start` still reports the failure. `stop` ends the retries.
  With 0, CRASH_COMMAND runs once per outage.
- SUCCESS_CHECK_COMMAND runs in its own shell. **Variables and functions from the config file that it uses must be
  exported** (`export NAME`, `export -f name`).
- `flock` from util-linux is required. Most distributions have it; the BusyBox version is not enough.

### Fixed

- Commands, health checks and file changes that happen at the same time no longer start extra copies of an app that
  `stop` cannot find.
- `CRASH_RESTART_MAX` with a number now also stops an app that crashes some time after each start.
- `exit` in SUCCESS_CHECK_COMMAND no longer ends wappman, and a hanging check no longer blocks it.
- CRASH_COMMAND no longer runs twice when the success check fails.

### 2026-12-23

- test: wait for the `restarting` state, which `status` misses for a moment during each attempt
- fix: SUCCESS_CHECK_COMMAND runs in its own shell with a time limit, the new `SUCCESS_CHECK_TIMEOUT` (default 30 s), so
  `exit` or a hanging check counts as a failed check. Config variables it uses must now be exported (BACKLOG T9)
- fix: `CRASH_RESTART_MAX` works as documented. 0 keeps retrying at every health check, also after a failed `start`, and
  shows as `restarting`; a number also stops an app that dies slowly. The count resets after the new
  `CRASH_RESET_AFTER` (default 60 s). CRASH_COMMAND runs once per outage, no longer before the retries when the success
  check fails (BACKLOG T5, T32)
- fix: one lock per service, so commands, health checks and file changes can no longer start or stop the same app at
  once and leave copies that `stop` cannot find. `stop` waits up to 60 s for a running command. CRASH_COMMAND now runs
  after the service is marked `crashed`, so it can call `wappman start`. Needs `flock` from util-linux (BACKLOG T6)

## [1.0.8] - 2026-12-23

### Fixed

- `start all`, `status all` and the other `all` commands no longer mix up settings between services, and one broken
  service no longer stops the rest.
- CRASH_COMMAND now runs, and the service is marked `crashed`, when the health checker cannot restart an app. With the
  default `CRASH_RESTART_MAX=0` this happens after one retry, so crash alerts may appear that were missing before.
- `stop` no longer kills an unrelated process that reused an old PID, and `start` no longer refuses because of one.
  Services started by v1.0.7 or older can still be managed after upgrading.

### 2026-12-23

- test: make the regression tests run on Ubuntu 26.04, the current CI image
- ci: run `tests/regression.sh` on every push and before each release
- fix: a stale PID file no longer makes `stop` kill, or `start` and `status` trust, an unrelated process that got the
  same PID. Each PID now has an `.id` file next to it with boot ID and start time; services started by v1.0.7 or
  older are still recognised (BACKLOG T4)
- fix: after a failed restart the health checker no longer kills itself, so CRASH_COMMAND runs and the service is
  marked `crashed` (BACKLOG T3); file the duplicate crash hook of a failing SUCCESS_CHECK_COMMAND as T32
- fix: `all` commands run each service in its own subshell, so settings no longer leak from one service to the next
  and one broken config or failed preflight no longer stops the rest (BACKLOG T2, T16); adds `tests/regression.sh`
- docs: close BACKLOG T1, verified on the published v1.0.7 archive

## [1.0.7] - 2026-12-23

### Fixed

- Fix syntax error in config.sh (b212dc5, 2026-04-23): in v1.0.6, every config made by `wappman config` contained a
  stray `e` line, so the service failed to start with `e: command not found`.
  **Configs created with v1.0.6 stay broken after upgrading.** Repair each one with:
  `sed -i '/^e$/d' ~/.config/wappman/<service>.conf`

### 2026-12-23

- ci: gate releases on shellcheck and a smoke test (`tests/smoke.sh`, `.github/workflows/ci.yml`); the release
  workflow also runs the smoke test on the packed archive before publishing (BACKLOG T13)
- docs: record the 2026-12-23 code audit with its repro scripts (`docs/audit/2026-12-23-code-audit.md`), file its 31
  findings as BACKLOG T1–T31, and record two decisions: Linux-only, and crash count reset after 60 s (configurable)

### 2026-12-17

- docs: re-pin to repo-guides 5.2.0 (5.1.2 nest-only, 5.1.3 work-only, 5.2.0 new SHOULDs conduct.sync-on-touch/conduct.backup-ledger — none apply here): no new MUST, no template change, instructions stays v7

### 2026-12-16

- docs: re-pin to repo-guides 5.1.1 (5.1.0 new SHOULDs docs.backlog-archive/docs.changelog-window/docs.summary-line; 5.1.1 a procedure wording fix): no new MUST, instructions stays v7; no BACKLOG.md; repo cuts releases so changelog-window n/a

### 2026-12-11

- docs: re-pin to repo-guides 5.0.0 (instructions v7; 5.0.0 changes only the work profile): CONTEXT gains `VCS: git`. Skipped instructions v7 hunks: H1 (work MUST rules in the precedence line), H2/H3 (`VCS: none` readings)

### 2026-12-10

- docs: adopt repo-guides 4.0.0, replacing the frozen repo-docs: `Guide:` line in `CONTEXT.md`; new `AGENTS.md` (instructions template v6) pins every MUST conduct rule of the dev profile; ADR 0001's language exception becomes `Overrides: docs.language` (`README.md` is bilingual; the English section is canonical and the Traditional Chinese one follows it); `CLAUDE.md` is the single line `@AGENTS.md`

### 2026-11-20

- docs: add documentation skeleton (`CONTEXT.md`, `docs/reference/`, `docs/adr/`, `docs/spec/`,
  `docs/plan/`, `docs/debug/`, `docs/audit/`, `docs/plan/BACKLOG.md`)
- docs: add `docs/adr/0001-bilingual-readme.md` recording the bilingual README decision
- docs: fold `struckture.md`'s per-module function list into README's Directory Structure
  (English and 繁體中文) and remove `struckture.md`
- docs: document `RESTART_COMMAND` and the `WAPPMAN_EVENT_*` variables in README (both language
  sections)
- docs: fix `[1.0.3]` heading spacing

## [1.0.6] - 2026-02-24

### Fixed

- 修復 macOS sed -i 相容性問題，改用臨時檔案方式

## [1.0.5] - 2026-02-23

### Fixed

- 修復 macOS 上 `local -n`（nameref）不相容問題，改用 `eval` 實現，相容 bash 3.2+（macOS 內建版本）

## [1.0.4] - 2026-02-23

## [1.0.3] - 2026-02-11

### Added

- **RESTART_COMMAND**: 新增可在應用程式重啟前執行的自定義命令
  - 支援所有重啟場景（手動重啟、健康檢查重啟、文件變更重啟）
  - 可用於備份、通知、資源清理等操作
  - 執行失敗不影響重啟流程（僅記錄警告）
  - 支援 timeout 防止卡住

- **EVENT_INFO**: 統一的事件資訊環境變數機制
  - 所有 hook 命令（SUCCESS_CHECK_COMMAND、CRASH_COMMAND、RESTART_COMMAND）現在都可以存取事件上下文
  - 新增環境變數：
    - `WAPPMAN_EVENT_TIMESTAMP`: 事件時間戳
    - `WAPPMAN_EVENT_TIMESTAMP_UNIX`: Unix 時間戳
    - `WAPPMAN_EVENT_TYPE`: 事件類型（start, restart, success_check, crash）
    - `WAPPMAN_EVENT_TRIGGER`: 觸發原因（manual, health_check, file_change 等）
    - `WAPPMAN_SERVICE_NAME`: 服務名稱
    - `WAPPMAN_APP_EXEC`: 應用程式路徑
    - `WAPPMAN_STATE_DIR`: 狀態目錄
    - `WAPPMAN_MANAGER_LOG`: Manager 日誌路徑

### Changed

- SUCCESS_CHECK_COMMAND 現在接收觸發原因參數，提供更豐富的上下文資訊
- CRASH_COMMAND 除了原有的 `WAPPMAN_CRASH_REASON` 和 `WAPPMAN_CRASH_COUNT`，現在也包含完整的事件資訊

### Improved

- 更好的可觀測性：所有 hook 執行時都有完整的事件上下文
- 更靈活的自定義操作：可在重啟流程的不同階段執行自定義邏輯

## [1.0.2] - 2026-02-10

### Added

- Initial release of wappman
- Service lifecycle management (start, stop, restart)
- Health monitoring with configurable intervals
- File watching with inotify support
- Automatic crash recovery with retry limits
- Post-start validation commands
- Crash notification hooks
- Multi-service management
- Status reporting and uptime tracking
- Centralized logging with rotation
- XDG Base Directory specification compliance
- Configuration template generation
- Interactive service selection
- Comprehensive documentation (English and Traditional Chinese)

### Features in Detail

#### Core Service Management

- Start, stop, and restart services individually or all at once
- Process state tracking with PID management
- Graceful shutdown with configurable timeout
- Force kill fallback for stuck processes

#### Monitoring Capabilities

- Periodic health checks to ensure service availability
- File system watching for configuration changes
- Custom restart trigger files
- Automatic restart on file modifications

#### Crash Handling

- Configurable maximum restart attempts
- Success validation commands after startup
- Custom crash notification commands
- Detailed crash logging

#### Logging System

- Separate logs for manager and application
- Automatic log rotation based on retention days
- Real-time log viewing with tail -f
- Configurable log file locations

#### Configuration Management

- User-friendly configuration templates
- Per-service configuration files
- Environment variable support
- Relative and absolute path handling

#### State Management

- State persistence across restarts
- Lock file protection
- Uptime tracking
- Service status reporting

## [1.0.0] - 2026-02-09

### Added

- First stable release
- Complete feature set as described above
- English and Traditional Chinese documentation
- MIT License

[Unreleased]: https://github.com/superyngo/wappman/compare/v1.4.0...HEAD
[1.4.0]: https://github.com/superyngo/wappman/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/superyngo/wappman/compare/v1.2.5...v1.3.0
[1.2.5]: https://github.com/superyngo/wappman/compare/v1.2.4...v1.2.5
[1.2.4]: https://github.com/superyngo/wappman/compare/v1.2.3...v1.2.4
[1.2.3]: https://github.com/superyngo/wappman/compare/v1.2.2...v1.2.3
[1.2.2]: https://github.com/superyngo/wappman/compare/v1.2.1...v1.2.2
[1.2.1]: https://github.com/superyngo/wappman/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/superyngo/wappman/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/superyngo/wappman/compare/v1.0.8...v1.1.0
[1.0.8]: https://github.com/superyngo/wappman/compare/v1.0.7...v1.0.8
[1.0.7]: https://github.com/superyngo/wappman/compare/v1.0.6...v1.0.7
[1.0.6]: https://github.com/superyngo/wappman/compare/v1.0.5...v1.0.6
[1.0.5]: https://github.com/superyngo/wappman/compare/v1.0.4...v1.0.5
[1.0.3]: https://github.com/superyngo/wappman/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/superyngo/wappman/compare/v1.0.0...v1.0.2
[1.0.0]: https://github.com/superyngo/wappman/releases/tag/v1.0.0
