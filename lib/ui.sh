# ui.sh — per-device accessibility and appearance settings. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail`.

# simctl ui on Xcode 26.5 handles appearance / content_size / increase_contrast
# but has NO Reduce Motion option. RM goes through the preference plus the
# darwin notification UIKit listens on; verified to propagate LIVE to a
# foregrounded app (docs/findings/2026-08-24-farm-latency-and-clone.md).
RM_DOMAIN="com.apple.Accessibility"
RM_KEY="ReduceMotionEnabled"
RM_NOTIFY="com.apple.Accessibility.ReduceMotionEnabledChanged"

ui_reduce_motion_set() {   # $1 = udid, $2 = true|false
  simctl spawn "$1" defaults write "$RM_DOMAIN" "$RM_KEY" -bool "$2" 2>/dev/null || return 1
  simctl spawn "$1" notifyutil -p "$RM_NOTIFY" >/dev/null 2>&1 || return 1
  return 0
}

ui_read() {   # $1 = udid → JSON on stdout
  local app cs ic rm
  # Every read below is `X=$(cmd | tr ...) || true`. Under bin/farm's
  # `set -euo pipefail`, a bare unguarded assignment-from-pipeline is exactly
  # what set -e kills on sight: pipefail makes the whole pipe's exit status
  # the failing command's status (e.g. `defaults read` exits 1 when the key
  # was never written, or `simctl ui` exits nonzero mid-boot or on an
  # unsupported platform), and since the statement isn't inside any
  # if/&&/|| it aborts ui_read immediately with NO output — worse than a
  # wrong value, because a caller can't tell a dead read from a real one.
  # `|| true` neutralizes the abort; emptiness (never a value simctl or
  # `defaults read` produces on success) is then the failure signal, which
  # we report as "unknown" below rather than letting it decay into a
  # plausible-looking default.
  app=$(simctl ui "$1" appearance 2>/dev/null | tr -d '\n') || true
  cs=$(simctl ui "$1" content_size 2>/dev/null | tr -d '\n') || true
  ic=$(simctl ui "$1" increase_contrast 2>/dev/null | tr -d '\n') || true
  rm=$(simctl spawn "$1" defaults read "$RM_DOMAIN" "$RM_KEY" 2>/dev/null | tr -d '\n') || true
  [ -n "$app" ] || app="unknown"
  [ -n "$cs" ]  || cs="unknown"
  [ -n "$ic" ]  || ic="unknown"
  jq -nc --arg a "$app" --arg c "$cs" --arg i "$ic" --arg r "$rm" \
    '{appearance:$a, content_size:$c, increase_contrast:$i,
      reduce_motion:(if $r == "1" then "on" elif $r == "0" then "off" else "unknown" end)}'
}

cmd_ui() {
  [ $# -ge 1 ] || { echo "usage: farm ui <target> [--appearance light|dark] [--content-size <size>] [--reduce-motion on|off] [--increase-contrast on|off]" >&2; exit 1; }
  local target="$1"; shift
  local appearance="" content_size="" reduce_motion="" increase_contrast=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --appearance)
        [ $# -ge 2 ] || { echo "farm: --appearance needs a value" >&2; exit 1; }
        case "$2" in light|dark) appearance="$2" ;;
          *) echo "farm: appearance must be light or dark (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
      --content-size)
        [ $# -ge 2 ] || { echo "farm: --content-size needs a value" >&2; exit 1; }
        # Validated client-side against the documented enum (`xcrun simctl ui
        # <udid> content_size` --help text) because simctl will NOT catch a
        # bad value for us: `simctl ui <udid> content_size <garbage>` prints
        # "Invalid argument" but exits 0 and leaves the setting unchanged —
        # an exit-code-driven check (see the post-call guard below) cannot
        # detect that, so a typo here would otherwise silently no-op and an
        # agent measuring "no layout change" would report a false result
        # against the app under test. Exact-match case, not a bracket range
        # — bracket ranges are locale-collated on this machine.
        # `increment`/`decrement` are also valid per --help: they step the
        # size by one increment without the caller needing to know the
        # current value — not desired_size literals, so listed separately.
        case "$2" in
          increment|decrement|\
          extra-small|small|medium|large|extra-large|extra-extra-large|extra-extra-extra-large|\
          accessibility-medium|accessibility-large|accessibility-extra-large|\
          accessibility-extra-extra-large|accessibility-extra-extra-extra-large)
            content_size="$2" ;;
          *) echo "farm: content-size must be increment, decrement, or one of extra-small, small, medium, large, extra-large, extra-extra-large, extra-extra-extra-large, accessibility-medium, accessibility-large, accessibility-extra-large, accessibility-extra-extra-large, accessibility-extra-extra-extra-large (got '$2')" >&2; exit 1 ;;
        esac
        shift 2 ;;
      --reduce-motion)
        [ $# -ge 2 ] || { echo "farm: --reduce-motion needs a value" >&2; exit 1; }
        case "$2" in on|off) reduce_motion="$2" ;;
          *) echo "farm: reduce-motion must be on or off (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
      --increase-contrast)
        [ $# -ge 2 ] || { echo "farm: --increase-contrast needs a value" >&2; exit 1; }
        case "$2" in on|off) increase_contrast="$2" ;;
          *) echo "farm: increase-contrast must be on or off (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
      *) echo "farm: unknown ui option '$1'" >&2; exit 1 ;;
    esac
  done

  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local u; u=$(resolve_or_die "$inst")

  [ -n "$appearance" ] && simctl ui "$u" appearance "$appearance"
  [ -n "$content_size" ] && { simctl ui "$u" content_size "$content_size" \
    || { echo "farm: simctl rejected content size '$content_size' — run 'xcrun simctl ui' for the valid list" >&2; exit 1; }; }
  [ -n "$increase_contrast" ] && {
    if [ "$increase_contrast" = "on" ]; then simctl ui "$u" increase_contrast enabled
    else simctl ui "$u" increase_contrast disabled; fi; }
  [ -n "$reduce_motion" ] && {
    if [ "$reduce_motion" = "on" ]; then ui_reduce_motion_set "$u" true
    else ui_reduce_motion_set "$u" false; fi \
      || { echo "farm: could not set reduce-motion on $inst" >&2; exit 1; }; }

  ui_read "$u"
}

cmd_reset_ui() {
  [ $# -ge 1 ] || { echo "usage: farm reset-ui <target> [--terminate <bundle-id>]" >&2; exit 1; }
  local target="$1"; shift
  local bundle=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --terminate)
        [ $# -ge 2 ] || { echo "farm: --terminate needs a bundle id" >&2; exit 1; }
        bundle="$2"; shift 2 ;;
      *) echo "farm: unknown reset-ui option '$1'" >&2; exit 1 ;;
    esac
  done

  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local u; u=$(resolve_or_die "$inst")

  simctl ui "$u" appearance light
  simctl ui "$u" content_size large
  simctl ui "$u" increase_contrast disabled
  ui_reduce_motion_set "$u" false || echo "farm: warning — could not clear reduce-motion on $inst" >&2
  [ -n "$bundle" ] && simctl terminate "$u" "$bundle" 2>/dev/null
  echo "reset-ui: $inst restored to light / large / contrast off / motion on${bundle:+, $bundle terminated}" >&2
  ui_read "$u"
}
