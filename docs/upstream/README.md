# Upstream issue drafts (baguette)

The seven files in this directory are drafts of potential issues against
[tddworks/baguette](https://github.com/tddworks/baguette), written up from
real usage while validating a NotiWindow branch on a local three-device
simulator farm. They are **drafts only — not filed, by decision 2026-08-03.**
Each is self-contained (repro steps, exact observed numbers, environment)
so that the project owner can file any of them as-is later if they choose,
but no issue has been opened and no network call has been made on their
behalf.

07 (`07-stream-emits-no-frames.md`) was added 2026-08-24: `baguette stream`
emits its multipart header and then zero frames at 0.1.85.
