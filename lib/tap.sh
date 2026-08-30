# tap.sh — verified tap command (a11y-diff gated). Sourced by bin/farm.

# Crops OUT the status-bar band (top) before the md5 compare, so the clock
# tick doesn't read as a false "pixels changed". (A bottom home-indicator
# band used to be cropped here too — removed; see the null-result comment
# above home_band_px_for's old spot in lib/common.sh. Any other transient
# chrome, home indicator included, is now caught by cmd_tap's post-tap
# persistence gate instead of a geometric mask.)
crop_bands() {   # $1 = in.jpg, $2 = out.jpg, $3 = top band PIXELS
  local w h
  w=$(sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth:/{print $2}')
  h=$(sips -g pixelHeight "$1" 2>/dev/null | awk '/pixelHeight:/{print $2}')
  # A truncated JPEG (e.g. a watchdog kill mid-capture) makes sips print
  # "<nil>" and still exit 0 — a bare -n check lets that through, and
  # $((h - $3)) on a non-numeric h is an arithmetic-expansion error that
  # discards this entire enclosing command under bash 3.2, silently
  # abandoning the caller with no verdict printed. Require digits.
  [[ "$w" =~ ^[0-9]+$ ]] && [[ "$h" =~ ^[0-9]+$ ]] || return 1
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
      # Usage error, not a verdict: exit 1 means "no observable effect", and
      # we never attempted a tap. Same shape of refusal as the screenshot
      # path's raw-UDID rejection below, which already uses 3.
      echo "farm: --verify none with a raw UDID cannot know the coordinate space — pass a role" >&2
      exit 3
    fi
    [ -n "$duration" ] && tapargs+=(--duration "$duration")
    baguette tap "${tapargs[@]}" >/dev/null 2>&1 \
      || { echo "farm: baguette tap failed" >&2; exit 3; }
    echo "farm: tap delivered at ($x,$y) on $inst — NOT verified (--verify none)" >&2
    exit 0
  fi

  if [ "$verify" = "screenshot" ]; then
    [ -n "$role" ] || { echo "farm: --verify screenshot needs a role, not a raw UDID (no pixel reference)" >&2; exit 3; }

    # Refuse the leading-edge gesture zone outright, before any capture.
    # iOS's screen-edge interactive-pop gesture recognizer arms on ANY touch
    # within its leading strip and transiently animates nav-bar chrome (the
    # centre title fading, a ~32x40px back-button highlight) in response —
    # with no completed gesture required and no measured upper bound on how
    # long the transient lasts (one diagnosed case still differed from
    # baseline at 1.3s after matching at 0.4s). No screenshot diff taken
    # through that can be trusted, so this mode refuses rather than risk a
    # false exit 0 — the persistence gate below cut this from ~4% to ~1-in-15
    # but cannot eliminate it, and exit 0 unchecked is this tool's worst
    # failure mode. 44 is UIKit's documented screen-edge-pan gesture width in
    # POINTS (the tap coordinate space, not native pixels), corroborated by
    # the observed trigger at x=5pt in the 2026-08-25 diagnosis. Widening or
    # shrinking it requires reproducing first.
    #
    # $x must be validated as numeric before this comparison: arithmetic or
    # `[ -le ]` on a non-numeric value is one of this project's eight shipped
    # set -e/set -u/expansion bugs — `[ "$x" -le 44 ]` on a non-numeric $x
    # prints a stderr error and evaluates FALSE (not a set -e abort), which
    # would silently let a malformed x sail past this gate.
    [[ "$x" =~ ^-?[0-9]+$ ]] || { echo "farm: tap x must be an integer, got '$x'" >&2; exit 3; }
    if [ "$x" -le 44 ]; then
      echo "farm: --verify screenshot cannot trust a pixel comparison within 44pt of the leading edge (x=$x) — a system edge-gesture recognizer animates nav-bar chrome in response to any touch there; use --verify a11y or --verify none instead" >&2
      exit 3
    fi

    local pxref status_band_pt
    pxref=$(reference_pixels_for "$role")
    status_band_pt=$(status_band_pt_for "$role")

    local w; w=$(mktemp -d -t farmtapshot)
    trap 'rm -rf "$w"' EXIT

    # status_band_pt is in points; the screenshot is native pixels. Derive the
    # scale from the reference tables rather than hardcoding 2x/3x per role.
    # Computed before any capture: doesn't depend on one.
    local ptref; ptref=$(reference_points_for "$role")
    local dev_scale=$(( ${pxref%x*} / ${ptref%x*} ))
    local status_band_px=$(( status_band_pt * dev_scale ))

    # Quiescence gate: a pre-capture taken while a PREVIOUS action is still
    # animating (someone else's tap, or our own caller's last call) yields a
    # false exit 0 once we tap and re-capture — observed directly in this
    # harness (a just-finished navigation's large-title layout still
    # settling a beat after its own "done" capture). Require two consecutive
    # captures, ~300ms apart, to crop to identical bytes before trusting
    # either as the idle baseline. Bounded: a screen that never settles means
    # we cannot stand behind any verdict this mode would produce, so that's
    # exit 3 (tool failure), not a guess.
    local predims quiesce_attempt=0 prev_crop_md5=""
    while :; do
      quiesce_attempt=$((quiesce_attempt + 1))
      baguette screenshot --udid "$udid" --device-set "$FARM_SET" --scale 1 -o "$w/pre.jpg" 2>/dev/null \
        || { echo "farm: screenshot failed pre-tap (quiescence attempt $quiesce_attempt)" >&2; exit 3; }
      predims=$(sips -g pixelWidth -g pixelHeight "$w/pre.jpg" 2>/dev/null \
        | awk '/pixelWidth:/{ww=$2} /pixelHeight:/{hh=$2} END{print ww "x" hh}')
      [[ "$predims" =~ ^[0-9]+x[0-9]+$ ]] \
        || { echo "farm: could not read pre-tap screenshot dimensions (quiescence attempt $quiesce_attempt)" >&2; exit 3; }
      if [ "$predims" != "$pxref" ]; then
        echo "farm: geometry sanity FAILED for $role: screenshot $predims, expected $pxref — refusing to tap" >&2
        exit 2
      fi
      crop_bands "$w/pre.jpg" "$w/pre-crop.jpg" "$status_band_px" \
        || { echo "farm: sips crop failed (quiescence attempt $quiesce_attempt)" >&2; exit 3; }
      local cur_crop_md5; cur_crop_md5=$(md5 -q "$w/pre-crop.jpg")
      if [ -n "$prev_crop_md5" ] && [ "$cur_crop_md5" = "$prev_crop_md5" ]; then
        break
      fi
      if [ "$quiesce_attempt" -ge 5 ]; then
        echo "farm: screen never quiesced after $quiesce_attempt captures — cannot trust a pre-tap baseline" >&2
        exit 3
      fi
      prev_crop_md5="$cur_crop_md5"
      sleep 0.3
    done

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
      local postdims
      postdims=$(sips -g pixelWidth -g pixelHeight "$w/post.jpg" 2>/dev/null \
        | awk '/pixelWidth:/{ww=$2} /pixelHeight:/{hh=$2} END{print ww "x" hh}')
      [[ "$postdims" =~ ^[0-9]+x[0-9]+$ ]] \
        || { echo "farm: could not read post-tap screenshot dimensions" >&2; exit 3; }
      if [ "$postdims" != "$predims" ]; then
        echo "farm: geometry changed mid-verify ($predims -> $postdims) — verification untrustworthy" >&2
        exit 2
      fi
      crop_bands "$w/post.jpg" "$w/post-crop.jpg" "$status_band_px" \
        || { echo "farm: sips crop failed post-tap" >&2; exit 3; }
      if [ "$(md5 -q "$w/pre-crop.jpg")" != "$(md5 -q "$w/post-crop.jpg")" ]; then
        # Persistence gate — the post-tap mirror of the pre-tap quiescence
        # gate above. Chrome transients revert; real changes persist. That is
        # the one property separating this whole noise class (observed: a
        # tap near a screen edge arming iOS's leading-edge interactive-pop-
        # gesture recognizer, transiently fading the nav-bar title, with no
        # completed gesture) from a genuine effect, and it holds without
        # needing to know the transient's geometry in advance. Taps AT x<=44pt
        # are refused outright above, before we ever get here — this gate is
        # what's left standing behind everything beyond that strip. Wait ~300ms,
        # re-capture, and only confirm exit 0 if the new crop STILL differs
        # from the PRE-TAP BASELINE — deliberately not "identical to this
        # first post-image": a genuinely still-animating real change can
        # legitimately produce two post-crops that differ from EACH OTHER
        # while both differ from baseline, so comparing post-to-post would
        # false-negative that case. If the crop has snapped back to the
        # baseline, the diff was transient chrome, not a confirmed effect:
        # fall through and let the existing retry loop keep going toward
        # exit 1.
        sleep 0.3
        baguette screenshot --udid "$udid" --device-set "$FARM_SET" --scale 1 -o "$w/post2.jpg" 2>/dev/null \
          || { echo "farm: screenshot failed post-tap persistence recheck" >&2; exit 3; }
        local post2dims
        post2dims=$(sips -g pixelWidth -g pixelHeight "$w/post2.jpg" 2>/dev/null \
          | awk '/pixelWidth:/{ww=$2} /pixelHeight:/{hh=$2} END{print ww "x" hh}')
        [[ "$post2dims" =~ ^[0-9]+x[0-9]+$ ]] \
          || { echo "farm: could not read post-tap persistence recheck dimensions" >&2; exit 3; }
        if [ "$post2dims" != "$predims" ]; then
          echo "farm: geometry changed mid-verify ($predims -> $post2dims) — verification untrustworthy" >&2
          exit 2
        fi
        crop_bands "$w/post2.jpg" "$w/post2-crop.jpg" "$status_band_px" \
          || { echo "farm: sips crop failed post-tap persistence recheck" >&2; exit 3; }
        if [ "$(md5 -q "$w/pre-crop.jpg")" != "$(md5 -q "$w/post2-crop.jpg")" ]; then
          echo "farm: pixels changed outside the status bar after $attempt tap(s) at ($x,$y) on $inst and persisted across two captures ~300ms apart" >&2
          exit 0
        fi
      fi
      [ "$attempt" -gt "$retries" ] && break
    done
    echo "farm: no persistent pixel change after $attempt taps at ($x,$y) on $inst" >&2
    exit 1
  fi

  local w; w=$(mktemp -d -t farmtap)
  trap 'rm -rf "$w"' EXIT

  # snapshot/project/dims are module-scope (lib/common.sh), shared with
  # `farm wait` — see the comment there.
  # Exit 3 = the tool itself failed (describe-ui / jq / baguette tap) — kept
  # distinct so child exit codes can never masquerade as 0/1/2 verdicts.
  local pre
  pre=$(snapshot "$udid") || { echo "farm: describe-ui failed for ${inst:-$udid}" >&2; exit 3; }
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
    post=$(snapshot "$udid") || { echo "farm: describe-ui failed post-tap" >&2; exit 3; }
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
