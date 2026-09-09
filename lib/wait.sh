# wait.sh — poll the accessibility tree until an element appears. Sourced by
# bin/farm. Sourced, never executed: no shebang, no `set -euo pipefail`.
#
# Why this exists: any screenshot-regression harness that launches an app and
# then reads its UI needs to know when rendering has actually finished before
# it screenshots or taps. A hand-rolled fixed delay is a coin flip — the
# original bug report here was a fixed 2s wait against a readiness marker
# that took MORE than 2s to appear, so the check false-negatived on the very
# first use. Polling against a real signal (the accessibility tree actually
# containing the expected element) replaces the guess with an observation.
#
# --a11y-id names what it actually matches: describe-ui's `.identifier`
# field — UIKit's accessibilityIdentifier, a real opt-in field distinct from
# `.label`/`.value` (confirmed by dumping a live tree: e.g. Settings' rows
# carry stable identifiers like "com.apple.settings.accessibility" while
# `.label` carries the human-facing text "Accessibility"; lib/tap.sh's own
# tests already rely on this same field via `.identifier? == "BackButton"`).
# Matching on label or value instead — text a designer can reword any time —
# would make a "--a11y-id" flag a lie about what it actually keys on; this
# does not need that lie because the tree really does carry an identifier.
#
# snapshot() (lib/common.sh) already drops baguette's stderr, so
# describe-ui's own diagnostics can never corrupt the JSON on stdout — the
# exact footgun this project's docs warn about elsewhere. cmd_wait also
# CALLS now_s() (lib/common.sh, shared with lib/capture.sh) for sub-second
# wall-clock timestamps. That is a call-time dependency, not a source-order
# one: bash resolves a function name when it is invoked, not when the file
# defining the caller is sourced, and this module has no top-level code that
# runs during sourcing — so wherever now_s() ends up defined, cmd_wait finds
# it correctly regardless of where "wait" sits in bin/farm's sourcing loop
# relative to whichever module defines it. Worth knowing about as a
# cross-module call; not something the sourcing order needs to protect.
#
# Interval/timeout honesty: describe-ui's cost is NOT a fixed constant — it
# is tree-size dependent, and this project has measured it anywhere from
# ~0.4-0.5s (Settings' small tree) up to ~1.8-2.4s (a larger frontmost app
# tree) on the same machine. A caller who assumes one end of that range and
# picks --timeout/--interval accordingly can be wrong by 4-5x in either
# direction — the exact bug this command exists to prevent, just relocated
# from "wrong fixed delay" to "wrong assumed poll cost". So: --interval
# defaults to 0 (poll again immediately; whatever describe-ui costs on the
# screen actually being polled is already the natural cadence, and a default
# sleep on top of it would just be dead time dressed up as a knob — though at
# the cheap end of the measured range, --interval 0 is genuine back-to-back
# polling with no slack at all, not "close to" back-to-back the way it is at
# the expensive end). --interval exists precisely for a caller who knows
# their tree is cheap and wants to throttle it deliberately. --timeout is
# always wall-clock seconds, measured with now_s() (python3 time.time(), the
# only sub-second clock this codebase has access to on macOS), never "N
# attempts x nominal interval". A new poll is never STARTED once the
# deadline has passed, but an already-in-flight describe-ui call is allowed
# to finish rather than killed — killing it would need the same
# background-process/pgrep machinery lib/capture.sh's recorder needs, which
# is disproportionate for a call that completes on its own in well under a
# handful of seconds even at the expensive end of the measured range. So the
# worst-case overshoot past --timeout is bounded by one describe-ui round
# trip on whatever tree is being polled, not unbounded and not a multiple of
# attempts — a world away from the fixed-delay bug that motivated this
# command.
#
# Exit codes (house contract: 0 success, 1 negative-but-valid, 2
# refused/untrustworthy, 3 tool failure):
#   0 — a matching element appeared before the deadline.
#   1 — the deadline passed and describe-ui gave at least one well-formed
#       answer along the way that simply never matched. This is a VALID
#       negative result, not a tool failure: the tool worked, and the
#       element genuinely was not there when time ran out. A harness using
#       this to gate a screenshot should treat this as "the screen never
#       reached the expected state", not as "this command is broken".
#   3 — either describe-ui itself failed (nonzero exit — a real
#       infrastructure problem: bad UDID, baguette crashed, device gone) or,
#       across the ENTIRE wait, describe-ui never once returned a usable
#       (parseable, non-empty) tree. Bucketing "never got a trustworthy
#       answer even once" under 3 rather than silently reporting a 1 matters
#       because a caller debugging a false negative needs to know "the
#       element never appeared" and "I could never even ask" are different
#       problems with different fixes. There is no exit-2 case here: nothing
#       this command does produces a geometry-sanity-style ambiguous result
#       the way `farm tap`'s screenshot verify can.
#
# Where this lives: not lib/tap.sh (that's about delivering and verifying a
# tap gesture), not lib/app.sh (app lifecycle: install/launch/terminate), not
# lib/capture.sh (recording). This is its own concern — "block until a
# condition holds" — sharing only the describe-ui snapshot/project plumbing
# those modules already share via lib/common.sh, so a new module is cleaner
# than bolting an unrelated verb onto an existing one.

cmd_wait() {
  [ $# -ge 1 ] || { echo "usage: farm wait <target> --a11y-id <id> [--timeout <seconds>] [--interval <seconds>]" >&2; exit 1; }
  local target="$1"; shift
  local a11y_id="" timeout="10" interval="0"

  while [ $# -gt 0 ]; do
    case "$1" in
      --a11y-id)
        [ $# -ge 2 ] || { echo "farm: --a11y-id needs a value" >&2; exit 1; }
        a11y_id="$2"; shift 2 ;;
      --timeout)
        [ $# -ge 2 ] || { echo "farm: --timeout needs a value" >&2; exit 1; }
        # Validate BEFORE any arithmetic ever touches this value: arithmetic
        # expansion on a non-numeric value discards the entire enclosing
        # command under bash 3.2, so a trailing `|| exit` would never even
        # run — this is a house-documented shipped-bug family, and this
        # command does time arithmetic in a loop, so it applies directly.
        # 0 is accepted deliberately: it means "check once, immediately,
        # and don't wait" — a legitimate degenerate case (a caller certain
        # the element is either already there or never coming), not an
        # error. The message says what the code actually enforces
        # (non-negative), not a stricter rule it doesn't.
        [[ "$2" =~ ^[0-9]+(\.[0-9]+)?$ ]] \
          || { echo "farm: --timeout must be a non-negative number of seconds (got '$2')" >&2; exit 1; }
        timeout="$2"; shift 2 ;;
      --interval)
        [ $# -ge 2 ] || { echo "farm: --interval needs a value" >&2; exit 1; }
        [[ "$2" =~ ^[0-9]+(\.[0-9]+)?$ ]] \
          || { echo "farm: --interval must be a non-negative number of seconds (got '$2')" >&2; exit 1; }
        interval="$2"; shift 2 ;;
      *) echo "farm: unknown wait option '$1'" >&2; exit 1 ;;
    esac
  done

  [ -n "$a11y_id" ] || { echo "farm: wait requires --a11y-id <id>" >&2; exit 1; }

  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local udid; udid=$(resolve_or_die "$inst")

  local start; start=$(now_s) || true
  [[ "$start" =~ ^[0-9]+(\.[0-9]+)?$ ]] \
    || { echo "farm: could not read start time (python3 unavailable?)" >&2; exit 3; }

  local attempts=0 any_success=0 elapsed="0.000"
  while :; do
    attempts=$((attempts + 1))

    local snap="" ok=0
    snap=$(snapshot "$udid") && ok=1 || ok=0

    # Elapsed time is measured right after the describe-ui call returns —
    # BEFORE deciding found/not-found — so a match on the very first attempt
    # still reports the real wall-clock cost of that attempt (~1.8s), not a
    # stale "0.000s" left over from the loop's initial value.
    local now; now=$(now_s) || true
    [[ "$now" =~ ^[0-9]+(\.[0-9]+)?$ ]] \
      || { echo "farm: could not read time (python3 unavailable?)" >&2; exit 3; }
    elapsed=$(python3 -c "print(f'{$now - $start:.3f}')") || true
    [[ "$elapsed" =~ ^[0-9]+\.[0-9]+$ ]] \
      || { echo "farm: could not compute elapsed time" >&2; exit 3; }

    if [ "$ok" -eq 1 ] && [ -n "$snap" ]; then
      local hit="" jqok=0
      hit=$(printf '%s' "$snap" | jq -r --arg id "$a11y_id" \
        '[.. | objects | select(has("role")) | select(.identifier == $id)] | length') && jqok=1 || jqok=0
      if [ "$jqok" -eq 1 ] && [[ "$hit" =~ ^[0-9]+$ ]]; then
        any_success=1
        if [ "$hit" -gt 0 ]; then
          echo "farm: found element with a11y-id '$a11y_id' on ${inst} after ${elapsed}s ($attempts attempt(s))" >&2
          exit 0
        fi
      fi
    fi

    # Never START another poll once the deadline has passed. (An
    # already-in-flight describe-ui call is never killed mid-flight — see
    # the module comment above for why that bound is accepted rather than
    # chased with background-process machinery.)
    if python3 -c "import sys; sys.exit(0 if $elapsed >= $timeout else 1)"; then
      break
    fi

    local remaining="0.000" sleep_for="0.000"
    remaining=$(python3 -c "print(f'{max(0.0, $timeout - $elapsed):.3f}')") || true
    [[ "$remaining" =~ ^[0-9]+\.[0-9]+$ ]] || remaining="0.000"
    sleep_for=$(python3 -c "print(f'{min($interval, $remaining):.3f}')") || true
    [[ "$sleep_for" =~ ^[0-9]+\.[0-9]+$ ]] || sleep_for="0.000"
    if python3 -c "import sys; sys.exit(0 if $sleep_for > 0 else 1)"; then
      sleep "$sleep_for"
    fi
  done

  if [ "$any_success" -eq 1 ]; then
    echo "farm: timed out after ${elapsed}s waiting for a11y-id '$a11y_id' on $inst (--timeout ${timeout}s, --interval ${interval}s, $attempts attempt(s))" >&2
    exit 1
  else
    echo "farm: describe-ui never returned a usable accessibility tree for $inst within ${elapsed}s ($attempts attempt(s)) — cannot confirm whether '$a11y_id' ever appeared" >&2
    exit 3
  fi
}
