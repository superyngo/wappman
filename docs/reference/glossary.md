# Glossary

**Service**:
A single managed application instance, identified by `SERVICE_NAME`, with its own config file,
state directory, and log files.
_Avoid_: App, process (both used informally in README for the user's managed program).

**Hook command**:
A user-configured shell command (`SUCCESS_CHECK_COMMAND`, `CRASH_COMMAND`, `RESTART_COMMAND`)
executed by wappman at a lifecycle event, with event context exported via `WAPPMAN_EVENT_*`
environment variables.
_Avoid_: Callback.

**Crash**:
The state (`crashed`) of a service whose process exited unexpectedly or failed its success check, after
`CRASH_RESTART_MAX` automatic restarts. The count goes back to 0 once the process has been up for
`CRASH_RESET_AFTER` seconds. With `CRASH_RESTART_MAX=0` and health checks on, a service is never crashed: it is
`restarting` until it starts again.
_Avoid_: —
