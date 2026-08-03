# Taps ack `{"ok":true}` yet intermittently have no effect

**Against:** baguette 0.1.85 (brew), macOS 26.5.2, Xcode 26.5 / iOS 26.5 runtime

## Summary

A tap delivered to a verified-correct coordinate on a plain `List` button
intermittently produces **no observable effect at all**, while the CLI
still returns a success acknowledgment (`{"ok":true}`). Retrying the same
tap at the same coordinates, in the same session, succeeds. The
acknowledgment currently means "the gesture was delivered", not "the
gesture had an effect", and that distinction isn't called out anywhere we
found in the docs.

## Observed

Observed independently on two simulators in the same farm session —
`iPhone 16e` and `iPad Pro 13" M5` — each time on a plain `List` row
button: a tap at a coordinate independently verified correct (the same
coordinate that worked moments before or after) produced no visible or
accessibility-tree change, with the CLI still reporting delivery success.
A retry at the identical coordinates, still within the same session,
succeeded and produced the expected change.

(We initially also attributed a second, unrelated symptom — taps on a
toast notification doing nothing — to this same class of harness issue.
On closer investigation with physical-device testing, that case turned
out to be a genuine hit-testing bug in the app under test, not a dropped
tap, so we are not citing it here.)

## Repro steps

We do not have a deterministic repro — this is intermittent. The shape
that reproduced it for us:

1. Compute a tap target's coordinates from a `describe-ui` tree (a plain
   `List` row/button).
2. Tap once via the CLI; observe the JSON ack.
3. Check for the expected effect (accessibility-tree change and/or
   screenshot diff).
4. On the occasions where no effect appeared despite `{"ok":true}`, retry
   the identical tap at the identical coordinates in the same session; it
   succeeded every time we hit this.

Because it's intermittent, we ended up building a local wrapper around
tap calls that snapshots the accessibility tree before and after each
tap, retries once on no observed change, and reports the diff — effectively
working around the gap at the call-site rather than depending on the raw
ack. That it was worth building says something about how often the gap
showed up in practice.

## Suggested direction

- A retry-until-effect option at the tool level (e.g. `--retries N`) would
  cover the common case cheaply.
- Better: an explicit "effect-aware" tap mode — snapshot, tap, re-snapshot,
  and report whether anything actually changed — turning "delivered" into
  "had an effect" as a first-class result, rather than leaving every
  caller to build that loop themselves.
- At minimum, document the ack's actual semantics prominently: `{"ok":true}`
  means the gesture was delivered to the device, not that it had any
  effect on the app.

## Impact

This is more than an ergonomics nuisance in any workflow where the
*expected* result of a gesture is that nothing visibly changes (a
passthrough tap, an opt-out control, a sub-threshold swipe that should
spring back). In those cases a dropped tap is indistinguishable from a
correct no-op, and the harness will hand back a passing result that
wasn't actually earned. Working around this currently requires proving
the same coordinates *do* something in a case where they should, before
trusting a "nothing happened" result — real effort spent validating the
harness instead of the product under test.
