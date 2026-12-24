---
name: simulator-farm
description: Use when validating iOS/iPadOS features, regression flows, or animations on simulators — drives named simulator farms (standing iPhone/iPad/small-phone trio plus ephemeral burst devices for parallel passes) headlessly via baguette, without Simulator.app windows or focus hazards
---

# Simulator Farm

Named farms of headless simulators, each in a dedicated CoreSimulator device
set at `~/Library/Developer/Farms/<name>`. `FARM=<name>` selects the farm
(default `bakery`); device names carry the farm prefix (`bakery-iphone`).
Every farm has a standing trio — `iphone` (iPhone 17 Pro), `ipad` (iPad Pro
13" M5), `small` (iPhone 16e), all iOS 26.5 — plus optional ephemeral burst
devices (`bakery-iphone-2`, …) created with `farm add` for parallel passes
and deleted afterward. An opt-in standing `duo` (iPhone Duo foldable, iOS
27.2) exists only where someone ran `farm up duo` — see `## iPhone Duo`. Admin is one Bash call via
`/Users/justin/dev/ios/Bakery/bin/farm`; agents spend tokens driving and
reading screens, not on device management.

## Hard rules — read these before planning anything

- **Boots are the Mac's scarce thing, and they are shared.** A stock boot uses
  4 to 12 cores for a minute, and four sessions each booting one device at a
  time in farms of their own once took the load average to 996. So `farm`
  boots, shuts down, creates and clones one device at a time on the whole Mac,
  whichever farm asks, and the next one waits until 30 s after a slim boot
  began (60 s after a stock one; 5 s and 20 s after a shutdown). A command that
  waits says who has the turn. Boot through `farm` only: a plain `simctl boot`
  or `baguette boot` goes around the queue; for a simulator outside a farm use
  `farm locked boot -- baguette boot --udid <udid>`. Waiting for a low load average by yourself
  does not replace it: three sessions that each did so booted within seconds of
  one another when it dropped. Keep at most two stock simulators booted per
  session, and shut down what a check no longer needs.
- **iAniList's `tools/snap` may boot for you.** Where it still calls `farm up`
  (given a role, and at the start of every `pass`), it creates and boots the
  farm's whole standing set. Boot the devices you want yourself, then give it
  `SNAP_UDID` with `SNAP_LABEL`; for a `pass`, have every device booted first.
- **Boot what the check needs, not the whole farm.** `farm boot iphone` creates
  the device if it is missing and boots only that one; `farm up` boots the
  trio, which takes over a minute under the queue. If your tool call times out
  on the way, run the same command again: it goes on from what is booted.
- **Devices are slim unless you ask for stock.** Every device `farm` creates or
  clones starts without 173 background services: a third of the processes and
  memory, and the same results in every use measured. Put `FARM_STOCK=1` on
  the `up`, `boot`, `add` or `clone` that makes a device to get a stock one.
  See `## Slim devices`.
- **Do not rotate.** Post-rotation observation is untrustworthy on this build;
  a rotation-dependent check can only be COULD-NOT-TEST. Full signature in
  `## Rotation` below. Design the check around rotation from the start. (The
  one exception: `farm fold duo tall`, which is verified — see `## iPhone Duo`.)
- **iOS 27 behaviour needs a 27.x device.** The trio is iOS 26.5; the only
  27.x device the farm makes is `duo`. A check about iOS 27 interaction
  behaviour that ran on the trio did not test iOS 27.
- **`xcodebuild` cannot target farm-set devices.** They never appear in
  `-showdestinations`. Unit tests run on a DEFAULT-set simulator; farm devices
  install and launch prebuilt products only. Agents keep trying this.
- **Any check that destroys app auth or state runs on a clone or an ephemeral,
  never on a standing role.** `farm clone <role>` copies a device with its
  keychain in ~3s; `farm add <role>` makes a pristine one. A sign-out test on a
  standing device cost one session every signed-in check it had left, because
  re-auth was a human-only web form.
- **`farm install` and `farm launch` ARE sanctioned `simctl` wrappers.** The
  "no raw simctl" rule is about device LIFECYCLE — `create`, `delete`, `erase`,
  `shutdown`. Installing and launching apps through `farm` is the intended path.
- **A plain `farm launch` against a running app does not restart it.** It is a
  no-op that leaves the previous screen up, so a setting you just changed can
  look like it never applied. Use `farm launch --fresh <bundle-id>` when you
  need a clean process — it terminates first, then launches. (`farm install`
  already terminates the app after installing, so an install-then-launch pair
  is deterministic without `--fresh`; `--fresh` is for relaunching without a
  fresh install.)
- **`farm launch --console <bundle-id> <role>`** streams the app's own stdout
  to `farm`'s stdout while it runs, with pty artifacts already handled for
  you: trailing CRs are stripped, blank lines are dropped, and so is the
  `<bundle-id>: <pid>` line simctl itself prints to confirm the launch —
  diagnostics (that confirmation line's absence, launch errors) go to stderr
  instead, so app output and tool chatter never mix on one stream. It
  requires exactly one resolved target device and refuses otherwise (it
  can't multiplex one console across several devices).
- **`farm launch <bundle-id> [tgt…] -- <argv…>`** forwards everything after
  `--` to the app as its own launch arguments (`ProcessInfo.arguments`), not
  to `farm` itself — use it for apps that branch on a launch flag (e.g. a
  debug snapshot/reset argument) instead of a UI toggle.

## Session flow

1. `farm boot <role…>` for the devices the pass needs, or `farm up` for the
   whole trio — both idempotent; they create and boot whatever is missing.
   `farm status --json` for UDIDs.
2. Build ONCE with an absolute `cd` (one simulator build serves all idioms):
   `cd <project> && xcodebuild build -scheme <S> -destination 'generic/platform=iOS Simulator' -derivedDataPath <scratch>/dd 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"`
3. `farm install <path/to/.app>` then `farm launch <bundle-id>`.
4. Need more parallel devices? `farm add <role> [N] --json` boots ephemerals
   (`iphone-2`, `iphone-3`, …) that work with every farm command including the
   `farm tap` geometry gate. CLEANUP CONTRACT: whoever runs `add` must `farm
   rm` exactly those instances at pass end — success or failure. Agents use
   targeted `rm`, never `farm clean` (another agent may be bursting in the
   same farm); `farm clean` / `farm down --clean` is the orchestrator's
   session-end sweep for leaked ephemerals.
5. Dispatch ONE agent per role. Each prompt is built from
   `references/agent-contract.md` — fill every placeholder; do not trim the
   contract. Taps, screenshots, and `describe-ui` run in parallel across
   distinct UDIDs without cross-talk (see below for the exact scope of that
   claim).
6. Review evidence (below), then optionally `farm down`. The human can watch
   everything live: `farm serve` → http://localhost:8421/farm.

## Slim devices

A slim simulator never starts 173 services an app under test does not need
(Siri, iCloud sync, health, telemetry and the like; the list, taken from
simslim, is `bin/farm-slim-labels.tsv`). The Share sheet, Game Center's daemon
(XCUITest launches wait ten seconds without it) and the Keychain work.

- `farm status` has a SLIM column (`slim` in the JSON): `slim`, `stock`,
  `partial` (some of the list), or `pending` (set slim, and the next boot by
  `farm` makes it so). It is read from the file on the Mac.
- `farm slim status [target…]` asks a booted device itself how many services
  are off, and counts its processes: about 60 to 90 slim, over 200 stock.
  `farm` makes the same check after every slim boot and warns when a runtime
  ignored the setting.
- `farm slim on|off <target>` changes a device from its next boot. Devices
  `farm` did not slim when it made them stay stock until someone says `on`.
- The setting lives in `/private/var/tmp`, keyed by UDID, and is lost when the
  Mac restarts. `farm` writes it again before each boot, so a farm device boots
  slim through `farm` and stock through a plain `simctl boot`.
- For a simulator outside a farm, before EVERY boot:
  `/Users/justin/dev/ios/Bakery/bin/farm-slim on <udid>`, then
  `farm locked boot -- baguette boot --udid <udid>`. Not `simctl boot`:
  Xcode 27's Device Hub can take the input of a simulator it starts, which then
  ignores baguette's touches and key presses while baguette answers
  `{"ok":true}`; `tap --label` still works. It does not happen every time. Seen
  on Xcode 27.2 with baguette 0.6.0: three of three iPhone 17 Pros (two on iOS
  26.5, one on 27.2) took nothing, an iPad Pro 13-inch on 26.5 took everything,
  all four slim. On one already booted run `baguette heal --udid <udid>`, which
  restarts the home screen, so launch the app again after it.
- If a check fails only on a slim device, repeat it with `FARM_STOCK=1` before
  you blame the app.

## Device state: clones, tags, and what agents may destroy

A farm boots pristine: no session, no onboarding completed. Some apps gate
sign-in behind a Cloudflare-checked, human-only web form — no agent can
complete it. Two sessions paid for this the hard way: one sign-out
regression test destroyed the standing `glass-iphone`'s login for the rest
of that session (re-auth was never regained), and a fresh `media` farm
shipped ten of thirty final-matrix rows as PENDING-SIGNIN because nothing on
it was ever signed in. Treat authenticated state as scarce, not
reproducible:

- **Provision it once, then copy it, never re-create it.** `farm clone
  <role> [--as <instance>] [--to <farm>] [--no-boot]` duplicates a device —
  keychain, containers, and preferences included — in ~3 s (APFS
  copy-on-write; see `docs/findings/2026-08-24-farm-latency-and-clone.md`).
  It works across farms (`--to <farm>`), which is how one farm's authed
  template seeds another's. The source must be Shutdown to clone (the
  command shuts it down for you and boots it again at once — expect a brief blip
  if a human is watching that device in `farm serve`). `farm clone` never
  deletes anything; a destination instance that already exists is a hard
  error naming the `farm rm` (or `farm rm --standing`) to free it first. A
  cloned device is an ephemeral by default (unless `--as` names a standing
  role) and carries the same `farm rm` cleanup contract as `farm add`.
- **Record what a device holds, so agents can read it instead of
  discovering it.** `farm tag <target> authed=anilist` (or `owner=`, `dead=`,
  any `k=v`) shows up in `farm status --json` → `.devices[].tags` and in
  `farm status`'s TAGS column. An agent then learns its device is signed in
  without launching the app and navigating to a profile screen — the exact
  round trip that cost the `media` session a full app-drive per check just
  to answer "are we blocked?". `farm tag <target>` with no `k=v` reads the
  current tags; `--rm <key>` clears one. Tags are keyed by UDID, so a clone
  does not inherit a reused name's old meaning — copy them forward
  explicitly (`farm clone` already does this for you when the source has
  tags).
- **Destructive checks — sign-out, reset, reinstall — run on a clone or an
  ephemeral, never on a standing role.** The mechanism already exists
  (`farm add` for a pristine device, `farm clone` for an authed one); the
  discipline is choosing it before the check, not after.
- **Restoring an auth-dead standing device is a deliberate orchestrator
  two-step**, never a dispatched agent's job: `farm rm --standing <inst>`
  then `farm clone <src> --as <inst> [--to <farm>]`. `farm rm --standing`
  only ever takes exactly one instance — it destroys a standing device, so
  there is no batch form to reach for by accident.

## Driving rules (hard-won; do not relearn these on the farm's time)

- **FIRST, before planning any check: do NOT rotate.** Post-rotation
  observation is untrustworthy on this build, so no rotation-dependent check
  can be reported PASS or FAIL — design the check around rotation from the
  start (see `## Rotation` below for the full signature and for the software-
  keyboard trigger to use instead). A full agent-pass was lost to discovering
  this late.
- Every command targets an explicit UDID. `--udid booted` does not exist here.
- Every baguette call takes `--device-set "$HOME/Library/Developer/Farms/<farm>"`
  (default farm: `.../Farms/bakery`). Get the exact path from
  `farm status --json` → `.deviceSet`.
- After a COLD `farm up` (devices freshly created), simctl reports `Booted`
  well before SpringBoard is rendering — up to ~1–2 minutes early; the first
  screenshot can show the Apple logo and boot progress bar. Screenshot-verify
  readiness (you see SpringBoard or your app) before deriving any coordinate.
  `simctl bootstatus` returns "already booted" and does NOT catch this.
- Launch the app, sleep 2, THEN `baguette describe-ui --udid $U --device-set … 2>/dev/null`
  — it dumps the FRONTMOST app, and stderr merged into stdout corrupts the JSON.
  Where you know the identifier of the element you're waiting for (a UIKit
  `accessibilityIdentifier`, not the human-facing `.label`), `farm wait
  <role> --a11y-id <id> [--timeout s] [--interval s]` replaces the fixed
  sleep-and-hope with polling the real signal: exit 0 = found before the
  timeout, exit 1 = a valid negative (describe-ui worked the whole time, the
  element just never appeared — not a tool failure), exit 3 = describe-ui
  never once returned a usable tree. `--timeout` (default 10) is always
  wall-clock seconds, never attempts × interval.
- The root node's frame is the gesture coordinate space, in points. Read it
  fresh; do not reuse cached sizes or bezel/chrome numbers.
- Verify EVERY tap: a correct coordinate transform does not guarantee a
  correct landing, and `{"ok":true}` proves delivery, not effect. `farm tap`
  (next bullet) does that verification for you; where it cannot see the change,
  fall back to screenshot → Read → confirm before the next step.
- Default tap procedure: `farm tap <role> <x> <y>` (`--verify a11y` is the
  default) — it snapshots the a11y tree, taps, re-snapshots, prints the
  changed nodes, and retries silent drops (exit 0 change / 1 no-effect / 2
  geometry-refused / 3 tool-failure — describe-ui or the tap itself failed:
  retry once, then COULD-NOT-TEST). `a11y` is the default for good reason:
  it has none of the exposure below, because comparing tree nodes rather
  than pixels naturally ignores chrome-only rendering noise and never has to
  refuse a coordinate. Exit 1 means "no further a11y change", NOT "dropped
  tap": idempotent controls settle into exit 1 after their first success, so
  interpret it against the screen state you expect rather than
  auto-classifying it as a drop. (Pass the ROLE, not a raw UDID, whenever
  you can — the pre-tap geometry gate that produces exit 2 only fires when
  `farm tap` knows which device reference to check against.)
- For a control the a11y tree cannot see at all (a floating action button, a
  decorative overlay, SwiftUI content drawn by a modifier — `farm tap` will
  report exit 1 there even when the tap landed), use `farm tap <role> <x>
  <y> --verify screenshot`. Its contract is narrow — read it exactly, it is
  not "screenshot mode = visual confirmation":
  - It masks the entire top-chrome band (status bar + nav bar, height
    measured per role) before comparing pixels, because nav-bar chrome
    (title fade, back-button highlight) renders pixel-only effects no
    accessibility diff would ever see, and would otherwise read as a false
    change on every tap.
  - Exit 0 means pixels OUTSIDE that masked band differed from the pre-tap
    baseline and STILL differed on a recheck ~300 ms later. That confirms
    SOME durable on-screen effect — it does NOT mean the intended control
    fired, and it is not a change confined to the masked band.
  - Exit 1 means no unmasked durable difference — "not confirmed", never
    "nothing happened".
  - Exit 3 for any x ≤ 44pt: it refuses the tap outright, before capturing
    anything. A touch that close to the leading edge can be claimed by
    iOS's screen-edge back-swipe gesture recognizer — a SYSTEM recognizer,
    not the app's — so a durable change afterward may be the system's own
    navigation, not the caller's control. Pixel comparison cannot resolve
    that ambiguity, so this mode declines to guess; use `--verify a11y` or
    `--verify none` there instead.
  - Exit 3 ALSO covers a quiescence timeout: before it ever taps, it
    requires two consecutive pre-tap screenshots (cropped to the masked
    band, ~300 ms apart) to compare byte-identical, so it never mistakes an
    already-in-flight animation for a stable pre-tap baseline. If the screen
    never settles within 5 such captures, it exits 3 rather than trusting an
    unstable baseline — this is a legitimate "the screen won't hold still",
    not a tool bug; retry once the screen is expected to be idle.
  - It captures at least four screenshots per attempt — two consecutive
    pre-tap quiescence checks, one post-tap, and one persistence recheck ~300
    ms later — plus roughly 1.0s of fixed sleeps between them (~2.2s of
    overhead before `describe-ui`'s own cost even enters it). `describe-ui`
    itself measures anywhere from 0.8s to 4.0s depending on the size of the
    tree being dumped (see the latency bullet below), so whether this mode
    is cheaper than `--verify a11y` depends on your current tree size, not a
    fixed ratio — on a small, cheap tree `--verify screenshot` is the
    SLOWER option. Reach for it because it sees pixel-only effects (title
    fade, back-button highlight) that an a11y diff never would, not because
    it is fast.
  Manual screenshot → Read → confirm remains the fallback for anything even
  `--verify screenshot` can't settle (e.g. a claim about color or
  composition, not presence of change).
- `{"ok":true}` means DELIVERED, not effected: a tap at a verified-correct
  coordinate on a plain `List` button was observed producing no effect at all
  with a success ack, then succeeding on retry in the same session (seen
  independently on both the small-phone and iPad farm devices). For checks
  whose PASS is "nothing happens" (passthrough, opt-out toast, sub-threshold
  swipe): prove the coordinates live FIRST — show the same point produces an
  effect where it should — then run the no-op check; otherwise a dropped tap
  is indistinguishable from a correct no-op.
- "The harness is flaky" is an attractive explanation that can absorb genuine
  product bugs, so when a no-effect tap repeats consistently at one target,
  suspect the app's hit-testing before the harness and read the source (field
  case: a full-width toast ignored taps on its empty area because SwiftUI does
  not hit-test empty stack area — filed as harness flakiness for about a day).
- A swipe that must register as a drag needs `duration >= 1.0` seconds: at
  0.15–0.3 s a ~20 pt swipe was recognized as a TAP (fired `.onTapGesture`
  instead of `DragGesture` on ipad → false FAIL).
- Dimension-check EVERY describe-ui read against the device's expected
  geometry, not just the first read. A targeted concurrency test (three
  concurrent per-device loops × 300 sequential `describe-ui` calls = 900 total,
  all three devices co-booted with the app frontmost) could not reproduce the
  one field observation of a wrong-device tree: 0 mismatches, 0 wrong-device
  frames, 0 failed calls. That does not exonerate the field observation — a
  single occurrence in production is not falsified by 900 clean iterations on
  a fresh, otherwise-idle farm — so keep the check; it is cheap insurance.
- Resize checks: raise the SOFTWARE KEYBOARD instead of rotating — a genuine,
  fully observable, reversible container-size change (measured: 301 pt on
  iphone, 378 pt on ipad), unaffected by the rotation bug. Tap a text field to
  raise; dismiss to restore.
- SwiftUI content drawn by modifiers (e.g. `.background(...material, in:
  Capsule())`) exposes NO a11y frame for the visible shape — only inner text.
  To recover painted bounds, use the pixel-diff technique:
  `references/pixel-diff-bounds.md`.
- Evidence is an unambiguous state change (a label flips, a toast disappears),
  never "the screenshot looks right".
- Token discipline: prefer `describe-ui` + jq filters over screenshots for
  reading state; use `baguette screenshot --scale 2` (or 3 on iPad) when you
  do need pixels; filter xcodebuild output always. This is a wall-clock rule,
  not just a token rule — measured across six verification-heavy agent runs,
  screenshot read-backs cost 3x describe-ui at equal per-call tool cost (the
  expense is image interpretation). Screenshots are for claims ABOUT pixels
  (color, gradient, composition); state changes get describe-ui assertions.
- Before your first interaction, read `references/recipes.md` — field-tested
  recipes and state-management traps (cfprefsd defaults caching, pixel-vs-
  point tap scaling, busy-main-thread drag-to-tap conversion, one-shot
  re-arm procedures, timing-window capture). Each was expensively
  rediscovered at least once; do not pay for them again.
- **There is no `timeout(1)` binary on macOS.** Prompt-level `timeout 540 …`
  advice fails, and an agent discovered that the hard way. Bound every farm and
  `xcodebuild` call with your harness's own per-call tool timeout, and write
  your report progressively so a stall leaves diagnosable evidence rather than
  600 seconds of silence followed by a watchdog kill.
- **A "Busy / failed preflight checks" launch failure gets one plain retry**
  before you diagnose anything. Seen once, cleared on retry.
- **Reading state is not free, and `describe-ui`'s cost is NOT a flat
  constant — it scales with the size of the tree it dumps.** Measured
  per-call: `baguette screenshot` ~300 ms, `tap` ~340 ms (both roughly
  tree-size-independent — see `docs/findings/2026-08-24-farm-latency-and-clone.md`).
  `describe-ui` measured 1737–1989 ms with a large app tree frontmost, and
  separately ~0.4–0.5 s against the Settings screen's much smaller tree — a
  4x spread on the same machine. Budget for the size of what you're
  dumping, not a single number. The consequence that holds regardless: a
  verified `farm tap` (default `--verify a11y`) pays two `describe-ui` calls
  (pre- and post-tap), so its cost roughly doubles whatever describe-ui
  costs against your current screen — before any retry. `farm tap --verify
  screenshot` instead captures at least four screenshots (two pre-tap
  quiescence checks, one post-tap, one persistence recheck) plus ~1.0s of
  fixed sleeps — call it ~2.2s of fixed overhead — for controls the a11y
  tree cannot see at all. Whether that beats `--verify a11y` depends on your
  tree size: against a large tree it can win, against a small/cheap tree
  (like Settings above) it is the SLOWER option. Choose it for what it can
  see, not for speed.
- **A tap followed by a screenshot cannot sample a transition under ~600 ms.**
  Two processes, ~300 ms of connect latency each; a 300 ms morph is over before
  the second one attaches. Use `farm record <role> -o <dir> --tap <x,y>
  --frames <ms,…>` for mid-transition evidence, never a hopefully-timed
  screenshot — see `## Animation checks` below.

## Parallel safety — what is actually verified

Three devices were driven concurrently with 20 taps each (60 taps total),
plus per-device screenshots and `describe-ui`: **no cross-talk**. Every
device's end state was fully explained by its own gestures and its own root
frame; the one device whose result differed (ipad, taller root → same
relative y lands on a different row) reproduced identically when re-run solo.

Scope that result honestly: **touch gestures, screenshots, and `describe-ui`
in parallel across distinct UDIDs are verified at tap-scale workloads.** It
is a smoke-level result, not a proof for every gesture mix — long swipe
sequences and `baguette input` streams are untested. If you run a heavier mix
in parallel and see anything anomalous, suspect the concurrency and re-run the
device solo before reporting.

Burst scale honesty: the verified claim is THREE devices at tap-scale
workloads. A burst farm of 6–8 devices is expected to work by the same
mechanism (distinct UDIDs, per-device commands) but is UNVERIFIED — first
anomaly on a bursted farm, re-run the device solo before reporting.

Recording under concurrency is **verified SAFE for exactly one shape: one
recording + two tap-scale drive loops.** `simctl io recordVideo` ran on
`farm-iphone` while `farm-ipad` and `farm-small` each took 30 verified `farm
tap`s: zero geometry-refused taps, zero anomalies, and both driven devices
kept producing real periodic effects for the full ~177 s the recorder was
active; the movie itself was valid and temporally correct (app → terminate →
Home Screen → relaunch → restored, in strict order). So an animation pass does
NOT need to be serialized behind tap-driving agents. Beyond that shape —
more than one simultaneous recording, or heavier gesture mixes under a
recording — is still unverified.

## iPhone Duo — the `duo` role (foldable, iOS 27.2)

Needs baguette >= 0.6 (`baguette --version`). Under an older baguette,
`farm posture duo` reports `"posture":"none"` and every `farm tap duo …`
refuses with exit 2 rather than tapping blind.

- **Create it on purpose:** `farm up duo` creates and boots `<farm>-duo`
  (standing tier: `farm clean` never sweeps it, `farm rm` needs
  `--standing`). A plain `farm up` boots an existing duo but never creates
  one. `farm add duo` makes ephemeral `duo-2`, … under the usual cleanup
  contract. It boots **folded**.
- **Three fold states**, set with `farm fold duo closed|open|tall` (waits
  until describe-ui reports the state, then prints the posture JSON; ~5 s),
  read with `farm posture duo`:

  | state | lit panel | UI | tap space (pt) | screenshot (px) | chrome mask |
  |---|---|---|---|---|---|
  | `closed` | outer | portrait | 466x678 | 1398x2034 | right 84pt column |
  | `open` | inner | landscape-left (natural posture) | 669x951 | 2007x2853 | top 84pt + left 60pt |
  | `tall` | inner | portrait (held tall) | 669x951 | 2007x2853 | top 82pt |

- **Coordinates are the lit panel's own portrait grid** — describe-ui
  child frames, `baguette screenshot` pixels ÷ 3, and tap space all agree.
  In `open` the app window is 951x669 landscape drawn SIDEWAYS in that grid,
  and the screenshot is the raw panel buffer, also sideways (`simctl io …
  screenshot --display=3` returns it upright instead). Take tap points from
  describe-ui child frames; do not use the root `.frame` (it reads
  `951x669@0,282` when unfolded) — the gate uses `.screen` for this reason.
- **Folded, the status bar and the back chevron are a column on the right
  edge**, not a top band; there is no top nav bar. The screenshot-verify
  mask follows this, so `--verify screenshot`'s 44pt leading-edge refusal
  also moves: in `open` it refuses y >= 907 (the UI's leading edge is the
  buffer's bottom).
- **Do not drive `baguette orientation` on the duo yourself.** Unfolded, its
  names are one step off the UI's (`portrait` → landscape-left UI,
  `landscape-right` → upright UI). `farm fold` already does the right thing.
- `farm record` uses `simctl io recordVideo` and has not been verified on the
  duo: check which panel the movie shows before relying on it.

## Rotation — DO NOT trust automated observation after rotating

`baguette orientation --udid $U --device-set … <portrait|landscape-left|landscape-right|portrait-upside-down>`
exists and is per-device (no Device menu, no window focus), and it visibly
does *something* on-device. But observing the result is **UNTRUSTWORTHY** on
this build. Mind what was actually verified where: the screenshot and
root-frame failures were seen on **both** `iphone` and `ipad` (identical
signature); the tap failure was only ever attempted on `iphone`; `small` was
not tested at all.

What was observed after `landscape-left`:

- **Both devices:** screenshot pixel dimensions do **not** swap. The canvas
  stays portrait (iphone 1206x2622, ipad 2064x2752) with the portrait layout
  rendered rotated 90° *inside* it — text reads sideways along the edges.
- **Both devices:** the `describe-ui` root frame is not a clean swap — iphone
  reported `402x184.9@0,344.5` instead of `874x402`, ipad `1032x774@0,301`
  instead of `1376x1032`. On iphone, the only device whose tree was examined
  element-by-element, the root also contradicts its own children, whose
  coordinates are still in portrait space.
- **`iphone` only:** a tap computed from that landscape tree produced **no
  state change at all** — those coordinates did not map to real screen
  positions. Tap-verify was never attempted on `ipad`, so ipad's tap path is
  untested; expecting it to fail the same way is inference from the identical
  screenshot/root-frame symptoms, not an observation.

This is structural to the rotation path, not an app orientation lock: the
app under test declares landscape support in its Info.plist.

Therefore, on the farm:

- Do **not** derive coordinates from a rotated device.
- Do **not** report PASS or FAIL for any post-rotation check. Rotation-
  dependent checks are COULD-NOT-TEST territory, pending an upstream fix in
  `baguette`.
- Flag anything rotation-based for **human review in the farm web view**
  (`farm serve` → http://localhost:8421/farm) instead of asserting a result.

Rotating back to `portrait` does restore a genuine portrait layout (confirmed
on both devices), so a stray rotation is recoverable — but portrait is the
only state the farm can be reliably observed in.

## Animation checks

`farm record <role> -o <dir> [--for <s>] [--tap <x,y>] [--frames <ms,…>]` is
the interface: it wraps `simctl io recordVideo` (`baguette stream` looks like
the right tool for this and is NOT — at 0.1.85 it emits its multipart header
and then zero frames, see `docs/upstream/07-stream-emits-no-frames.md`),
holds a per-farm pidfile lock so a stale lock from a crashed call is reaped
instead of wedging every later recording, and cleans up the recorder on any
exit path including a mid-recording failure. `--tap` taps mid-recording;
`--frames` extracts JPEGs at millisecond offsets **relative to that tap** —
for a single mid-transition frame this is one call, not a separate
record-then-`ffmpeg` pipeline you assemble yourself. It reports
`movie_duration_s` (via `ffprobe`) and `tap_offset_s` in its JSON result, and
`frames` lists only the offsets that actually produced a frame.

**The recorded timeline runs from wall-clock recording start to the LAST
on-screen change — not to when the recorder stops.** A screen that goes
static after some point gets a short movie regardless of how long `--for`
requested; a recording of a genuinely static screen can legitimately come
back near-zero-length. This is Apple's `simctl`/CoreSimulator, not a `farm
record` bug — full reproduction in
`docs/upstream/08-recordvideo-damage-driven-timeline.md`. `farm record`
warns to stderr when `movie_duration_s` comes back under half of the
requested `--for`, but a `--frames` offset that falls past the real timeline
still just produces no frame for that offset, not an error — read the
warning, and if you asked for a moment after the screen stopped changing,
expect it to be missing.

Operational note: recording captures whatever is already on screen during its
~1s spin-up, so **start recording before your clean-state reset**
(`farm launch --fresh`) and expect those pre-reset lead-in frames at the
head of the file — they are the previous session, not a capture bug.

For frame extraction and animated-vs-snapped reading, use the
inspecting-ios-simulator-animations skill — coarse strips cannot distinguish
a snap from a smooth move; sample finer.
For timed gesture sequences use `baguette input` (newline-delimited JSON) —
separate CLI invocations add startup jitter that smears timing. Start the
stream with `sleep 1` before the first event: baguette 0.6.0 acks but drops
touches sent in roughly the first half second of an `input` session (see
`references/recipes.md`).

## Machine-wide state (the set boundary does NOT cover these)

- `baguette lifetime` — read before changing, restore after.
- `farm serve`'s port (8421) is shared; one server at a time. `farm serve` is
  HUMAN-facing: agents never start or probe it (agents observe via
  `screenshot`/`describe-ui`, which need no server). Device names are
  farm-prefixed (`bakery-iphone` vs `scratch-iphone`), so name collisions
  across farms are gone; `farm serve`'s pre-flight still compares UDIDs as
  defense in depth — don't hand-roll port checks.
- Accessibility UI settings are per-device, NOT machine-wide: appearance,
  content size, increase contrast, and Reduce Motion all go through `farm ui
  <target> [--appearance light|dark] [--content-size <s>] [--reduce-motion
  on|off] [--increase-contrast on|off]` and affect only the device you set
  them on, and all four propagate to a RUNNING app with no relaunch
  (verified: a Settings row went 28pt → 96pt on a content-size change, and the
  Reduce Motion toggle flipped live in the foregrounded app). `farm ui
  <target>` with no flags reads the current values (JSON). `farm reset-ui
  <target> [--terminate <bundle-id>]` restores light / large / contrast off /
  Reduce Motion off in one call — run it before handing a device back or
  reporting. If a setting appears not to have applied, suspect a stale screen
  from a no-op `launch` before suspecting preference caching.

## Reviewing agent reports

- COULD-NOT-TEST is a valid, welcome answer; an agent that always returns
  PASS is worthless.
- When two agents disagree, or one reports something surprising about app
  behavior: read the SOURCE. It is cheaper than another simulator run and it
  is definitive. Confidence and detail are not accuracy.
- Discount any finding whose preconditions were disturbed (e.g. the human was
  interacting with that device in the farm view mid-check).

## Admin reference

`FARM=<name>` env selects the farm (default `bakery`); there is no config
file — set it per invocation or export it for the session.

```
up [duo] | boot <target…> | status [--json] | farms | udid <target> |
slim on|off <target> | slim status [target…] [--json] |
locked <boot|shutdown|create> -- <command…> |
add <role> [N] [--json] | rm <instance…> | rm --standing <instance> |
tag <target> [k=v…] [--rm <key>] |
clone <src> [--as <inst>] [--to <farm>] [--no-boot] |
clean | install <.app> [tgt…] |
launch [--fresh] [--console] <bundle-id> [tgt…] [-- <argv…>] |
terminate <bundle-id> [tgt…] |
tap <target> <x> <y> [--verify a11y|screenshot|none] [--retries N] [--duration s] |
wait <target> --a11y-id <id> [--timeout s] [--interval s] |
record <target> -o <dir> [--for s] [--tap x,y] [--frames ms,…] |
fold <target> closed|open|tall [--timeout s] | posture <target> |
ui <target> [--appearance light|dark] [--content-size s] [--reduce-motion on|off] [--increase-contrast on|off] |
reset-ui <target> [--terminate <bundle-id>] |
serve [--detach|--stop] | down [--clean] | reset
```

Targets are role (`iphone`), instance (`iphone-2`), or full name; `tap`
also accepts a raw UDID (no geometry gate; `--verify screenshot` refuses a
raw UDID outright since it has no pixel reference to gate on). `rm
--standing` takes exactly one instance and is orchestrator-only — see
`## Device state` above and `references/agent-contract.md`.

Full flag semantics live in `/Users/justin/dev/ios/Bakery/bin/farm`'s own
usage text (run it with no arguments) and the `lib/*.sh` sources; that is
the source of truth if anything here ever drifts from it.
