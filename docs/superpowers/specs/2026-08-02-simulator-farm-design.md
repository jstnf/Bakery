# Simulator Farm — Design

**Date:** 2026-08-02
**Status:** Approved
**Grounding:** `~/dev/ios/NotiWindow/DEVICE_TESTING.md` (working notes from a real
multi-agent verification session), baguette 0.1.85, Xcode 26.5 / iOS 26.5 runtime.

## Problem

Agent-driven iOS/iPadOS validation (feature checks, regression flows, animation
inspection) currently spins up ad-hoc Simulator windows. This has three costs:

1. **Shared-window hazards.** `Simulator.app` hosts every booted device in one
   application; `Device`-menu commands (rotation, erase) land on whichever window has
   focus. Two agents driving two devices corrupted each other's rotation checks this way
   — neither could detect it. This forced a "serialize anything menu-driven" rule and
   produced COULD-NOT-TEST on the most important checks.
2. **Per-session overhead.** Every session re-creates, boots, installs, and tears down
   devices, with fragile name-pattern cleanup guards (`claude-anim-$$`) to avoid deleting
   someone else's simulator.
3. **Token waste.** Agents re-derive admin procedure (device types, runtimes, guards)
   instead of spending tokens on driving and reading screens.

## Decision summary

A **standing device farm** in a **dedicated CoreSimulator device set**, managed by a small
**`farm` shell CLI** (one Bash call per admin task), with a **`simulator-farm` skill**
carrying the driving/validation knowledge, and **`baguette serve`** providing the
single-window human view. No MCP server — baguette's CLI is already agent-shaped (explicit
UDIDs, JSON output); an MCP server would add build/maintenance cost and per-session
context cost without saving tokens over one Bash call. Revisit only if the scripts prove
awkward in practice.

Two properties of baguette make the design work:

- **`baguette boot` is headless.** No Simulator.app window exists, so the focus-stealing
  hazard is eliminated *by construction*, not mitigated.
- **`baguette orientation --udid <U> <portrait|landscape-left|landscape-right|portrait-upside-down>`**
  rotates a specific device via GSEvent, with no Device menu and no window. Rotation
  becomes per-device and parallel-safe — superseding the doc's serialize rule (pending the
  smoke test in §Risks).

## Repository layout

```
Bakery/
  bin/farm                         # admin CLI (shell script)
  skills/simulator-farm/
    SKILL.md                       # the skill
    references/                    # prompt contract template, deep guidance
  docs/superpowers/specs/          # design docs (this file)
```

`skills/simulator-farm` is symlinked into `~/.claude/skills/` so every project's sessions
can invoke it; the content is versioned here.

## The device set (the load-bearing safety boundary)

All farm devices live in `~/Library/Developer/BaguetteFarm`, passed as
`--device-set` (baguette) / `--set` (simctl) on **every** call.

- `farm reset` physically cannot touch personal Xcode simulators — no name-pattern
  guards needed; the set boundary is the guard.
- The user's own booted devices in the default set are never targeted.
- Nothing in the farm ever targets `booted` — roles resolve to explicit UDIDs.

## Device matrix

Declared declaratively at the top of `bin/farm`:

| Role | Device type | Runtime |
|---|---|---|
| `iphone` | iPhone 17 Pro | iOS 26.5 |
| `ipad` | iPad Pro 13-inch (M5) | iOS 26.5 |
| `small` | iPhone 16e | iOS 26.5 |

Roles are the stable names agents and prompts use; UDIDs are resolved fresh per session
via `farm udid <role>` or `farm status --json`. iPhone SE (3rd generation) is a possible
`small` swap for home-button-era layout stress **if** it pairs with the iOS 26.5 runtime
(check at implementation time with a trial `simctl create`); otherwise 16e stands.

## The `farm` CLI

One script, `bin/farm`, subcommand per admin task:

| Command | Behavior |
|---|---|
| `farm up` | Create missing matrix devices, boot all headlessly (`baguette boot`). Idempotent — safe to run at any time. |
| `farm status [--json]` | Per device: role, name, UDID, state, plus baguette version and device-set path. `--json` is the agent interface; compact. |
| `farm udid <role>` | Print exactly one UDID. The token-cheapest primitive. |
| `farm install <path/to/.app> [role…]` | `simctl --set … install` to all devices (default) or named roles. |
| `farm launch <bundle-id> [role…]` | `simctl --set … launch` wrapper. |
| `farm terminate <bundle-id> [role…]` | `simctl --set … terminate` wrapper. |
| `farm serve` | `baguette serve --device-set …`; prints the `/farm` URL (single-window multi-device view for the human). |
| `farm down` | Shut down all farm devices. Devices and disk persist. |
| `farm reset` | Delete every device in the farm set, recreate from the matrix (not booted — run `farm up`). |

Conventions: exit non-zero with a one-line error on failure; no output pollution
(status/errors to stderr, data to stdout); every underlying call carries the device set;
unknown roles are an error, never a fallback to "all".

`farm status` deliberately reports **no point-size and no orientation**. Baguette has no
orientation getter, and `baguette chrome layout`'s static screen data (iPhone 17 Pro
`400×872`) does not match the calibrated gesture coordinate space (`402×874` from
`describe-ui`'s root frame — tap-verified 1:1 in the grounding session). Publishing
near-miss numbers would be a trap. The coordinate space is always read at runtime from
the agent's own `describe-ui` root frame, per the contract; orientation is inferred from
that same frame.

## The `simulator-farm` skill

Purpose: agents spend tokens driving and reading, not rediscovering pitfalls. Contents,
distilled from DEVICE_TESTING.md:

1. **Session flow.** `farm up` → build once (`xcodebuild` with a simulator destination;
   one simulator build serves all idioms when the target supports both device families;
   filter build output) → `farm install` → dispatch one agent per role → review evidence.
2. **The agent prompt contract** (fill-in template in `references/`): the agent's UDID and
   a prohibition on touching any other device; its coordinate space plus the instruction
   to confirm rather than assume; hard constraints (no source edits, no xcodebuild, no
   git, no delete/erase/shutdown); the known traps; what counts as evidence; explicit
   permission to report COULD-NOT-TEST.
3. **Driving rules.** Launch before `describe-ui`; `2>/dev/null` on describe-ui (stderr
   corrupts JSON); coordinates in points from the root frame; verify **every** tap with a
   screenshot before continuing (a correct transform does not guarantee a correct
   landing); evidence must be an unambiguous state change, not "looks right".
4. **Rotation.** `baguette orientation --udid` — per-device, no window, parallel-safe.
   After rotating: confirm screenshot dimensions swapped and `describe-ui` root frame
   swapped before deriving any coordinate. If observation is inconsistent, report
   COULD-NOT-TEST rather than tapping blind.
5. **Animation validation.** Record with `simctl io --set … recordVideo`, finalize with
   `SIGINT`; delegate frame extraction and reading to the existing
   `inspecting-ios-simulator-animations` skill (kept as-is, referenced not absorbed).
6. **Parallelization table.** Touch gestures, orientation, screenshots, describe-ui,
   per-device settings: parallel-safe across distinct UDIDs. `baguette lifetime`:
   machine-wide — read before changing, restore after. Nothing uses the Device menu.
7. **Review discipline.** On agent return: check preconditions, cross-check
   contradictions against source code (cheaper than another run, and definitive);
   confidence and detail are not accuracy; an agent that always returns PASS is
   worthless.

## Typical session (data flow)

```
orchestrator                          agents (one per role)
────────────                          ─────────────────────
farm up
farm status --json ─┐
xcodebuild (once)   │ UDIDs, sizes
farm install App.app│
dispatch ───────────┴─ contract + UDID ──▶  launch → describe-ui → drive
                                            screenshot-verify every tap
farm serve (human watches /farm)            report PASS/FAIL/COULD-NOT-TEST + evidence
review evidence, read source on conflict ◀──┘
farm down (optional; farm can stay up)
```

## Error handling

- `farm` subcommands fail loudly and atomically per device; partial `up` is recoverable
  by re-running `up` (idempotent).
- A blank/black first screenshot is a failed launch; agents must Read the first
  screenshot before deriving any coordinate.
- Machine-wide state (`baguette lifetime`) is read before changing and restored after.
- Disk: three standing devices ≈ 1.2 GB. `farm reset` reclaims; acceptable cost.

## Risks / must-verify during implementation

1. **Rotation observability, headless.** The grounding session saw broken post-rotation
   observation (portrait-dimensioned screenshots with rotated content inside; degenerate
   describe-ui root frames) — with Simulator.app involved. Headless + `baguette
   orientation` is unproven. The implementation plan includes a rotation smoke test:
   rotate → screenshot dimensions swap → describe-ui root frame swaps → tap a known
   target → verify state change. If it fails headless too, the skill documents rotation
   honestly as unreliable-for-observation and keeps the COULD-NOT-TEST discipline.
2. **Headless recording.** `simctl io recordVideo` against a headless-booted device in a
   custom set is assumed to work (framebuffer-level); verify in the smoke sequence.
3. **SE-3 runtime pairing** (only if swapping `small`).
4. **baguette upgrades.** Homebrew updates may change flags/behavior; `farm` should print
   the baguette version in `status` so drift is visible.

## Acceptance (farm smoke sequence)

1. `farm up` from nothing → three booted headless devices; `farm status` sane.
2. Default device set untouched: `simctl list` diff before/after is empty.
3. Install the NotiWindow example app on all three; launch; first-screenshot check.
4. One tap-verify per device, all three in parallel.
5. Rotation smoke test (§Risks 1) on `iphone` and `ipad`.
6. `farm serve` renders all three tiles at the `/farm` URL.
7. `farm reset` → devices gone from farm set only; `farm up` restores.

## Out of scope

- MCP server (revisit only on evidence the CLI is awkward).
- Physical devices, multiple OS-version columns (add a matrix row later if needed).
- Replacing `inspecting-ios-simulator-animations` (referenced, not absorbed).
- Per-project build logic beyond "one simulator build, `farm install` it".
