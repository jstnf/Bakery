# Field report — NotiWindow validation on the farm, 2026-08-03

First substantial non-smoke use of the farm: validating the `feat/resize-resilience`
branch of NotiWindow across `iphone`, `ipad`, and `small`. Roughly 300 gestures, five
agents, two headless recordings, one demo-app source change.

**Outcome for the caller:** the farm did the job. It closed gaps that a shared
`Simulator.app` could not — parallel work without focus hazards, and an animation pass via
headless recording. The items below are what got in the way, ordered by how much they cost.

---

## P0 — `describe-ui` returned a *different device's* geometry under concurrency

**The one correctness bug in this report.** Everything else is ergonomics or known.

Two agents were running concurrently, each pinned to its own UDID, each doing
`describe-ui` + `screenshot` + tap + typing. One call **targeting the iphone UDID returned
an iPad-shaped root frame**:

```
target:   29CABBE0-D1E8-4A01-8AA5-55B3D6B88929   (farm-iphone, iPhone 17 Pro)
expected: 402x874
returned: 1032x1376                              ← farm-ipad's geometry
```

The immediately following call on the same UDID returned `402x874`, and every subsequent
read stayed consistent. The agent independently re-confirmed its UDID→role mapping via
`farm status`, so this was not a targeting mistake.

**Why this is P0 rather than a curiosity:** the returned tree was *structurally plausible*.
Nothing about it says "wrong device" except the dimensions. An agent that trusted it would
have computed coordinates in a 1032x1376 space and tapped confidently into nonsense on a
402x874 screen — and, because taps also silently no-op (P1 below), would likely have read
the result as "the feature is broken" rather than "my tree was wrong". That is a false
FAIL against the product under test, which is the worst failure mode a validation harness
has.

**What caught it:** the agent contract requires sanity-checking the root frame against the
device's expected portrait size and *stopping rather than tapping* if it looks wrong. That
guard is currently the only thing standing between this bug and a fabricated result. It
should not be the only thing.

**Suggested fixes, cheapest first:**
1. Have `describe-ui` echo the UDID it actually served in its JSON, so callers can assert
   `response.udid == requested.udid` instead of inferring from dimensions.
2. Investigate shared/global state in the describe path under concurrent invocation.
3. Until fixed: document that `describe-ui` results must be dimension-checked, and note
   that concurrent `describe-ui` is suspect above tap-scale load.

**Scope honesty:** observed once, not reproduced deliberately. We did not stop to bisect it
because the run was mid-flight and the guard held. It is worth a targeted concurrency test
(N agents × repeated `describe-ui`, assert every returned root frame matches its device).

---

## P1 — Taps silently fail to register, with a success ack

Observed on `farm-small` and independently on `farm-ipad`: a tap at a verified-correct
coordinate on a plain `List` button produces **no effect at all**, then succeeds on retry
in the same session.

> **Scope correction (added after physical-device testing).** An earlier draft also cited
> taps on a *toast* doing nothing. That part was **a real bug in the app under test**, not
> harness flakiness: the toast pill is full-width via a trailing `Spacer`, SwiftUI does not
> hit-test empty stack area, and its background style adds no hit region — so taps in the
> empty portion are genuinely ignored by the app. Confirmed by targeted reproduction
> (3 taps + a 1.2 s swipe in the empty area: inert; one tap on the text: dismisses).
>
> Only the `List`-button case remains attributable to the harness. Flagged here because
> "the harness is flaky" is an attractive explanation that can absorb genuine product bugs
> — and did, for about a day.

`{"ok":true}` means the gesture was *delivered*, not that anything *happened*.

**Why it costs more than it looks:** it makes a single "nothing happened" observation
ambiguous — real failure, or dropped tap? That is tolerable when the expected result is a
visible change (retry and see). It is genuinely dangerous when the **PASS condition is
that nothing happens**, which is common in this domain:

- a swipe *away* from a toast's edge should be ignored
- an opt-out toast should ignore tap and swipe
- a passthrough tap should *not* dismiss the toast

For all of those, a dropped tap is **indistinguishable from correct behaviour**, and the
harness will happily hand you a PASS you did not earn. Our agents worked around it by first
proving the same coordinates *do* something in a case where they should — that is real
effort spent on the harness rather than the product.

**Suggested fixes:**
1. Retry-until-effect at the tool level, or an explicit `--retries N`.
2. Better: a `--expect-change` mode that snapshots, taps, re-snapshots, and reports whether
   anything changed — turning "delivered" into "had an effect".
3. At minimum, document it prominently; it currently is not in the skill's driving rules.

---

## P1 — Fast, short swipes are misread as taps

A 20 pt swipe at the CLI's default pacing (`duration` 0.15–0.3 s) was delivered as a **tap**
on `farm-ipad`. In an app where the same view carries both `.onTapGesture` and a
`DragGesture`, that fired the tap handler instead of the drag — and since the app's tap
handler dismisses the toast, the check under test (*a sub-threshold swipe should spring
back*) produced a **false FAIL**.

It only became reliable at `duration >= 1.0s`.

The agent caught this by reading the app's source and reasoning about which recognizer
could have fired. That is a good outcome for a careful agent and a bad one to depend on.

**Suggested fixes:**
1. Document a minimum `duration` for swipes intended to register as drags.
2. Consider raising the default, or emitting a warning below a threshold for short-distance
   swipes.
3. Consider more interpolation samples for short swipes so the gesture recognizer sees a
   drag trajectory rather than two endpoints.

---

## P2 — SwiftUI-drawn content exposes no frame, forcing pixel-diffing

Toast bubbles in this app are drawn as SwiftUI backgrounds (`.background(.regularMaterial,
in: Capsule())`). `describe-ui` exposes a frame for the inner `Text` but **not** for the
visible bubble. Agents needed the bubble's true extent — to tap its centre, and to prove
that empty space *beside* a narrow toast passes through.

Their workaround was to screenshot with and without the toast and pixel-diff against the
background colour to recover the rendered bounds. It worked (`farm-small` measured the
capsule at x≈120–270 pt this way), but it is slow, token-hungry, and fragile against
theming.

**Suggested fix:** expose rendered geometry — even a coarse "painted bounds" per node —
or document the padding-inference approach as the sanctioned technique with a worked
example. This will hit any SwiftUI app whose visuals come from modifiers rather than
discrete views, which is most of them.

---

## P2 — `farm serve` dies with its parent shell

`farm serve` runs in the foreground. Launched from a tool-invoked shell, it started
correctly (HTTP 200, three MJPEG streams) and then exited when that shell's job ended,
silently taking the web view down. Relaunching under `nohup … & disown` fixed it, verified
by polling after the parent exited.

**Suggested fix:** a `--daemon`/`--detach` flag, or have `farm serve` background itself and
print its PID. For an agent-facing tool the expected lifetime is "outlives the command that
started it".

---

## P3 — Ergonomics: make the verified tap a first-class operation

"Tap, screenshot, Read, confirm the state change, then continue" is the correct procedure
and it appears in every prompt. It is also boilerplate that every agent reimplements
slightly differently, and it is the step that gets skipped under pressure.

A `baguette tap --verify` (tap, then return a compact before/after diff of the a11y tree)
would fold P1 and this together and cut a lot of screenshot round-trips — which are the
single largest token cost in these runs.

---

## P3 — Recording under concurrency: still untested, still avoided

The skill flags recording-under-concurrency as unverified. We honoured that: the animation
pass ran solo on `farm-iphone` after the other agents finished, which cost wall-clock time.

Headless recording itself worked well solo — a 2.6 MB valid `.mov`, frames in correct
temporal order, and the documented pre-reset lead-in frames appeared exactly as described.
Frame extraction at 0.04 s steps cleanly resolved a spring transition and, separately,
proved a Reduce Motion cross-fade had **zero** vertical translation.

**Suggested fix:** a deliberate test of one recording + two tap-driving agents. If it is
safe, say so; the serialization is a real cost.

---

## Confirmation — rotation, independently reproduced

Before reading `docs/findings/2026-08-02-headless-smoke.md`, we hit the rotation failure
independently on the **default device set** via `Simulator.app`, and measured the same
signature the smoke test recorded on the farm:

```
iphone   expected 874x402   observed root 402x184.90@0,344.55
ipad     expected 1376x1032 observed root 1032x774@0,301
screenshots: pixel dimensions never swapped; portrait canvas with content rotated inside
```

Two independent observations, same numbers, two different device sets, two different
drive paths (`Device` menu / keystroke vs. `baguette orientation`). That strengthens the
existing conclusion that this is structural to the rotation path rather than environmental.

**Practical consequence worth adding to the skill:** we lost a full agent-pass to rotation
before concluding it could not be observed. The skill's warning is good; making it the
*first* thing under "Driving rules" would have saved that pass.

**Silver lining worth documenting as a technique:** for validating resize/stale-geometry
behaviour, **raising the software keyboard is a better trigger than rotation.** It produces
a genuine container-size change (301 pt on iphone, 378 pt on ipad, measured), it is fully
observable, it is reversible, and it is unaffected by the rotation bug. It let us verify
end-to-end a code path that rotation could not reach at all.

---

## What worked well, and should not change

- **Per-device sets with no `Simulator.app`.** The focus-stealing that corrupted an earlier
  shared-`Simulator.app` run — two agents' rotation commands landing on each other's
  windows — is structurally impossible here. That alone justifies the farm.
- **`farm up` / `install` / `launch` across all roles** is genuinely one-call admin.
  Build-once with `generic/platform=iOS Simulator` served all three devices with no fuss.
- **The agent contract.** Its root-frame sanity check is what caught the P0 above. Its
  explicit permission to answer COULD-NOT-TEST produced honest negative results in four
  separate runs instead of manufactured passes.
- **Documented failure modes with real numbers.** Reading the rotation section and finding
  our exact observed values was worth more than any amount of prose.
