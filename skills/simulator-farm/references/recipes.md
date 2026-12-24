# Field recipes — hard-won interaction and state-management knowledge

Read this before driving. Every entry below was paid for with real agent time;
two of the traps were independently rediscovered by different agents hours
apart in one project. Do not relearn these on the farm's clock.

## State traps

**`simctl spawn <udid> defaults write/delete` does not reach the app.**
cfprefsd serves the app a cached preference store; writes and deletes from
outside the process are silently invisible to a running (and often a
relaunched) app. Every "reset the one-shot flag via defaults delete" attempt
is a NO-OP that costs a full observe cycle to discover. Working alternatives,
in order: (1) uninstall + reinstall the app — UserDefaults die with the
container while keychain entries (auth sessions) survive; (2) drive the
app's own UI to reset the state; (3) read (never write) the plist directly
with `plutil -p` on the container path for *verification only*.

**Screenshot pixels are not points.** The farm's screenshots come back at a
device-scale multiple (and the web view downscales further); deriving tap
coordinates from screenshot pixel positions lands taps ~1.5x off and they
"mysteriously" miss. Always derive coordinates from `describe-ui` frames
(already in points), and only ever sanity-check them against screenshots.

**A busy main thread converts drags into taps.** When the app's main thread
is loaded (first frame after launch, mid-animation, watcher storms), a 1.0 to
1.2s synthetic drag can be DELIVERED as a tap: the gesture fires
`.onTapGesture`/button actions instead of engaging swipe recognizers. This
reproduces on stock screens and predates any app code you are testing. Before
concluding "swipe is broken": wait ~2s after launch/deck settle, retry once,
and — if it persists — probe a control screen (a different tab) with the same
recipe before blaming the app or the harness.

## Known-good interaction recipes

**Leading/trailing swipe on a List row with `.swipeActions`:**
start at the row's edge inset ~10pt, travel ≥ half the row width, duration
1.0-1.2s, y fixed at the row's midY from a fresh `describe-ui`. Shorter
durations are recognized as taps (documented in SKILL.md); longer travel
with `performsFirstActionWithFullSwipe` commits the action — stop at ~55-60%
width for reveal-only checks.

**Re-arming one-shot flags (nudges, hints):** uninstall + reinstall (see the
cfprefsd trap above). Budget one build-install-launch cycle (~1-2 min) per
re-arm; batch all checks that need an armed state into one session before
firing it.

**Timing-window UI (toasts, transient overlays):** `simctl io recordVideo`
during the trigger, then extract frames with
`ffmpeg -i out.mov -vf fps=20 f%03d.jpg` and Read only the 2-3 frames around
the event. Live tap-then-screenshot round trips lose races against windows
under ~2s; several direct attempts at a ~1s toast landed before or after it.

**Content in a SEPARATE UIWindow (NotiWindow toasts, custom overlays) is
INVISIBLE to `baguette screenshot`.** The pill is on screen and fully live in
the a11y tree, but `baguette screenshot` composites only the main window —
the frame comes back toast-less and a visual check false-FAILs. Raw
`xcrun simctl --set "$SET" io $U screenshot out.png` composites every window
and captures it correctly; `simctl io recordVideo` likewise. `describe-ui`
DOES see the extra window, so state assertions are unaffected — this trap is
screenshot-only.

**Tapping INSIDE a timing window (e.g. a toast's Undo, 4s):** pre-compute the
button's frame from a previous occurrence's `describe-ui`, then trigger +
tap as one `baguette input` newline-JSON stream (single process, no CLI
startup jitter between events). For windows ≥4s a plain sequential recipe is
verified to fit without `input` streams: trigger tap → sleep 1.5 → fresh
`describe-ui` (finds the live button frame; on this screen's tree that call
cost ~1.8s — describe-ui's cost is tree-size dependent, not a fixed
constant, see SKILL.md's latency bullet) → tap its center — lands around
t+3.5s with the mutation confirmed on that tree size; budget the actual cost
on yours if the screen is much bigger or smaller. Run that whole sequence as
ONE
uninterrupted bash call: any inter-tool-call pause (inspecting a screenshot
mid-sequence) reliably outraces the toast, and a tap landing after dismissal
falls through to the content underneath — on wide layouts that's an
unintended navigation, not a no-op.

**Typing into a system `.searchable` bar:** tap the collapsed search field,
wait ~1s for the keyboard, then `baguette type --udid $U --device-set … --text
"your query"`. Do NOT drive it per-character through `baguette input` — one
session burned several attempts rediscovering that a naive single call typed
nothing, when `baguette type` (and `baguette paste`, for non-ASCII) have
existed all along. `type` rejects non-ASCII and dead-key characters; use
`paste` for those.

**Cloning an authed device before a destructive pass:** any check that signs
out, wipes state, or reinstalls runs on a copy.

```
FARM=glass farm clone iphone            # → glass-iphone-2, keychain included
FARM=glass farm tag iphone-2 owner=task9
… run the destructive check on iphone-2 …
FARM=glass farm rm iphone-2
```

The clone shuts a booted source down for some seconds and re-boots it — expect a brief blip
if a human is watching that device in `farm serve`.

**Restoring an auth-dead standing device from another farm's template:**

```
FARM=glass  farm rm --standing iphone
FARM=bakery farm clone iphone --as iphone --to glass
```

Orchestrator-only. `farm clone` never deletes anything, so freeing the slot is
a deliberate separate act.

**Toggling Reduce Motion.** `simctl ui` itself has no Reduce Motion option, so
`farm ui <target> --reduce-motion on|off` wraps the `defaults write` +
`notifyutil` pair needed underneath — use the farm command, not the raw pair;
it propagates live to a running app with no relaunch. `farm ui <target>` with
no flags reads current appearance/content-size/contrast/Reduce-Motion back.

Static screenshots under-prove motion claims regardless — "no spring overshoot"
is not visible in a still. Pair it with `farm record --tap <x,y> --frames
<ms,…>` or the inspecting-ios-simulator-animations skill for motion
assertions, and report a screenshot-only motion check as qualitative.

**Synthetic swipes carry NO velocity signal.** SwiftUI's
`ScrollPhaseChangeContext.velocity` reads ~0.0–0.3 for baguette swipes at ANY
speed — a 0.2s flick and a 1.5s drag are indistinguishable at the
interacting→decelerating transition. Velocity-gated app behavior can neither
be exercised nor validated through the harness; design checks (and spikes)
around it, and report such checks COULD-NOT-TEST rather than passing them on
a gate that never fired.

**Session-scratchpad evidence dies in ~3 days** (macOS /tmp cleanup). Pre-fix
baselines, spike reference diffs, and measurement scripts have all been lost
to it. Anything feeding later work — a queued fix's evidence, a baseline a
regression check will need, a reusable script — gets copied to a durable home
(repo docs, the skill, the user's vault) the same session it is produced.
Corollary for regression checks: internal consistency (idle == post-change)
is not correctness; every layout/geometry fix names an anchor OUTSIDE the
change (a pre-fix capture, or a broken-build measurement on the same device)
— one regression shipped past a consistency-only verification.

## Evidence economics (measured)

Across six verification-heavy agent runs, reading screenshots back consumed
3x the wall clock of `describe-ui` at equal per-call tool cost — the expense
is model image-interpretation time, not I/O. Default to `describe-ui` +
programmatic assertions on frames/labels for STATE checks; spend screenshots
only where pixels are the claim (color, gradient, layout composition, glass
translucency), and crop/scale them to the region under test when possible.
A full evidence matrix that mixes both should be describe-ui-first with a
handful of closing screenshots, not screenshot-per-step.

## Session hygiene

- Test suites are cheap (~2s execution once built); simulator BUILDS are the
  fixed cost. A shared `-derivedDataPath` across agents is genuinely
  incremental — do not create per-agent build directories.
- One agent per device; parallel tap-scale driving across distinct devices is
  verified safe (see SKILL.md's parallel-safety section) — split INDEPENDENT
  scenario groups across devices when a matrix has 3+ of them, but keep
  stateful/sequential flows (mutate → observe → undo) on one device.

**A multi-device parallel matrix is a recipe, not a separate feature.**
Standing trio not enough rows? `farm add <role> N --json` (e.g. `farm add
iphone 3` for `iphone-2..4`) boots the extra ephemerals; dispatch one agent
per device (standing + ephemeral together) with independent scenario groups.
Whoever ran `add` owns the matching `farm rm` at pass end — see the cleanup
contract in SKILL.md's Session flow. If some rows need an authed device and
none of the burst devices have one, `farm clone` an authed standing role
into the burst instead of running those rows unauthenticated (see `## State
traps` above and SKILL.md's `## Device state` section).

**AX/HID fatigue on long driving sessions.** After ~20 minutes of continuous
driving on one device, synthetic gestures can stop registering and
`describe-ui` can degenerate to a 0×0 root frame. This is session fatigue,
not an app bug: terminate + relaunch the app (not the simulator) restores
both. Budget a relaunch into any session planned to exceed ~15 minutes of
continuous interaction.

**`baguette input` event schema:** every event line requires `width`/`height`
fields carrying the device's logical size, e.g.
`{"type":"touch1-down","x":160,"y":319,"width":402,"height":874}` — events
without them are rejected. Pace inter-event timing by pacing stdin (sleep
between printf lines inside one piped block).

**`baguette input` drops touches sent right after it starts (0.6.0):** events
written in the first moments of a session are acked `{"ok":true}` and never
reach the device. Measured on a farm iPhone and a default-set one: a flick
whose `touch1-down` went out 0, 0.1 or 0.25 s after start did nothing; at
0.5 s and later it scrolled. Put `sleep 1` first inside the piped block,
before the first event. 0.1.85 needed no pause. Also take `width`/`height`
from describe-ui's `.screen` (or root `.frame`), never from the largest
number in the tree: 0.6.0 adds `.screen.target.pixelSize` in pixels.

## Choosing verification fixtures

**Pick fixtures by PROPERTY at run time, never by hardcoded ID.** Live data
drifts under you: inside 48 hours of one plan being written, Chainsaw Man went
FINISHED (215+ → 232 chapters), Frieren finished airing, and Cowboy Bebop's
display title shortened below the 3-line threshold a test depended on. Three
fixture IDs, three drifts, each costing an agent a discovery loop.

Write the brief as "a currently-airing title", "a finished title with a title
long enough to wrap to 3 lines" — then find one through Discover or Search at
the start of the pass and report which one you used. The property is the
requirement; the ID is an implementation detail with an expiry date.

## Environmental limits (not bugs — do not debug these)

- **WKWebView media playback does not complete headlessly.** YouTube embeds
  never reach playback on the farm even with host network confirmed reachable
  and an app-side origin fix in place. The farm can verify wiring and fallback
  UI; a playback claim needs a physical device. Report it COULD-NOT-TEST, not
  FAIL.
- **Share-sheet consumers are thin on the simulator image.** There is no Notes
  app, so "share to Notes and confirm the PNG and URL land" degrades to the
  Print previewer — which shows the PNG but leaves the URL payload
  unverifiable. Check what the share sheet actually offers before writing a
  check that depends on a specific target.
- **AX/HID fatigue after ~20 minutes** of continuous driving on one device: see
  the entry under `## Session hygiene`.
