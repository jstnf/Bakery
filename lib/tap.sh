# tap.sh — verified tap command (a11y-diff gated). Sourced by bin/farm.

crop_below_band() {   # $1 = in.jpg, $2 = out.jpg, $3 = band height in PIXELS
  local w h
  w=$(sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth:/{print $2}')
  h=$(sips -g pixelHeight "$1" 2>/dev/null | awk '/pixelHeight:/{print $2}')
  [ -n "$w" ] && [ -n "$h" ] || return 1
  sips -c $((h - $3)) "$w" --cropOffset "$3" 0 "$1" --out "$2" >/dev/null 2>&1
}

cmd_tap() {
  [ $# -ge 3 ] || { echo "usage: farm tap <role|instance|full-name|udid> <x> <y> [--verify a11y|screenshot|none] [--retries N] [--duration s]" >&2; exit 1; }
  local target="$1" x="$2" y="$3"; shift 3
  local retries=2 duration="" verify=a11y
  while [ $# -gt 0 ]; do
    case "$1" in
      --retries)  retries="$2"; shift 2 ;;
      --duration) duration="$2"; shift 2 ;;
      --verify)
        [ $# -ge 2 ] || { echo "farm: --verify needs a mode" >&2; exit 1; }
        case "$2" in a11y|screenshot|none) verify="$2" ;;
          *) echo "farm: verify must be a11y, screenshot, or none (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
      *) echo "farm: unknown tap option '$1'" >&2; exit 1 ;;
    esac
  done

  local udid inst="" role="" ref=""
  if [[ "$target" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]]; then
    udid="$target"   # raw UDID: no geometry gate (role unknown)
  else
    inst=$(instance_of "$target")
    require_instance "$inst"
    role=$(role_of "$inst")
    ref=$(reference_points_for "$role")
    udid=$(resolve_or_die "$inst")
  fi

  if [ "$verify" = "none" ]; then
    # No gate and no comparison: only 0 (delivered) or 3 (tool failure).
    local tapargs=(--udid "$udid" --device-set "$FARM_SET" --x "$x" --y "$y")
    if [ -n "$ref" ]; then
      tapargs+=(--width "${ref%x*}" --height "${ref#*x}")
    else
      echo "farm: --verify none with a raw UDID cannot know the coordinate space — pass a role" >&2
      exit 1
    fi
    [ -n "$duration" ] && tapargs+=(--duration "$duration")
    baguette tap "${tapargs[@]}" >/dev/null 2>&1 \
      || { echo "farm: baguette tap failed" >&2; exit 3; }
    echo "farm: tap delivered at ($x,$y) on $inst — NOT verified (--verify none)" >&2
    exit 0
  fi

  if [ "$verify" = "screenshot" ]; then
    [ -n "$role" ] || { echo "farm: --verify screenshot needs a role, not a raw UDID (no pixel reference)" >&2; exit 3; }
    local pxref band
    pxref=$(reference_pixels_for "$role")
    band=$(status_band_for "$role")

    local w; w=$(mktemp -d -t farmtapshot)
    trap 'rm -rf "$w"' EXIT

    baguette screenshot --udid "$udid" --device-set "$FARM_SET" --scale 1 -o "$w/pre.jpg" 2>/dev/null \
      || { echo "farm: screenshot failed pre-tap" >&2; exit 3; }
    local predims
    predims=$(sips -g pixelWidth -g pixelHeight "$w/pre.jpg" 2>/dev/null \
      | awk '/pixelWidth:/{ww=$2} /pixelHeight:/{hh=$2} END{print ww "x" hh}')
    if [ "$predims" != "$pxref" ]; then
      echo "farm: geometry sanity FAILED for $role: screenshot $predims, expected $pxref — refusing to tap" >&2
      exit 2
    fi
    # Band is in points; the screenshot is native pixels. Derive the scale from
    # the reference tables rather than hardcoding 2x/3x per role.
    local ptref; ptref=$(reference_points_for "$role")
    local dev_scale=$(( ${pxref%x*} / ${ptref%x*} ))
    local band_px=$(( band * dev_scale ))
    crop_below_band "$w/pre.jpg" "$w/pre-crop.jpg" "$band_px" \
      || { echo "farm: sips crop failed" >&2; exit 3; }

    local attempt=0
    while :; do
      attempt=$((attempt + 1))
      local tapargs=(--udid "$udid" --device-set "$FARM_SET" --x "$x" --y "$y" \
                     --width "${ptref%x*}" --height "${ptref#*x}")
      [ -n "$duration" ] && tapargs+=(--duration "$duration")
      baguette tap "${tapargs[@]}" >/dev/null 2>&1 \
        || { echo "farm: baguette tap failed (attempt $attempt)" >&2; exit 3; }
      sleep 0.4
      baguette screenshot --udid "$udid" --device-set "$FARM_SET" --scale 1 -o "$w/post.jpg" 2>/dev/null \
        || { echo "farm: screenshot failed post-tap" >&2; exit 3; }
      crop_below_band "$w/post.jpg" "$w/post-crop.jpg" "$band_px" \
        || { echo "farm: sips crop failed post-tap" >&2; exit 3; }
      if [ "$(md5 -q "$w/pre-crop.jpg")" != "$(md5 -q "$w/post-crop.jpg")" ]; then
        echo "farm: pixels changed below the status bar after $attempt tap(s) at ($x,$y) on $inst" >&2
        exit 0
      fi
      [ "$attempt" -gt "$retries" ] && break
    done
    echo "farm: no pixel change after $attempt taps at ($x,$y) on $inst" >&2
    exit 1
  fi

  local w; w=$(mktemp -d -t farmtap)
  trap 'rm -rf "$w"' EXIT

  snapshot() { baguette describe-ui --udid "$udid" --device-set "$FARM_SET" 2>/dev/null; }
  # Status-bar clock labels tick once a minute and would register as a spurious
  # a11y "change" (observed live); exclude clock-pattern labels from the diff.
  project()  { jq -S '[.. | objects | select(has("role")) |
                       select(((.label // "") | test("^[0-9]{1,2}:[0-9]{2}([\\s  ]?[AP]M)?$")) | not) |
                       {role, label, value,
                        frame: {x: (.frame.x|round), y: (.frame.y|round),
                                w: (.frame.width|round), h: (.frame.height|round)}}]'; }
  dims() { jq -r '"\(.frame.width|round)x\(.frame.height|round)"'; }

  # Exit 3 = the tool itself failed (describe-ui / jq / baguette tap) — kept
  # distinct so child exit codes can never masquerade as 0/1/2 verdicts.
  local pre
  pre=$(snapshot) || { echo "farm: describe-ui failed for ${inst:-$udid}" >&2; exit 3; }
  [ -n "$pre" ] || { echo "farm: describe-ui returned nothing for $udid" >&2; exit 3; }
  local predims
  predims=$(printf '%s' "$pre" | dims) || { echo "farm: could not parse describe-ui root frame" >&2; exit 3; }
  if [ -n "$ref" ] && [ "$predims" != "$ref" ]; then
    echo "farm: geometry sanity FAILED for $role: root $predims, expected $ref — refusing to tap" >&2
    exit 2
  fi
  local rootw="${predims%x*}" rooth="${predims#*x}"
  printf '%s' "$pre" | project > "$w/pre.json"

  local attempt=0 post postdims
  while :; do
    attempt=$((attempt + 1))
    local tapargs=(--udid "$udid" --device-set "$FARM_SET" --x "$x" --y "$y" --width "$rootw" --height "$rooth")
    [ -n "$duration" ] && tapargs+=(--duration "$duration")
    baguette tap "${tapargs[@]}" >/dev/null 2>&1 \
      || { echo "farm: baguette tap failed (attempt $attempt)" >&2; exit 3; }
    sleep 0.4
    post=$(snapshot) || { echo "farm: describe-ui failed post-tap" >&2; exit 3; }
    [ -n "$post" ] || { echo "farm: describe-ui returned nothing post-tap" >&2; exit 3; }
    postdims=$(printf '%s' "$post" | dims) || { echo "farm: could not parse post-tap root frame" >&2; exit 3; }
    if [ "$postdims" != "$predims" ]; then
      echo "farm: geometry changed mid-verify ($predims -> $postdims) — verification untrustworthy" >&2
      exit 2
    fi
    printf '%s' "$post" | project > "$w/post.json"
    if ! diff "$w/pre.json" "$w/post.json" > "$w/diff.txt"; then
      grep -E '^[<>]' "$w/diff.txt" | head -60
      exit 0
    fi
    [ "$attempt" -gt "$retries" ] && break
  done
  echo "farm: no observable a11y change after $attempt taps at ($x,$y) on ${inst:-$udid}" >&2
  exit 1
}
