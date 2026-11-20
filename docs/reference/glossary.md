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
A service state reached when its process exits unexpectedly or fails its success check, up to
`CRASH_RESTART_MAX` restart attempts.
_Avoid_: —
