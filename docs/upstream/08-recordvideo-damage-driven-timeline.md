# `simctl io recordVideo`'s video timeline ends at the last on-screen change, not when the recorder stops

**Status:** reproduced 2026-08-29, iOS 26.5 runtime, Xcode 26.5,
CoreSimulator-1051.54. This is Apple's `simctl`/CoreSimulator, not baguette —
noted here because it directly shaped `farm record` (Task 9), not filed
anywhere (there's no public tracker for CoreSimulator).

**This replaces an earlier version of this file** (committed as
`08-recordvideo-second-recording-truncated.md`, since removed) that concluded
a device's *second* `recordVideo` session always comes back truncated. That
conclusion does not survive a proper control and is withdrawn below — kept
here as a worked example of the mistake, since the same superficial symptom
(`Duration: 00:00:00.07`, clean log, process alive the whole time) has two
very different explanations and it's worth recording which one it actually
was.

## The real mechanism

A `recordVideo` `.mov`'s timeline always **starts** at wall-clock recording
start (`t=0`) — confirmed directly, see trial D below — but it **ends** at
the last on-screen visual change, not at wall-clock stop time (confirmed by
trial A: a fully idle recording held for a real 3 wall-clock seconds ended
at 0.50s). Put together: **reported duration = recording start → last
damage event.** A screen that never changes after spin-up settle ends
almost immediately; any later motion — even after a long idle stretch —
extends the timeline to cover everything from `t=0` through that motion,
idle head included (trial D). `record.log` reads identically either way
(`Recording started` / `Recording completed.` / `Wrote video to: …`), and
the recorder process itself stays alive and exits cleanly on `SIGINT` for
the full requested duration in both cases — only the frame timeline is
short, not the recording.

## The discriminating experiment

Four raw `xcrun`/`kill`/`wait` recordings, no farm code involved, `ffprobe
-show_entries stream=nb_frames,duration`:

| # | device | on-screen activity | wall-clock held | reported duration | frames |
|---|---|---|---|---|---|
| A | fresh, first-ever recording | idle SpringBoard (nothing tapped) | 3s | **0.50s** | 59 |
| B1 | fresh, first-ever recording | continuous swipe motion throughout | ~8s | **7.99s** | 572 |
| B2 | same device as B1, immediately again | continuous swipe motion throughout | ~8s | **7.53s** | 189 |
| C | a device already recorded once (idle) | launch Settings, tap a real row (navigates) mid-recording | 3.3s | **3.33s** | 90 |
| D | fresh device, idle 5s **then** 3s continuous motion | 5s idle, then motion | ~12.0s | **11.68s** | 540 |

B1 vs. B2 is the control the earlier version of this file never ran: a
*second* recording, immediately after a first, on the *same* device — with
continuous motion — comes back full length. That alone falsifies "the second
recording is truncated." Recording C confirms it from the other side: a
device that had *already* been recorded once, tapped on a real UI element
(Settings → Accessibility row, which navigates) instead of a coordinate nudged
into believing nothing was there, also records full length as its second
session.

Recording A is the one that isolates the real variable: it's a *first*
recording, on a never-before-used device, and it's still short — because
nothing happened on screen. The original write-up never ran this cell; it
only ever recorded idle screens, so "first works, second doesn't" was
mistaking small-sample variance in incidental post-boot settle activity
(which can straddle the moment a tap happens to land) for a stable
"recording index" effect.

## The discriminating trial: does `t=0` mean recording start, or first damage?

B1/B2/C above don't actually settle this — motion begins at or near
recording start in every one of them, so "duration ≈ wall-clock" is
consistent with *either* hypothesis (recording-start origin, or
first-damage origin with the clock simply starting a beat late). Trial D
was built specifically to separate them: record a device idle for a known
~5s, *then* produce 3s of continuous motion, then stop.

- If `t=0` is recording start: reported duration ≈ idle + motion (~8s), and
  the frame timeline should show a long *idle head* — a gap with no motion
  content — before real frames resume around the 5s mark.
- If `t=0` is first damage: reported duration ≈ motion alone (~3s), with no
  idle head at all; the movie would effectively start when motion did.

Measured: idle stretch 5.03s (wall-clock), motion stretch 6.88s (longer than
the planned 3s — the swipe loop itself took longer to execute than
estimated), total wall-clock 11.96s. **Reported movie duration: 11.68s** —
matching the *full* wall-clock span, not just the motion portion. Reading
`best_effort_timestamp_time` per frame directly confirms why: a single frame
sits at `0.000000` (a startup/header frame), then there is a **real gap with
zero frames from just after 0s until 5.081667s** — matching the measured
5.03s idle stretch almost exactly — after which frames resume densely
through 11.68s, tracking the motion.

A second, independent check on the same file: `ffmpeg -ss` extractions at
1.0s/3.0s/4.5s (all inside the idle gap) come back **byte-identical**
(same md5, same file size) — there is only the one header frame to seek to
anywhere in that window — while extractions at 6.0s/8.0s/10.0s (inside the
motion window) are **all three different from each other and from the idle
frame**, showing real, distinct visual content exactly where wall-clock says
motion was happening.

**This confirms `t=0` is wall-clock recording start**, not first damage:
the idle head is present in the timeline as a real gap of the correct
length, not absent. `cmd_record`'s `--frames` arithmetic (offsets relative
to `tap_offset`, itself measured wall-clock from recording start) is
therefore sound as written; nothing about this finding requires changing
it. (The tautological "frames begin at pts=0" argument from an earlier
version of this section is removed — every container's first frame is
pts=0 by convention regardless of what real-world moment it represents, so
it demonstrated nothing; trial D is what actually earns this conclusion.)

What it does mean: a caller who taps dead space, or whose target screen is
otherwise static for a stretch, will get a short timeline and a `frames`
array missing whatever offsets fell past it — indistinguishable, from the
warning text alone, from a tool malfunction. `cmd_record` now probes the
finished movie's actual duration with `ffprobe` and reports it as
`movie_duration_s` in the JSON result (`null` if `ffprobe` is unavailable),
and warns to stderr when it comes back under half of the requested `--for`
— turning a plausible-looking but incomplete capture into something the
caller can act on, regardless of which of the two explanations above caused
it in a given run.

`tests/record-smoke.sh`'s `--tap`/`--frames` check was changed from the
retry-on-a-fresh-device workaround (a symptom of the wrong theory: it
happened to raise the odds of the tap landing during still-live post-boot
settle activity, without ever addressing why) to what actually fixes it —
launching Settings and tapping a real row that navigates, the same pattern
`tests/tap-verify-smoke.sh` already uses, guaranteeing on-screen motion at
the moment that matters regardless of which device or how many prior
recordings it's had.
