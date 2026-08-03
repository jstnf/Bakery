# Execution log — simulator farm (2026-08-02)

Autonomous subagent-driven run. Blockers and ambiguities are resolved by the
orchestrator (Fable) and recorded here; process bookkeeping lives in the SDD
ledger (workspace, deleted after the final review — decisions of record go here).

## Outcome

All 9 tasks completed autonomously (15 commits). Three fix rounds total:
Task 3 (subshell exit-swallow at resolve_or_die call sites), Task 5
(fail-fast regression in the ensure_created refactor + forced-failure
evidence round), Task 9 (tap-failure claim scoped to iphone-only per
findings provenance). Final whole-branch review (most capable model):
MERGE-READY, zero Critical/Important; six minors triaged fine-to-defer
(dispatch arg-strictness, cmd_udid/resolve_or_die duplication, cosmetic
blank-udid stderr line, bootstatus-claim provenance, targets-block
duplication, findings scope-limit sentence).

Empirical verdicts of record (docs/findings/2026-08-02-headless-smoke.md):
rotation UNTRUSTWORTHY (both idioms, structural); headless recordVideo
WORKS (~1s lead-in); parallel drive NO-CROSS-TALK at tap-scale workloads.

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
- **Ruling (Task 3): plan's expected behavior governs over its defective code
  block.** The plan's verbatim `for role in $(targets_from_args "$@")` swallows
  `require_role`'s `exit 1` (command substitution in a for-list doesn't
  propagate failure under `set -e`), contradicting the plan's own Step 4
  expectation. Implementer's variable-capture fix accepted.
- **Empirical result (Task 6): headless rotation is UNTRUSTWORTHY for
  automated observation on both iPhone and iPad** — same failure signature as
  the Simulator.app session in DEVICE_TESTING.md (unswapped screenshot canvas
  with sideways content; degenerate describe-ui root inconsistent with its own
  children; tap from the landscape tree produced no state change). Orchestrator
  source-check: the demo app supports landscape, so this is structural to the
  headless orientation path, not an app lock. Consequence: the spec's hope that
  `baguette orientation` supersedes the "serialize rotation" rule is REFUTED at
  the observation layer; the skill must document rotation as
  COULD-NOT-TEST territory, and the spec's §Risks contingency wording applies.
- **Real device state is shared across tasks by design.** Tasks 2–8 operate on
  the real farm device set (`~/Library/Developer/BaguetteFarm`); that is the
  deliverable being verified, so task independence is bounded by boot order —
  tasks run strictly sequentially.
