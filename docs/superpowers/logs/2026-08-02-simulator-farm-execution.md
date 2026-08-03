# Execution log — simulator farm (2026-08-02)

Autonomous subagent-driven run. Blockers and ambiguities are resolved by the
orchestrator (Fable) and recorded here; process bookkeeping lives in the SDD
ledger (workspace, deleted after the final review — decisions of record go here).

## Decisions

- **In-place feature branch instead of a worktree.** The plan's verification
  steps, the scratchpad paths, and Task 9's `~/.claude/skills/simulator-farm`
  symlink all reference `/Users/justin/dev/ios/Bakery` directly; a worktree
  would produce a symlink to a transient path and split real global state
  (device set, installed apps) from the reviewed code. Branch
  `feature/simulator-farm` provides the isolation instead.
- **Real device state is shared across tasks by design.** Tasks 2–8 operate on
  the real farm device set (`~/Library/Developer/BaguetteFarm`); that is the
  deliverable being verified, so task independence is bounded by boot order —
  tasks run strictly sequentially.
