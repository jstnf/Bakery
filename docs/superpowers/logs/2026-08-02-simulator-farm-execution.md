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
- **`baguette lifetime --detach` stays a warning, not an enforced default**
  (Task 2 implementer concern). Changing it is machine-wide state; the farm
  only surfaces the exact command. Revisit if an incidental Simulator.app quit
  ever takes the farm down in practice.
- **Observation (Task 2): simctl "Booted" precedes SpringBoard rendering.**
  Right after first boot, a screenshot can capture the Apple boot-progress
  screen for ~1–2 min. Consequence for agents: after `farm up` on a cold farm,
  screenshot-verify readiness before deriving coordinates. To be reflected in
  the skill (Task 9).
- **Real device state is shared across tasks by design.** Tasks 2–8 operate on
  the real farm device set (`~/Library/Developer/BaguetteFarm`); that is the
  deliverable being verified, so task independence is bounded by boot order —
  tasks run strictly sequentially.
