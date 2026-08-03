# Feature request: include the served device's UDID in `describe-ui`'s JSON root

**Against:** baguette 0.1.85 (brew), macOS 26.5.2, Xcode 26.5 / iOS 26.5 runtime

## Summary

`describe-ui` is invoked with a target UDID (`--udid <U> --device-set
<set>`), but its JSON response does not, as far as our usage has shown,
identify which device actually produced the tree. We'd like the response
to echo the served UDID at the root so callers can assert
`response.udid == requested_udid` directly, instead of inferring
correctness indirectly from the root frame's dimensions.

## Observed

This is a feature request, not a bug report, but it is motivated by a
real gap: see `01-describe-ui-cross-device-geometry.md`, where a
`describe-ui` call targeting one UDID returned another co-booted device's
geometry exactly once under concurrency. The only reason that was caught
was a caller-side check comparing the returned frame's dimensions against
the target device's known expected size — a heuristic that only works
because our test devices happen to have distinct screen sizes, and even
then only catches *size* differences, not, say, two devices that happen
to share dimensions.

## Repro steps

Not applicable — this is a request for new response content, not a repro
of broken behavior.

## Suggested direction

Add a field (e.g. `udid` or `device`) to the root of `describe-ui`'s JSON
output, populated with the UDID of the device the call actually queried.
This lets callers assert device identity directly and closes the "silent
wrong-device" window without relying on dimension heuristics, which are
device-set-specific and easy to get wrong or skip.

## Impact

Low implementation cost relative to value: this is metadata the server
already knows (it received the `--udid` argument and dispatched
accordingly), so echoing it back should not require new state, only
including it in the response. It would let any caller close the class of
bug described in `01-describe-ui-cross-device-geometry.md` with a direct
assertion instead of an indirect, device-set-specific heuristic.
