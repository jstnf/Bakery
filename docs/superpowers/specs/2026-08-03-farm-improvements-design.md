# Farm Improvements (Cycle 2) — Design

**Date:** 2026-08-03
**Status:** Approved
**Grounding:** `docs/findings/2026-08-03-notiwindow-field-report.md` (first substantial
field use: ~300 gestures, five agents), plus the cycle-1 findings in
`docs/findings/2026-08-02-headless-smoke.md`. Both are immutable source records; this
cycle appends new dated findings sections rather than editing them.

## Scope decision

Local hardening + two empirical tests now; upstream issues are DRAFTED ONLY
(`docs/upstream/`), never filed — user decision, 2026-08-03.

## Problem (from the field report, by cost)

1. **P0:** one observed instance of `describe-ui` returning a *different device's*
   geometry under concurrency (iphone UDID → iPad-shaped `1032x1376` root). A
   structurally plausible wrong tree fabricates false FAILs; only the contract's
   dimension check caught it.
2. **P1:** taps deliver `{"ok":true}` but silently no-op, then succeed on retry —
   ambiguous alone, dangerous when PASS means "nothing happens".
3. **P1:** short swipes (≈20 pt) at default duration are recognized as taps; reliable
   only at `duration ≥ 1.0s` — produced a false FAIL against a spring-back check.
4. **P2:** SwiftUI modifier-drawn visuals (toast capsules) expose no a11y frame; agents
   pixel-diffed to recover bounds (worked: x≈120–270 pt on `small`, but slow/fragile).
5. **P2:** `farm serve` dies with its parent shell.
6. **P3:** verified-tap procedure is boilerplate every agent reimplements; screenshot
   round-trips are the dominant token cost.
7. **P3:** recording-under-concurrency untested → animation passes serialized (real
   wall-clock cost).
8. Rotation failure independently reproduced (default set + Simulator.app path, same
   numbers) — structural confirmation. A full agent-pass was lost before the warning was
   read; keyboard-raise discovered as a fully-observable resize trigger (container
   deltas: 301 pt on iphone, 378 pt on ipad).

## Deliverables

### D1 — `farm tap` (verified tap, a11y-diff based)

`farm tap <role|udid> <x> <y> [--retries N] [--duration s]` in `bin/farm`.

Flow:
1. Resolve target: known role → UDID via `udid_for` (error if not created); anything
   else is treated as a raw UDID.
2. Pre-snapshot: `describe-ui … 2>/dev/null` → normalized projection.
3. **Geometry sanity gate (exit 2 on failure):**
   - Role targets: pre-snapshot root frame must match the role's portrait reference —
     iphone `402x874`, ipad `1032x1376`, small `390x844` — and the gate refuses BEFORE
     tapping. (References live next to the matrix in `bin/farm`; a matrix edit must
     update both.)
   - Raw-UDID targets: no reference exists pre-tap, so the tap proceeds; the gate then
     requires pre- and post-snapshot root frames to agree. Disagreement (a swap
     mid-call = poisoned read) suppresses the diff and exits 2 — the tap may have
     landed, but its verification is untrustworthy and the caller must not conclude
     anything from it.
   - Rationale: this is the field report's P0 guard promoted from prose into the tool.
     The gate refuses rather than warns because a wrong-geometry tree fabricates results.
4. Tap via `baguette tap` with `--width/--height` taken from the pre-snapshot root —
   callers never hand-carry the coordinate space.
5. Post-snapshot → diff of normalized projections. Non-empty → print compact changed-node
   list (label, value, frame) to stdout, exit 0.
6. Empty diff → retry (re-tap + re-snapshot) up to `--retries` (default 2). Still empty →
   exit 1 with a one-line "no observable a11y change after N taps" to stderr.

Normalization: jq projection of each node to `{role, label, value, frame}` with frames
rounded to integers, sorted deterministically — float jitter and reordering must not read
as change. Diff = line diff of the two projections.

Non-goals: no screenshot fallback inside `farm tap` (agents escalate to the manual
screenshot procedure when the diff is empty-but-suspect or the change is visual-only);
no `--expect-none` mode (checks whose PASS is "nothing happens" are procedural — see D3's
prove-live-first rule — because a dropped tap is indistinguishable from a correct no-op
at the tool level).

### D2 — `farm serve --detach` / `--stop`

- `--detach`: run the existing pre-flight unchanged; then start
  `baguette serve` via `nohup … & disown`, write PID to `$FARM_SET/.serve.pid`, poll
  `/simulators.json` (up to ~10 s) until it answers, print URL + PID to stderr, exit 0.
  Poll timeout → kill the child, report failure, exit 1.
- `--stop`: if `.serve.pid` exists and the process is alive, kill it, remove the pidfile,
  exit 0; stale pidfile → remove it and say so; no pidfile → check the port and report
  what (if anything) is listening, exit 1.
- Foreground `farm serve` (no flag) unchanged. Pidfile lives inside the device set so
  per-farm isolation extends to serve state.

### D3 — Skill + contract updates

In `skills/simulator-farm/SKILL.md` and `references/agent-contract.md`:

1. **Rotation warning becomes Driving rule #1** (field report: a full agent-pass was lost
   to discovering it late).
2. **Dropped-tap rule:** `{"ok":true}` means delivered, not effected; observed dropped
   taps on `small` and `ipad` with success acks. Default tap procedure is `farm tap`.
   For checks whose PASS is "nothing happens" (passthrough, opt-out toasts, sub-threshold
   swipes): **prove the coordinates live first** — demonstrate the same coordinates
   produce an effect in a case where they should, then run the no-op check.
3. **Swipe-duration rule:** a swipe that must register as a drag (not a tap) needs
   `duration ≥ 1.0s`; observed misclassification at 0.15–0.3 s on ipad with ~20 pt travel.
4. **Keyboard-raise technique:** sanctioned resize trigger — fully observable, reversible,
   unaffected by the rotation bug; measured container-size deltas 301 pt (iphone) /
   378 pt (ipad). Positioned as the replacement for rotation-based resize checks.
5. **SwiftUI bounds recovery:** new `references/pixel-diff-bounds.md` documenting the
   with/without screenshot diff against background color as the sanctioned technique,
   using the field report's capsule example (x≈120–270 pt on `small`); SKILL.md points
   to it.
6. **describe-ui trust rule:** dimension-check EVERY describe-ui read against expected
   geometry (not just the first); wording about concurrent describe-ui reliability is
   gated by D4's verdict.
7. Parallel-safety wording for recording is gated by D5's verdict.

### D4 — Empirical test: describe-ui concurrency hammer

`tests/describe-concurrency-smoke.sh`: for each of the three devices concurrently, run
~300 sequential `describe-ui` calls, asserting each returned root frame matches that
device's reference; log any mismatch with iteration number, UDID, and observed frame.
Appends a dated `## describe-ui under concurrency (2026-08-03)` section to the findings
doc with verdict REPRODUCED (n/N + evidence) or NOT-REPRODUCED (N clean iterations).
Either way the every-read dimension check (D3.6) ships — one field observation stands
regardless; the verdict only decides whether the skill flags concurrent describe-ui as
actively suspect versus rarely-wrong-but-guarded.

### D5 — Empirical test: recording under concurrency

One `recordVideo` on `iphone` while `ipad` and `small` each run a ~60-tap loop
(`farm tap` once it exists, plain `baguette tap` otherwise). Verify: movie non-trivial,
contact sheet shows correct temporal frames, and both tap loops remained responsive
(no error acks, expected state changes present). Appends a dated findings section with
verdict SAFE / UNSAFE / PARTIAL; D3.7's skill wording follows it.

### D6 — Upstream issue drafts (docs/upstream/, six files, never filed)

Self-contained markdown drafts against tddworks/baguette, each with our observed
numbers and repro steps: (1) describe-ui cross-device geometry under concurrency
(includes D4 data either way — a non-repro with N clean iterations is still useful
context for the one-shot field observation); (2) echo served UDID in describe-ui JSON;
(3) tap ack semantics / `--expect-change`; (4) short-swipe interpolation so drags read
as drags; (5) expose painted bounds for modifier-drawn SwiftUI content; (6) serve
daemon/detach mode.

## Order of execution

D4 runs BEFORE D3/D6 finalize (its verdict gates wording). D1 before D5 (the tap loops
prefer `farm tap`). Suggested plan order: D1 → D2 → D4 → D5 → D3 → D6.

## Error handling

- `farm tap` inherits farm conventions: data → stdout, diagnostics → stderr, distinct
  exit codes (0 change / 1 no-effect / 2 geometry-refused).
- Hammer/recording tests fail loudly per device and never touch the default set.
- `--detach` never leaves a half-started server: poll-timeout kills the child.

## Acceptance

1. `farm tap iphone <x> <y>` on a live-target coordinate prints a non-empty diff, exit 0;
   on a dead coordinate exits 1 after retries; with a wrong-geometry tree (simulated)
   exits 2 without tapping.
2. `farm serve --detach` survives its parent shell (verified by polling after the shell
   exits); `--stop` kills it; pre-flight behavior unchanged.
3. Hammer test completes ≥300 iterations/device with a written verdict.
4. Recording-concurrency test completes with a written verdict and intact evidence.
5. SKILL.md/contract reflect every D3 item, with D4/D5-gated wording matching the
   verdicts verbatim.
6. Six upstream drafts exist, self-contained.
7. Default device set untouched throughout (list-diff check, as cycle 1).

## Out of scope

- Filing anything upstream (user decision of record).
- Screenshot-based verification inside `farm tap`.
- Editing the 08-02/08-03 findings sections (append-only).
- Multi-farm ergonomics (named farms) — separate cycle if wanted.
