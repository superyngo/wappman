# Bilingual README

Status: Implemented (2026-11-20)

## Context

`repo-docs` principle 4 (SHOULD) says documents are written in English, and notes: "A repo that
has chosen another doc language records it in an ADR." `wappman`'s `README.md` has always
carried both an `## English` and a `## 繁體中文` section, in full, since the first stable
release (`v1.0.0`).

## Decision

Keep `README.md` bilingual (English + 繁體中文). The English section remains the canonical,
complete copy; the Traditional Chinese section is kept in sync with it because wappman has a
Chinese-speaking audience (the author's primary user base) who would otherwise be unable to read
the installation and configuration instructions. This is a deliberate deviation from
`repo-docs` principle 4 for this one file, not for the rest of the documentation tree: every
other document (`CONTEXT.md`, `CHANGELOG.md`, `docs/`) stays English-only per the rule.

Per `repo-docs` principle 15 (MUST — deviating from a MUST principle requires an ADR), this
record is that ADR: it cites `repo-docs 4` (the English-only SHOULD, waived for this file) and
`repo-docs 15` (the ADR requirement for the waiver) as its authority.

## Alternatives rejected

- **English-only README**: simpler to keep in sync, but drops the audience that has used
  wappman in Chinese since `v1.0.0`.
- **Split into `README.md` + `README.zh-TW.md`**: clearer separation, but is a larger change to
  existing install instructions and release assets with no reported problem to fix.

## Consequences

- Every README edit touches both sections in the same commit; a change made to only one is a
  bug.
- CHANGELOG entries and other documentation are not bilingual — this ADR applies to `README.md`
  only.
