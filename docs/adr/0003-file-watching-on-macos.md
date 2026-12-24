# File watching on macOS checks the files each second

Status: Implemented (2026-12-24)

## Context

[ADR 0002](0002-linux-and-macos.md) kept file watching Linux only, because macOS has no inotify. The owner needs it on
the Mac too. macOS has its own notifications (FSEvents, kqueue), which a script can use through the Homebrew package
fswatch. We tried fswatch 1.22.0 on the owner's Mac next to a loop in Perl that compares the files once a second.

## Decision

This replaces "File watching stays Linux only" of ADR 0002.

- On macOS, Perl compares the inode, size and time of writing of each file once a second. A change counts once the file
  has stayed the same for a second. Everything after that is the same code as on Linux.
- Linux keeps `inotifywait`, which reports a change at once and knows when a file was closed.

## Alternatives rejected

- **fswatch**: one more package to install. It also reports new permissions, reports files that are still being
  written, gives real paths that differ from those in the config, and finds a `RESTART_FILE` that does not exist yet
  only by watching the whole folder with everything below it.
- **Perl on Linux too**: one way for both systems and no inotify-tools, but slower for those who have it today.

## Consequences

- On macOS a restart follows a change after 1 to 2 seconds. Restarting the monitor in that time loses the change.
- A file whose writing pauses for more than a second may cause a restart too early, and another one at its end.
- CI, which has no macOS, does not test this loop.
