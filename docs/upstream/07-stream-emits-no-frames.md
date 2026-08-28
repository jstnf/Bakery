# `baguette stream` emits no frames (0.1.85)

**Status:** reproduced 2026-08-24, iOS 26.5 runtime, Xcode 26.5, baguette 0.1.85.

`baguette stream` writes its `multipart/x-mixed-replace; boundary=frame` HTTP
header to stdout and then nothing. No JPEG SOI marker (`FF D8 FF`) ever
appears.

## Reproduction

```bash
SET=/tmp/spikeset
U=$(xcrun simctl --set "$SET" list devices -j | jq -r '.devices[][][0].udid')
baguette stream --udid "$U" --device-set "$SET" --format mjpeg --fps 30 --scale 2 > out.mjpeg &
SP=$!
sleep 1
baguette press --udid "$U" --device-set "$SET" --button swipe-to-app-switcher
sleep 1.5
baguette press --udid "$U" --device-set "$SET" --button swipe-to-home
sleep 1.5
kill -INT $SP
wc -c out.mjpeg     # 76 bytes: the header, nothing else
```

## What was ruled out

- **Not a static screen.** The presses genuinely changed the framebuffer:
  `baguette screenshot` before and after the same `swipe-to-app-switcher`
  returned different md5s.
- **Not a missing stdin start command.** `--help` says the subcommand "Reads
  runtime config commands from stdin". Feeding `start` and `{"type":"start"}`
  both produced `[baguette] control: invalid line …` on stderr; feeding
  `{"command":"start"}` was accepted silently — so the control protocol is
  `{"command":…}`-shaped and the line was well-formed. Frame output was zero in
  all three cases.
- **Not fps- or scale-specific.** Reproduced at `--fps 30 --scale 2` and
  `--fps 20 --scale 4`.
- `baguette serve` streams to the browser successfully on the same devices, so
  the underlying framebuffer path works; the standalone subcommand does not.

## Why it matters here

`stream` is the natural backend for mid-transition capture: one process, no
per-frame connect latency, and no host-level lock. Measured alternatives are
worse — a separate `screenshot` process costs ~300 ms to attach, so a tap and a
screenshot cannot bracket a 300 ms animation, and `simctl io recordVideo` takes
a host-wide lock that is not farm-scoped.

Until this is fixed, the farm's recording wrapper has to drive `simctl io
recordVideo` instead, and carry its own pidfile discipline to make that
host-wide lock safe to share. If `stream` starts producing frames, that wrapper
can switch backends behind an unchanged interface.
