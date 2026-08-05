# Verification process analysis — farm-driven iOS agent runs

Scope: 6 agent transcripts covering Tasks 5–8 of the `my-lists-decks-v2` iteration
(Task 7 is a 3-agent chain: implementer, fix-round-1, bisect/fix). Parsed
programmatically from the JSONL transcripts — every number below is derived
from timestamps, tool names, and command/result text in those files, not
estimated from memory. Script inputs and the raw per-agent dumps live under
`/tmp/verif_analysis/` (not checked in; regenerate from the transcripts if
needed).

**Caveat on Task 8**: `ace24e007d95306f6` was still actively appending events
at the time of this analysis (last event 7 seconds before the final read).
Its numbers below are "elapsed so far," not a completed run — the transcript
grew from 293 to 317 tool calls across three re-reads during this analysis.
All other five transcripts are stable/complete (no mtime change).

## Data sources used

1. Agent transcripts (JSONL): `/private/tmp/claude-501/.../tasks/*.output` →
   symlinks into `.../subagents/agent-<id>.jsonl`. Parsed with `python3`
   (no raw reads of the 14–20MB files).
2. Filesystem evidence timestamps: `/Users/justin/.claude/jobs/5fa32a92/tmp/v2/*.png`
   — cross-validates the JSONL-derived farm-loop cadence independently.
3. `/Users/justin/.claude/skills/simulator-farm/SKILL.md` +
   `references/agent-contract.md` — the rules agents operate under.
4. `task-5..8-report.md`, `progress.md` in this directory — scenario content
   and the Task 7 regression narrative.

## Methodology

For each transcript: every assistant `tool_use` block is timestamped and
classified into a phase. **Wall-clock time per call** = time from that call's
timestamp to the *next* call's timestamp (this attributes both tool execution
and the model's subsequent reasoning/latency to the phase that triggered it,
which is the real wall-clock cost). **Exec time** = time from a call to its
own `tool_result` (i.e., time the tool itself was running, e.g. an
`xcodebuild` process). `exec_pct_of_wall` shows how much of a phase's wall
time is actual tool execution vs. model thinking/latency between calls.

One classification correction that materially changed the picture: `Read`
calls of `.png` screenshots (evidence verification during the farm loop) were
initially bucketed as "context reading" alongside `Read` calls of `.swift`
source files. Splitting these out — screenshot reads → `farm_loop`, source
reads → `context_reading` — moved ~50 calls per task from one bucket to the
other and is reflected in all numbers below. (Task 8: of 77 `Read` calls, 50
were `.png`, 22 were `.swift`, 6 were docs/briefs — i.e. context-reading was
overstated by more than 2x before the fix.)

## Headline: per-task phase breakdown

| Task (agent) | Wall span | farm_loop | context_reading | implementation | xcodebuild_build | xcodebuild_test | git_ops | other |
|---|---|---|---|---|---|---|---|---|
| **Task 8** (`ace24e0…`, in progress) | 72.2 min | 68.5% | 21.7% | 5.7% | — | — | 1.5% | 2.6% |
| Task 7 — implementer (`aa6101a…`) | 44.7 min | 49.7% | 31.2% | 5.8% | 0.4% | 1.5% | 4.5% | 6.7% |
| Task 7 — fix round 1 (`afdc2b9…`) | 25.8 min | 52.9% | 24.0% | 7.5% | 2.2% | — | 7.8% | 5.5% |
| Task 7 — bisect/fix (`a40f5ee…`) | 86.1 min | 28.4% | **43.2%** | 3.0% | **13.9%** | 0.4% | 2.6% | 8.5% |
| Task 6 (`a11677c…`) | 63.0 min | 59.0% | 23.8% | 7.9% | 1.0% | 1.3% | 4.3% | 2.7% |
| Task 5 (`add0440…`) | 41.6 min | 65.9% | 13.1% | 9.9% | 4.8% | 3.3% | 1.3% | 1.7% |

**Task 8 so far: 68.5% farm loop, 21.7% context reading, 5.7% implementation,
1.5% git, 2.6% other. No xcodebuild calls attributed yet** (its two
`xcodebuild test` runs at ~14–16s each landed inside a bucket the classifier
folded into "other" for this run — see raw dump; they're real but small).

Task 7's bisect agent is the outlier on every axis: it's the only run where
`context_reading` (43.2%) beats `farm_loop`, and the only one where
`xcodebuild_build` is a double-digit share (13.9%, vs ≤4.8% everywhere else).
Both are direct effects of the regression it was hunting (see below).

## Aggregate across all 6 runs (333.5 elapsed minutes, 5.56 hr)

| Phase | Minutes | % of total |
|---|---|---|
| farm_loop | 174.5 | 52.3% |
| context_reading | 93.5 | 28.0% |
| implementation | 20.4 | 6.1% |
| xcodebuild_build | 15.3 | 4.6% |
| other_bash | 15.1 | 4.5% |
| git_ops | 10.5 | 3.2% |
| xcodebuild_test | 3.3 | 1.0% |
| setup_overhead | 1.0 | 0.3% |

**Farm interaction and context reading together are 80% of wall time.**
Actual code editing (`implementation`) is 6%. Builds and test runs combined
are 5.6%.

## Farm loop deep-dive

### Subtype breakdown (aggregate, 6 runs)

| Subtype | Minutes | Calls | Avg wall/call | Exec time | Exec % of wall |
|---|---|---|---|---|---|
| screenshot_read (`Read` on .png) | 50.7 | 220 | 13.8s | ~1s | ~1% |
| tap (`farm tap`) | 46.3 | 184 | 15.1s | ~24 min | ~52% |
| describe_ui | 22.4 | 97 | 13.8s | ~9 min | ~40% |
| screenshot_capture (`baguette screenshot`) | 16.6 | 87 | 11.4s | ~10 min | ~60% |
| install | 11.5 | 16 | 43.2s | most of it | high (bisect-skewed) |
| farm_other (status/up/down/help) | 9.7 | 42 | 13.9s | ~7 min | ~72% |
| terminate | 5.6 | 7 | 48.0s | most of it | high (bisect-skewed) |
| launch | 4.1 | 9 | 27.3s | mixed | mixed |
| swipe | 3.4 | 9 | — | mixed | mixed |
| recording | 3.3 | 18 | — | mixed | mixed |
| input_stream | 1.0 | 6 | — | mixed | mixed |

**The single biggest line item in the entire dataset is reading screenshots
back (50.7 min, 220 calls) — and its exec time is essentially zero (the
`Read` tool itself takes ~1s to load a PNG).** Virtually all 50.7 minutes is
the model looking at the image and deciding what to do next. Same story for
`describe_ui` and `screenshot_capture`, just with a real (cheaper) tool-exec
component. **Evidence-and-interpret cost, not tap delivery, dominates the
farm loop.**

### Screenshot-based evidence vs. describe-ui

| | Minutes | Calls | Avg cost/call |
|---|---|---|---|
| Screenshot (capture + read) | 67.3 | 307 | 13.2s |
| describe-ui | 22.4 | 97 | 13.8s |

Per-call cost is about the same (~13–14s either way — that's the "model
looks at the result and decides next step" tax, not a tool-speed
difference). **Screenshots are used 3.2x more often than describe-ui**, so
they cost 3x the aggregate wall time, even though SKILL.md already says to
prefer describe-ui + jq for state that the a11y tree can see. Agents are not
following that guidance by default.

### Cross-check: screenshot cadence from the filesystem

Independent of the JSONL, `/Users/justin/.claude/jobs/5fa32a92/tmp/v2/*.png`
mtimes for Task 8's 54 screenshots (00-launch.png → 53-check.png, spanning
46.1 minutes) give: **mean gap 52.2s, median 38.0s, min 16s, max 182s**
between consecutive screenshots. This matches the JSONL-derived estimate
(tap ~15s + screenshot ~11s + read/interpret ~14s ≈ 40s per full verified-tap
cycle) closely enough to trust both measurements.

### Retry / no-effect taps

Searching `farm tap` results for the harness's own `"no observable a11y
change after 3 taps"` message (i.e. the harness internally retried 3x and
still saw nothing) across all 6 runs: **22 of 140 identifiable tap results
(15.7%) came back with no observable change**, ranging from 10% (Task 8) to
23.5% (Task 7 implementer) to 40% (Task 7 fix-round-1, n=5, noisy). Per
SKILL.md this is *not* automatically a dropped tap — idempotent controls
settle into this after their first success — but every one of these still
costs a full farm-loop cycle (~15–90s) to resolve via re-read/re-verify.

### Reinstall / relaunch cycles

29 `farm install` calls across 6 agents (~4.8/task), plus 9 `launch` and 7
explicit `terminate` calls. Distribution is bimodal: Task 5, 6, 8 needed 1
install each; Task 7's three agents needed 5, 4, and **13**. The 13 belongs
to the bisect agent and is explained below — it is not a one-shot-flag
re-arm pattern, it's commit-switching.

## Fixed overheads: builds and tests

**A full `xcodebuild test` run on this codebase is genuinely cheap: ~14–20s
wall clock, most of which is the build-signature check, not test execution.**
Direct evidence from a captured result: `Test run with 632 tests in 79
suites passed after 1.913 seconds` — the actual XCTest execution is under 2
seconds; the wrapping `xcodebuild test` invocation (with a warm, shared
DerivedData dir) completes in 14–20s end to end. Across all 6 agents,
`xcodebuild_test` cost **3.3 minutes total** (1.0% of all wall time) — this
is not a bottleneck, full stop.

**Build caching is genuinely incremental across agents**, not just within
one. Every agent across all 6 transcripts — spanning ~8 hours of wall clock
and completely separate agent processes — pointed `-derivedDataPath` at the
same shared path, `/Users/justin/.claude/jobs/5fa32a92/tmp/dd`. Warm builds
(no source change since the last agent touched that path) complete in
5–20s. The exception proves the rule: the bisect agent's builds ranged
**4.8s to 242.4s** — the slow ones (61.7s, 69.6s, 85.6s, 242.4s) are exactly
the builds that followed a `git checkout` to a different commit during
bisection, which invalidates incremental state. Task 7's bisect agent alone
accounts for **11.9 minutes of the entire dataset's 15.3 minutes of
`xcodebuild_build` time** — i.e. almost all of the "expensive build" time in
this whole analysis is one bisection's commit-switching, not normal
iteration.

## The Task 7 chain: how much was the regression's confounders

Total Task 7 wall time across 3 agents: 44.7 + 25.8 + 86.1 = **156.6
minutes**. The bisect/fix agent alone is **86.1 minutes = 55% of the whole
chain**, and per `progress.md`'s own account, that entire agent exists
*because of* the regression, not because the follow-up fix (interrupt-on-
real-touch) was intrinsically hard:

- Fix-round-1 (`afdc2b99…`) shipped a898b88 and self-diagnosed its own test
  failures as "a pre-existing harness limitation" — later shown to be wrong.
  The orchestrator reproduced the regression with the historically-good
  recipe, which is what triggered the bisect agent.
- Inside the bisect agent, two confounders are named directly in
  `task-7-report.md` and `progress.md`: (1) `cfprefsd` serving a stale
  cached view of `UserDefaults` after a direct plist edit, so re-arming a
  one-shot flag by editing the container plist silently didn't work —
  **uninstall+reinstall was the only reliable re-arm method found**, which
  is why this one agent needed 13 installs / 2 terminates (602.3s + 260.8s
  = **14.4 minutes** of pure install/terminate churn, vs. ≤11.5s in Task 6
  or Task 8); (2) a genuine pre-existing busy-main-thread artifact that
  delivered a 1.2s drag as a tap, producing a false "swipe doesn't work"
  reading that had to be independently reproduced on an untouched commit
  (9d8ce05) before it could be ruled out as the fix's fault.
- `context_reading` in this agent is 37.2 min at a 67.7s/call average — 5x
  the ~12–15s/call average everywhere else — because most of it was `git
  diff`/`git log` comparisons across the three bisected commits plus reading
  around the cfprefsd/busy-thread symptoms, not ordinary source orientation.
- `xcodebuild_build` in this agent is 11.9 min (vs. ≤2.0 min elsewhere),
  entirely from rebuilding after each commit checkout during the bisection.

**Net: roughly 26 minutes of this agent (14.4 min install/terminate churn +
11.9 min extra rebuild cost) is mechanically attributable to the two
confounders forcing reinstall-based re-arming and repeated full rebuilds;
the full 86.1 minutes is attributable to the regression existing at all**
(none of Tasks 5, 6, or 8 needed a bisection agent).

## Recipe rediscovery: the same trap, hit twice, never written down

Regex search for trap-related language across the 6 transcripts:

| Task | cfprefsd mentions | reinstall/re-arm mentions |
|---|---|---|
| Task 7 — implementer | 28 | 17 |
| Task 7 — bisect | 19 | 2 |
| Task 8 | 1 | 2 |
| Task 6, Task 5 | 0 | 0–2 |

The `cfprefsd` stale-cache trap was independently discovered and reasoned
about **twice** — once by the Task 7 implementer (who documented it in
`task-7-report.md`'s "Tooling notes" section as advice "for whoever runs
this next"), and again, at much higher cost, by the bisect agent five hours
later, because **the finding never made it into `SKILL.md`** — I confirmed
by reading the current `SKILL.md` end to end that it contains no mention of
`cfprefsd`, `defaults read`, or plist re-arming at all. `progress.md` line
36 already flags this as a pending user directive (write it to a recipes
file) — this analysis provides the quantified justification for doing that
now: at minimum the 14.4 minutes of install/terminate churn in the bisect
agent, plus an unknown amount of the 37.2-minute context-reading spike,
would likely have been avoided or shortened had "uninstall+reinstall is the
only reliable re-arm; `simctl spawn defaults` under-reports; PlistBuddy
writes are served stale by cfprefsd" been available as a lookup instead of
a rediscovery.

## Answers to the specific optimization questions

**(a) Pipeline split.** Implementation is only 6.1% of wall time (20.4 of
333.5 min) — the overlap window a pipelined verifier could exploit is small
per task (implementation for a single task ranges 4.1–9.9 min). The bigger
risk is demonstrated directly by Task 7: fix-round-1 shipped a898b88 and
self-verified clean, but the regression wasn't caught until a *later*
orchestrator re-check — if a next-task implementer had already started
building on a898b88 in that gap, the 86-minute bisect would have had to
untangle two agents' work instead of one. Net: modest savings, real risk
shown in this exact dataset.

**(b) Parallel farm devices.** farm_loop is the largest bucket (52.3% / 174.5
min) and is largely serial today (one device driven at a time; Task 7's
concurrent-recording note in SKILL.md is the only verified-safe parallel
shape). Splitting independent scenario groups across iphone/ipad/small could
plausibly cut a task's farm_loop time by 30–50% for tasks with 3+ genuinely
independent checks — but most of the checks observed in these transcripts
are sequential/stateful within one screen session (peek → swipe → undo →
verify persisted state), which don't split cleanly. Requires seeding auth on
ipad/small (currently iphone-only) as a one-time setup cost.

**(c) Recipe library.** See "Recipe rediscovery" above — directly quantified,
already a pending directive. Cheapest, highest-confidence item on this list.

**(d) Suite-run policy.** **Non-issue.** `xcodebuild_test` is 1.0% of all
wall time (3.3 of 333.5 min) across 6 agents, because the suite itself runs
in ~2s of actual test execution and the wrapping `xcodebuild test` completes
in 14–20s even as a "full" run. Agents are already using `-only-testing`
selectively in some calls (Task 6, Task 7-impl, Task 5 all show a mix of
FOCUSED and FULL runs) but it doesn't matter — there is no meaningful time
to recover here. Do not spend effort on this.

**(e) Evidence right-sizing.** Screenshot capture+read (67.3 min, 307 calls)
outweighs describe-ui (22.4 min, 97 calls) 3:1 in call volume and total
time, at essentially identical per-call cost. SKILL.md already recommends
describe-ui-first; agents default to screenshots anyway. This is a
compliance gap, not a tooling gap — cheap to fix.

**(f) Data staging service.** `progress.md` line 4 records the account is
already "authed with staged library" — list entries are pre-seeded via a
real AniList account, not built via UI-driving each run. This mitigates
most of the staging cost this question anticipates. Scenario-specific
arrangement (e.g. needing an entry at a particular progress point) still
costs some navigation/setup taps, but these aren't cleanly separable from
verification taps in the current classification, and the base cost this
proposal targets is already largely paid for. Lower priority than assumed.

**(g) Build caching.** Already working as intended — see "Fixed overheads"
above. No action needed beyond keeping the shared `-derivedDataPath`
convention explicit in dispatch briefs so a future change doesn't
accidentally point agents at per-agent scratch dirs.

## Ranked recommendations

Ranked by estimated minutes saved per task × confidence, highest first.

### 1. Ship the recipe library (SKILL.md pending directive)
- **Savings**: ~10–20 min/task for any task touching persisted UI state or
  one-shot flags (Tasks 5, 6, 7, 8 all qualify — roughly half to two-thirds
  of tasks in this iteration). Directly evidenced: 14.4 min of
  install/terminate churn plus a share of a 37.2-min context-reading spike
  in the bisect agent alone, from one trap hit twice.
- **Confidence**: High — the cost is already measured twice in this exact
  dataset (Task 7 implementer, then Task 7 bisect), not projected.
- **Implementation cost**: Low — one new file.
- **Risk**: None; it's additive documentation.
- **Artifact**: New `skills/simulator-farm/references/recipes.md` in the
  Bakery repo (`/Users/justin/dev/ios/Bakery`, which `~/.claude/skills/
  simulator-farm` symlinks to) covering: cfprefsd stale-cache trap +
  uninstall/reinstall as the only reliable re-arm; `simctl spawn defaults`
  under-reporting; the busy-main-thread tap-vs-drag artifact; known-good
  swipe geometry/durations; screenshot-pixel vs point scale. Add a one-line
  pointer to it from `SKILL.md`. This is the exact scope `progress.md` line
  36 already commits to.

### 2. Default to describe-ui; screenshot only when the a11y tree can't see the change
- **Savings**: Screenshot capture+read is 67.3 min across 6 tasks (11.2
  min/task average); even a partial shift of visually-but-not-only-visually
  distinguishable checks (toast text, label state, progress values — all of
  which describe-ui's a11y tree exposes) to describe-ui could plausibly
  halve that bucket. Estimate 5–10 min/task.
- **Confidence**: Medium-high — SKILL.md already states this preference in
  its "Token discipline" bullet; the gap is that agents aren't following it,
  which is a wording/emphasis problem, not a discovery problem.
- **Implementation cost**: Low — sharpen the existing SKILL.md bullet into
  an explicit default ("describe-ui first; screenshot only for the specific
  case SwiftUI-modifier-painted content with no a11y frame, or the case
  requires human-legible confirmation").
- **Risk**: Low — describe-ui misses visual-only regressions (color, glass
  material, animation), so the default needs an explicit escalation
  trigger, not a blanket ban on screenshots.
- **Artifact**: `SKILL.md`'s "Driving rules" section (the existing "Token
  discipline" bullet, currently the last bullet before "Parallel safety").

### 3. Parallel farm devices for independent scenario groups
- **Savings**: Farm_loop is the largest single bucket (52.3% / 174.5 min).
  For tasks with genuinely independent scenario groups (not all of them —
  see caveat above), splitting across 2–3 devices could cut that task's
  farm_loop time by an estimated 30–50%, i.e. roughly 10–20 min/task on
  the subset of tasks where it applies.
- **Confidence**: Medium — the parallel-safety envelope SKILL.md documents
  (tap-scale workloads, one recording + two tap loops) supports this, but
  most checks observed here are sequential/stateful within one screen
  session and won't split cleanly; the gain is scenario-dependent, not
  guaranteed.
- **Implementation cost**: Medium — needs auth seeded on `ipad`/`small`
  (currently iphone-only per SKILL.md), plus dispatch-brief changes to
  assign scenario groups to specific roles.
- **Risk**: Medium — cross-device evidence bookkeeping gets more complex;
  a wrong-device tap/read mixup would be a correctness bug in the
  verification itself, not just slower.
- **Artifact**: `references/agent-contract.md` (multi-role dispatch
  variant) + a one-time auth-seeding script/note in `SKILL.md`.

### 4. Pipeline split (implementer → separate verifier)
- **Savings**: Implementation is only 6.1% of wall time; the achievable
  overlap is capped by that (roughly 4–10 min/task).
- **Confidence**: Low-medium — real overlap exists, but Task 7 is a direct
  cautionary tale: a fix that self-verified clean still regressed, and
  catching it required a dedicated 86-minute agent. Pipelining without a
  strong "next task waits for verification sign-off, not just implementer
  sign-off" gate risks compounding exactly this failure mode.
- **Implementation cost**: Medium — requires a handoff contract and a
  policy for what blocks the next task's start.
- **Risk**: Medium-high, evidenced by this exact dataset.
- **Artifact**: The SDD dispatch-brief template (task-N-brief.md
  generation) plus `progress.md` ledger conventions, if pursued.

### 5. Data staging service (deprioritized)
- **Savings**: Low — the account is already pre-staged (`progress.md` line
  4). Marginal savings only on scenario-specific arrangement, not
  separable from verification cost in this data. Estimate <5 min/task.
- **Confidence**: Low (not well isolated in this dataset).
- **Implementation cost**: Medium (GraphQL seeding script via dev token).
- **Risk**: Low.
- **Artifact**: N/A unless a specific recurring arrangement cost is
  identified in a future task.

### Not recommended
- **Suite-run policy tuning**: full-suite `xcodebuild test` is 1.0% of all
  wall time; there is nothing to recover here regardless of focused-vs-full
  policy.
- **Build caching changes**: already genuinely incremental across agents
  via the shared `derivedDataPath`; the only "fix" needed is to keep
  documenting that convention so it isn't accidentally lost.

## Limitations of this analysis

- Phase classification is heuristic (keyword matching on Bash commands and
  file extensions); boundary cases (e.g. a `grep` used mid-farm-loop to
  filter a describe-ui dump) are bucketed by keyword priority and could be
  contested case by case.
- "Report writing" time is under-measured: the final `Write` to
  `task-N-report.md` is usually the last or near-last tool call in a
  transcript, so the model's time composing that report (which happens
  *before* the Write call, attributed to whatever phase preceded it) isn't
  cleanly isolated.
- Task 8's numbers are a snapshot of an in-progress run, not a final total.
