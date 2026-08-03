# Execution log — farm improvements cycle 2 (2026-08-03)

Autonomous subagent-driven run; orchestrator (Fable) resolves blockers.
Plan: docs/superpowers/plans/2026-08-03-farm-improvements.md

## Decisions

- **In-place branch `feature/farm-improvements`** (same rationale as cycle 1:
  global symlink + hardcoded paths make a worktree wrong for this repo).
- **Task order is verdict-gated:** hammer (T3) and recording-concurrency (T4)
  run before skill wording (T5) and upstream drafts (T6) finalize.
- **T2 implementer killed a pre-existing baguette serve (pid 47178, ~1h40m,
  browser attached, no pidfile)** to get a clean baseline. Origin unknown
  (likely user-started). Surfaced to user. Post-cycle, --detach + pidfile
  makes ownership visible; unowned servers remain possible from manual runs.
- **Field-report scope correction landed mid-cycle** (author's other session):
  the toast dropped-tap case was a real app bug (SwiftUI empty-stack area not
  hit-testable), not harness flakiness; only the List-button case remains
  harness-attributable. T5 skill wording and upstream draft 03 must cite the
  narrowed evidence and the misattribution lesson.
- **Ruling (T5): contract tap procedure uses the ROLE form** so the pre-tap
  geometry gate always fires; raw-UDID form documented as gate-reduced.
- **Deferred to animation skill (not this cycle):** contact-sheet windows must
  be sized to the measured recording duration (T4 lesson) — belongs in
  inspecting-ios-simulator-animations, noted for a future pass.

## Outcome

All 6 tasks complete (11 commits, 3 fix rounds: T2 kill-guard under set -e,
T4 contact-sheet description corrected from fresh image reads, T5 role-form
directive folded mid-task). Final whole-branch review (most capable model):
MERGE-READY, zero Critical, no blocking Important. Hardening follow-up noted
for next cycle: normalize cmd_tap child-failure exits (unguarded pre-snapshot
captures could pass through a child's raw exit code and collide with the
documented 0/1/2 contract). Six deferred minors triaged fine-to-defer.

Verdicts of record: describe-ui hammer NOT-REPRODUCED (0/900, idle-farm
caveat); recording-under-concurrency SAFE (one recording + two tap-scale
loops); field report corrected mid-cycle (toast no-tap = app bug; List-button
case remains harness-attributable).
