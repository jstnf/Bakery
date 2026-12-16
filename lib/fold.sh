# fold.sh — fold state of a foldable role (the iPhone Duo). Sourced by bin/farm.
#
# Three states, each a lit panel plus a UI orientation (see the geometry table
# above reference_points_for in lib/common.sh):
#   closed  folded: the outer panel (466x678pt) is lit, UI portrait
#   open    unfolded in the natural posture: inner panel, UI landscape-left
#   tall    unfolded, held tall: inner panel, UI upright (669x951pt window)
#
# Driven by baguette >= 0.6: `hinge --pose` moves the hinge, `orientation`
# turns the device. On the unfolded Duo baguette's orientation names are one
# step off from the UI's (measured 2026-12-16, baguette 0.6.0, iOS 27.2):
#   orientation portrait            → UI landscape-left  (natural posture)
#   orientation landscape-right     → UI portrait        (held tall)
#   orientation portrait-upside-down→ UI landscape-right
#   orientation landscape-left      → UI portrait-upside-down
# so `tall` asks for landscape-right. Folded, portrait is portrait.

require_foldable() {   # $1 = instance
  is_foldable "$(role_of "$1")" \
    || { echo "farm: '$1' is not a foldable role (foldable: duo)" >&2; exit 1; }
}

posture_json() {   # $1 = instance, $2 = udid → JSON on stdout; 3 if no tree
  local tree; tree=$(snapshot "$2") || true
  [ -n "$tree" ] || { echo "farm: describe-ui returned nothing for $1" >&2; return 3; }
  local p; p=$(printf '%s' "$tree" | posture_of) || return 3
  local angle
  angle=$(baguette hinge --udid "$2" --device-set "$FARM_SET" 2>/dev/null | jq -r '.angleDegrees // empty' 2>/dev/null) || angle=""
  local role; role=$(role_of "$1")
  printf '%s' "$tree" | jq -c --arg inst "$1" --arg p "$p" --arg a "$angle" \
    --arg pts "$(reference_points_for "$role" "$p" 2>/dev/null || true)" \
    --arg px "$(reference_pixels_for "$role" "$p" 2>/dev/null || true)" \
    '{instance:$inst, posture:$p,
      litPanel:(.screen.target.litPanel // null),
      orientation:(.screen.orientation // null),
      hingeDegrees:(if $a=="" then null else ($a|tonumber) end),
      points:(if $pts=="" then null else $pts end),
      pixels:(if $px=="" then null else $px end)}'
}

cmd_posture() {
  [ $# -eq 1 ] || { echo "usage: farm posture <target>" >&2; exit 1; }
  local inst; inst=$(instance_of "$1")
  require_instance "$inst"; require_foldable "$inst"
  local u; u=$(resolve_or_die "$inst")
  posture_json "$inst" "$u" || exit 3
}

cmd_fold() {
  [ $# -ge 2 ] || { echo "usage: farm fold <target> closed|open|tall [--timeout s]" >&2; exit 1; }
  local inst; inst=$(instance_of "$1")
  local want="$2"; shift 2
  local timeout=15
  while [ $# -gt 0 ]; do
    case "$1" in
      --timeout)
        [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] \
          || { echo "farm: --timeout must be whole seconds" >&2; exit 1; }
        timeout="$2"; shift 2 ;;
      *) echo "farm: unknown fold option '$1'" >&2; exit 1 ;;
    esac
  done
  case "$want" in closed|open|tall) ;;
    *) echo "farm: fold state must be closed, open or tall (got '$want')" >&2; exit 1 ;; esac
  require_instance "$inst"; require_foldable "$inst"
  local u; u=$(resolve_or_die "$inst")
  local bg=(--udid "$u" --device-set "$FARM_SET")

  # Orientation is set while the target panel is lit, except for closed,
  # where the inner panel is put back to its natural posture before folding
  # so the next unfold doesn't come up rotated.
  case "$want" in
    closed)
      baguette orientation "${bg[@]}" portrait >/dev/null 2>&1 || true
      baguette hinge "${bg[@]}" --pose closed >/dev/null \
        || { echo "farm: baguette hinge failed (needs baguette >= 0.6)" >&2; exit 3; } ;;
    open|tall)
      baguette hinge "${bg[@]}" --pose open >/dev/null \
        || { echo "farm: baguette hinge failed (needs baguette >= 0.6)" >&2; exit 3; }
      local o=portrait; [ "$want" = tall ] && o=landscape-right
      baguette orientation "${bg[@]}" "$o" >/dev/null 2>&1 \
        || { echo "farm: baguette orientation failed" >&2; exit 3; } ;;
  esac

  # Done when describe-ui reports the requested state — the hinge ack alone
  # says the sweep was sent, not that SpringBoard swapped panels.
  local t0 now js p=""
  t0=$(now_s)
  while :; do
    if js=$(posture_json "$inst" "$u" 2>/dev/null); then
      p=$(printf '%s' "$js" | jq -r .posture)
      if [ "$p" = "$want" ]; then printf '%s\n' "$js"; exit 0; fi
    fi
    now=$(now_s)
    if python3 -c "import sys; sys.exit(0 if $now - $t0 >= $timeout else 1)"; then
      echo "farm: $inst did not reach '$want' within ${timeout}s (last seen: ${p:-unreadable})" >&2
      [ -n "${js:-}" ] && printf '%s\n' "$js"
      exit 1
    fi
    sleep 0.5
  done
}
