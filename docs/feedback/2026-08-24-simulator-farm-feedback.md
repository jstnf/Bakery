# Simulator-farm / Bakery feedback — glass-islands session (2026-08-21 → 08-24)

Handoff from the iAniList "Glass Islands" header session (Claude Code session
`014YxEWAKs7NW6Y8jGMXQ2Dh`). The session drove the farm through ~15 subagents
across two farm generations: the legacy `BaguetteFarm` device set (first half)
and a dedicated named farm `glass` created mid-session when the skill was
rewritten. Every item below comes from something an agent actually hit;
evidence lives in the session's SDD reports under the worktree's
`.superpowers/sdd/2026-08-21-my-lists-glass-islands-header/`.

## What worked well (keep these)

- **Named farms fixed the collision problem outright.** The session was paused
  once because another session was using the shared farm; after the rewrite,
  `FARM=glass farm up` gave an isolated trio in one command and the two
  sessions never touched again. The farm-prefixed device names + explicit
  device set made the memory-vs-reality confusion (stale `BaguetteFarm`
  UDIDs in project memory) easy to detect.
- **One generic build → `farm install` on all devices** is a real
  wall-clock win over per-destination builds.
- **`farm tap`'s snapshot/verify/retry loop** was trusted by every agent and
  produced zero silent-drop mysteries this session. The role-based geometry
  gate never fired falsely.
- **`farm status --json`** as the single source for UDIDs/deviceSet kept
  dispatch prompts mechanical.
- **`farm serve` for human-in-the-loop auth** worked exactly as designed:
  the human signed two devices in through the web view in minutes, no agent
  involvement.

## Friction, ordered by cost incurred

### 1. Destroying login state on a standing device is unrecoverable by agents
The single most expensive incident: a sign-out regression test (Task 9)
necessarily signed the standing `glass-iphone` out of AniList. Re-auth is a
Cloudflare-gated email/password web form, so no agent can restore it —
the device stayed auth-dead for the rest of the session and every later
signed-in check had to reroute to `glass-small` (which happened to still be
authed). The skill/CLI should make this a first-class pattern:
- **Recommendation (cheap):** add a driving rule + recipe: *"Any check that
  destroys app auth/state runs on an ephemeral burst device (`farm add`),
  never on a standing role."* The burst mechanism already exists; nothing in
  the skill steers destructive tests toward it.
- **Recommendation (better):** a `farm clone <role> [--as <instance>]`
  (wrapping `simctl clone`, shutdown-aware) so an authed device can be
  duplicated before a destructive pass, or a documented recipe for
  transplanting an app's data container/keychain between devices in the same
  runtime. Fresh farms also pay a full onboarding+login per device; cloning
  from an authed template would eliminate that too.

### 2. Fresh farms boot into first-run app state with no seeding story
`FARM=glass farm up` produced three pristine devices: the app showed
onboarding and no session on all of them. The human had to complete
onboarding + login on two devices by hand. The cfprefsd recipe (terminate →
`defaults write` → relaunch) covered *preference* seeding well (used
successfully for `experiments.statusDock`), but there is no equivalent for
auth/keychain. Same fix-shape as item 1: clone-from-template, or a
`farm seed <role> --from-container <path>` primitive.

### 3. Timed/mid-transition capture has no primitive
The popover-morph gate needed evidence of a ~300 ms transition ("does the
capsule flow into the popover?"). Separate CLI calls (tap, then screenshot)
carry enough startup latency that a deliberate mid-transition frame is
luck. `recordVideo` + frame extraction works but is heavyweight for a
one-frame question, and one agent burned a pass producing "inconclusive"
screenshots before the gate was settled from the open state instead.
- **Recommendation:** a combined `farm tap <role> <x> <y> --shoot-after
  <ms>[,<ms>…]` that taps and captures N timed frames in-process, or a
  `baguette input` action kind for screenshots so timed gesture+capture
  scripts stay in one process. Either would have answered the morph gate in
  one call.

### 4. `baguette install`/`launch` failed under the harness sandbox (exit 148)
One implementer hit exit 148 from baguette's install/launch path and worked
around it with raw `xcrun simctl --set … install/launch` (which the contract
otherwise discourages). `farm install`/`farm launch` themselves were fine
elsewhere, so this looks like a baguette-vs-sandbox interaction rather than
CoreSimulator. Worth reproducing; if it's environmental, the skill should
name the failure signature and bless the simctl fallback for install/launch
specifically (it is lifecycle-adjacent, and the current hard rule "no raw
simctl" made the agent hesitate).

### 5. The `baguette lifetime` warning fires on every `farm up` with no guidance
Cold `farm up` prints "Booted devices will be shut down when their window is
closed or Simulator.app quits — run `baguette lifetime --detach`" three
times (once per device). The skill says lifetime is machine-wide
(read/restore), so agents correctly won't touch it — but that leaves a
standing hazard: if the human quits Simulator.app, the farm dies under a
running pass. Either `farm up` should say what the *orchestrator* is
expected to do (accept the risk? ask the human once?), or farms should boot
in a mode that isn't tied to Simulator.app's lifetime by default.

### 6. Long-running farm/xcodebuild calls vs. agent watchdogs
One implementer stalled for 600 s and was killed by the harness watchdog with
zero output — almost certainly a hung build/launch it had no timeout on.
macOS has no `timeout(1)` binary, so prompt-level `timeout 540 …` advice
fails (an agent discovered this the hard way). The mitigation that worked:
per-call tool timeouts + progressive report files so a stall leaves
evidence. The skill's driving rules could add one line: *"There is no
`timeout` binary on macOS; bound every farm/xcodebuild call with your
harness's own tool timeout, and write your report progressively so a stall
is diagnosable."*

### 7. `FARM=` is easy to drop
Every command needs `FARM=<name>` or it silently targets `bakery`. Nothing
went wrong this session (prompts hammered it), but it is a silent-wrong-farm
footgun by design. A sticky per-shell `farm use <name>` (or `farm` reading a
`.farmrc`/env file the orchestrator writes once) would remove ~30 repetitions
of the env prefix per session and the associated risk.

### 8. Typing into system search fields deserves a recipe
Driving text into a SwiftUI `.searchable` field (system-owned search bar)
worked but took an agent several attempts: tap the collapsed field, wait for
keyboard, then `baguette input` per-character; a naive single call typed
nothing. `references/recipes.md` covers taps/drags/prefs; a short
"type into a searchable bar" recipe would save the rediscovery.

## Smaller notes

- `farm up`'s created-device output interleaves baguette warnings with the
  status table; a `--quiet` or post-up `status` echo would make it cleanly
  parseable without a second call.
- The agent-contract's expected root frames (`small` 390x844) matched
  observations exactly — that table earned its keep; keep it current as
  runtimes bump.
- Post-`farm install` the app auto-relaunches on some devices and not
  others (agents re-launched defensively every time). If `farm install`
  guaranteed terminated-after-install semantics, "install then launch" would
  be deterministic and one line of every prompt could go away.
- Positive: the "prove the coordinates live first before a no-op check" rule
  prevented at least one false PASS this session (dock-hidden-on-Discover
  check was preceded by a proven tap on the same coordinates).

## Suggested priority

1. Burst-device rule + clone/seed primitive for auth-destructive testing (items 1–2)
2. Timed capture primitive (item 3)
3. exit-148 reproduction + sanctioned fallback wording (item 4)
4. Lifetime guidance on `farm up` (item 5)
5. Watchdog/timeout line in driving rules + `farm use` stickiness (items 6–7)
