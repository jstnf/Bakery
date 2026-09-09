# Upstream issue drafts (baguette)

Seven of the eight files in this directory (01–07) are drafts of potential
issues against [tddworks/baguette](https://github.com/tddworks/baguette),
written up from real usage while validating a NotiWindow branch on a local
three-device simulator farm. They are **drafts only — not filed, by decision
2026-08-03.** Each is self-contained (repro steps, exact observed numbers,
environment) so that the project owner can file any of them as-is later if
they choose, but no issue has been opened and no network call has been made
on their behalf. The eighth (08, see below) is a CoreSimulator/`simctl`
finding, not a baguette one — there's no public tracker for it, so it's kept
here for the same reason as the others: it directly shaped this repo's code.

07 (`07-stream-emits-no-frames.md`) was added 2026-08-24: `baguette stream`
emits its multipart header and then zero frames at 0.1.85.

08 (`08-recordvideo-damage-driven-timeline.md`) was added 2026-08-27, and
revised 2026-08-29 after a code review's requested control experiment
disproved its first conclusion — it documents an Apple `simctl`/
CoreSimulator quirk found while implementing `farm record` (Task 9):
`recordVideo`'s reported duration reflects only the span of actual on-screen
change, not wall-clock recording time, on both a device's first and later
recordings. Kept here for the same reason as 07 (it directly shaped this
repo's code), not because there's anywhere to file it.
