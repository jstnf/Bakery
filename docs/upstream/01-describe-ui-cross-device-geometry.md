# `describe-ui` returned a different co-booted device's geometry, once, under concurrency

**Against:** baguette 0.1.85 (brew), macOS 26.5.2, Xcode 26.5 / iOS 26.5 runtime

## Summary

While driving two simulators concurrently (each pinned to its own UDID via
`--udid` and `--device-set`), a single `describe-ui` call targeting an
iPhone returned the root frame of the *other*, co-booted iPad — a
structurally plausible but wrong-device accessibility tree. We were not
able to reproduce this deliberately in a follow-up targeted test (details
below), so this report is one field observation plus honest negative
context, not a reliable repro.

## Observed

One-shot field observation (two agents running concurrently, each doing
`describe-ui` + `screenshot` + tap + typing against its own UDID):

```
target:   29CABBE0-D1E8-4A01-8AA5-55B3D6B88929   (iPhone 17 Pro)
expected: 402x874
returned: 1032x1376                              ← the co-booted iPad Pro 13" M5's geometry
```

The immediately following `describe-ui` call on the same UDID returned the
correct `402x874`, and every subsequent read on that UDID stayed correct.
The device→UDID mapping was independently re-confirmed via our own
device-status command at the time, so this was not a caller-side targeting
mistake — the wrong UDID was never requested.

Nothing about the returned tree flagged itself as wrong except the
dimensions: it was well-formed and internally consistent, just sized for a
different screen. A caller that trusted it without an independent sanity
check would have computed tap coordinates in a 1032x1376 space and
delivered them to a 402x874 device.

**Follow-up hammer test (targeted repro attempt):** three concurrent
per-device loops, 300 sequential `describe-ui` calls each (900 calls
total) against three co-booted devices, all with a demo app frontmost, on
an otherwise idle farm (no other load, no rotation, no other gesture
streams in flight). Result: **NOT-REPRODUCED — 0/900** wrong-device
frames, 0 other-dimension mismatches, 0 failed/empty calls, across all
three devices. This does not clear the original observation — a single
occurrence is not falsified by 900 clean iterations under a different
workload shape — but it means plain concurrent read-rate, by itself, was
not sufficient to reproduce it at this scale.

**Suspected trigger space we have not yet tested:** the original
occurrence happened during a heavier, longer-running session than the
hammer test — sustained tap/type/screenshot load interleaved with the
`describe-ui` calls (not just back-to-back reads), possible overlap with
app launch/terminate on one of the co-booted devices, and a farm that had
been up substantially longer. Any of those — additional load on the
describe path, a race with a launch/terminate transition, or longer
process uptime — is a plausible confound the current hammer test does not
cover.

## Repro steps

We do not have a reliable repro. What we ran, in case it's useful as a
starting point or to rule paths out:

1. Boot 2+ simulators in one `xcrun simctl` device set; note their UDIDs
   and expected portrait `WxH`.
2. Launch a frontmost app on each.
3. Run N (we used 300) sequential `describe-ui --udid <U> --device-set
   <set>` calls per device, one shell loop per device, all loops started
   concurrently and `wait`ed together.
4. After each call, compare the returned root frame's rounded width/height
   against that device's known expected size; log any mismatch.

This reproduced 0/900 times for us. The one field occurrence happened
under a heavier, longer-running interactive session rather than this
tight read loop — see "suspected trigger space" above.

## Suggested direction

- Audit for shared/global state in the `describe-ui` serving path that
  could be touched by a concurrent request for a different UDID (a cache
  keyed insufficiently on device identity would produce exactly this
  symptom: one stale/cross read, then correct again).
- Short-term / lower-cost mitigation: have `describe-ui` echo the UDID it
  actually served in its JSON response, so callers can assert
  `response.udid == requested.udid` instead of inferring correctness from
  dimensions — see the companion feature request,
  `02-describe-ui-echo-udid.md`.

## Impact

Low frequency (once observed, not reproduced across 900 targeted
attempts) but high severity if it recurs unguarded: a caller that trusts
the returned tree without a dimension check would compute coordinates in
the wrong device's space and act on them with a false "delivered"
acknowledgment (see `03-tap-ack-vs-effect.md`) — producing a confident,
wrong result rather than an obvious failure.
