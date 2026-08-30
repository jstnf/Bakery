# `simctl io recordVideo`'s video timeline is damage-driven, not wall-clock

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

A `recordVideo` `.mov`'s reported duration reflects only the **span of
actual visual changes** captured, not the wall-clock time the recorder ran.
On a screen with no on-screen motion, the frame timeline stops advancing
shortly after the recorder's own spin-up settle — regardless of how much
longer the process keeps running before being stopped. `record.log` reads
identically either way (`Recording started` / `Recording completed.` /
`Wrote video to: …`), and the recorder process itself stays alive and exits
cleanly on `SIGINT` for the full requested duration in both cases. The frame
timeline is what's short, not the recording.

## The discriminating experiment

Four raw `xcrun`/`kill`/`wait` recordings, no farm code involved, `ffprobe
-show_entries stream=nb_frames,duration`:

| # | device | on-screen activity | wall-clock held | reported duration | frames |
|---|---|---|---|---|---|
| A | fresh, first-ever recording | idle SpringBoard (nothing tapped) | 3s | **0.50s** | 59 |
| B1 | fresh, first-ever recording | continuous swipe motion throughout | ~8s | **7.99s** | 572 |
| B2 | same device as B1, immediately again | continuous swipe motion throughout | ~8s | **7.53s** | 189 |
| C | a device already recorded once (idle) | launch Settings, tap a real row (navigates) mid-recording | 3.3s | **3.33s** | 90 |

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

## What this means for `farm record`

`t=0` in the movie **is** wall-clock recording start, not "first damage
event" — confirmed by B1/B2/C all tracking the requested wall-clock window
from the start once there's something to capture. `cmd_record`'s
`--frames` arithmetic (offsets relative to `tap_offset`, itself measured
wall-clock from recording start) is therefore sound as written; nothing
about this finding requires changing it.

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
