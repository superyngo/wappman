# One wappman for Linux and macOS, with Perl for what they do not share

Status: Implemented (2026-12-24)

## Context

The audit of 2026-12-23 (finding H8) found macOS half supported and decided on Linux only. v1.1.0 to v1.3.0 then
used `flock`, `setsid`, sessions in `ps` and `/proc`, none of which macOS has, so no service started there. But the
owner runs services with wappman on a Mac. That use was not known when the decision was made.

## Decision

This replaces the Linux-only decision of the audit: one wappman runs on both systems.

- The code is the same on both wherever possible, so that tests on Linux also cover macOS. It runs in Bash 3.2, the
  version that macOS has.
- Perl does what neither Bash nor macOS offers: locks, sessions, time limits and date arithmetic. The locks are of the
  same kind as those of `flock`, so an older wappman that still runs respects them.
- Two things differ per system. Linux identifies a process by `/proc` and finds what an app started by its session, as
  before: services that run during an upgrade stay known. macOS uses `ps` and the process group.
- File watching stays Linux only.

## Alternatives rejected

- **Linux only**, with v1.0.8 on the Mac: that version loses track of processes and gets no fixes.
- **Packages from Homebrew** (util-linux, a newer Bash): do not replace `/proc` or sessions in `ps`.
- **Perl on macOS only**, util-linux on Linux: no new requirement on Linux, but two versions of the locks, of which
  CI would test one.

## Consequences

- Perl is a requirement on Linux too.
- On macOS, `stop` does not find a process that moved to a process group of its own.
- CI has no macOS job yet: the tests are run by hand on a Mac before a release.
- `tests/regression.sh` T38 rejects commands and syntax that macOS lacks.
