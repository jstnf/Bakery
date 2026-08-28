# `simctl io recordVideo` truncates every recording after the first, per device

**Status:** reproduced 2026-08-27, iOS 26.5 runtime, Xcode 26.5,
CoreSimulator-1051.54. This is Apple's `simctl`/CoreSimulator, not baguette —
noted here because it directly shaped `farm record` (Task 9), not filed
anywhere (there's no public tracker for CoreSimulator).

The **first** `simctl io <udid> recordVideo` session against a given booted
device produces a correct, full-length `.mov`. **Every subsequent** recording
against that *same* device — regardless of how the first one was stopped, how
long a gap separates the two, or which process starts the second one — comes
back truncated to a fraction of a second (observed: 0.07s–0.93s) even though
the recorder process itself stayed alive for the full requested duration and
exited cleanly on SIGINT.

## Reproduction

```bash
SET=/tmp/spikeset
U=$(xcrun simctl --set "$SET" list devices -j | jq -r '.devices[][][0].udid')

xcrun simctl --set "$SET" io "$U" recordVideo --force --codec h264 /tmp/a.mov &
p=$!; sleep 3; kill -INT "$p"; wait "$p"
ffmpeg -i /tmp/a.mov 2>&1 | grep Duration   # Duration: 00:00:02.9x  (correct)

xcrun simctl --set "$SET" io "$U" recordVideo --force --codec h264 /tmp/b.mov &
p=$!; sleep 3; kill -INT "$p"; wait "$p"
ffmpeg -i /tmp/b.mov 2>&1 | grep Duration   # Duration: 00:00:00.07  (truncated)
```

`record.log` for the truncated run looks identical to the correct one —
`Recording started` / `Recording completed. Writing to disk.` / `Wrote video
to: …` — with no error text anywhere. The only observable difference is the
container's actual frame timeline.

## What was ruled out

- **Not this task's pidfile/kill-forwarding logic.** `farm record` originally
  sent `SIGINT` only to `$!`, the pid bash assigns when backgrounding the
  `simctl()` wrapper function — in this environment that pid is a bash
  process which itself forks a direct child to run `xcrun`/`simctl` rather
  than exec'ing into it in place, and while blocked in `wait()` for that
  child it never forwards the signal, so the true recorder ran unbounded
  (confirmed directly: 15+ minutes, tens of MB, until the real child pid was
  signaled by hand). That is a real, separate, now-fixed bug in this repo's
  code — see `lib/capture.sh`. The truncation above is not it: the raw
  reproduction above uses plain `kill -INT "$p"` on `$!` with no pgrep-based
  child lookup at all, and still truncates on the second call.
- **Not a settle-time race.** A 3s and a 10s gap between the two recordings
  both still truncate the second one.
- **Not host-wide.** A *different, never-before-recorded* device on the same
  host, same farm, same moment records correctly (first recording: full
  duration; its own second recording: truncated). The corrupted state is
  scoped to the specific device that already did one recording, not to the
  host or `simctl` process in general.
- **Not `farm record`-specific.** Reproduced with three unrelated call
  shapes: through `farm record` end to end, through `bash -x` tracing of the
  same, and through the raw four-line `xcrun`/`kill`/`wait` shell snippet
  above with no farm code involved at all.

## Why it matters here

`farm record`'s whole point (Task 9) is *repeatable* timed capture — recording
the same device more than once across a session is the normal case, not an
edge case. A silently truncated second recording is dangerous specifically
*because* it doesn't fail: `[ -s "$mov" ]` still passes (the file is
non-empty), `record.log` reads clean, and only frame-offset extraction past
~100ms exposes the problem, with a warning that reads identically to "you
asked for a moment past the end of a short recording" (also a real, normal
outcome). A caller who doesn't check for that warning gets a plausible-looking
but empty `frames` array and no other signal anything was wrong.

`tests/record-smoke.sh` works around this by giving the `--tap`/`--frames`
frame-extraction check (the one that actually needs full-length, correctly
timestamped video) a device that has never recorded before, rather than
reusing the same device the lock-discipline checks already exercised —
those checks only need a movie file to *exist*, so the truncation doesn't
affect them. `farm record` itself does not attempt any workaround (no known
host-level fix short of deleting and recreating the device between
recordings, which is not something a capture primitive should do to a
caller's device without being asked); it is documented here so a future
caller who wants to record the *same* device twice in one investigation knows
to expect the second capture to be short, and can plan around it (fresh
ephemeral device per recording, or accept plain-length checks only past the
first).
