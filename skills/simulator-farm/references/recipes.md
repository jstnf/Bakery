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

**Tapping INSIDE a timing window (e.g. a toast's Undo, 4s):** pre-compute the
button's frame from a previous occurrence's `describe-ui`, then trigger +
tap as one `baguette input` newline-JSON stream (single process, no CLI
startup jitter between events).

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
