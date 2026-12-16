# tap.sh — verified tap command (a11y-diff gated). Sourced by bin/farm.

# Crops OUT the top-chrome band (status bar + navigation bar, merged — see
# top_chrome_band_pt_for in lib/common.sh) before the md5 compare, so neither
# the clock ticking nor nav-bar-chrome pixel effects (title fade, back-button
# highlight — see top_chrome_band_pt_for's comment) read as a false "pixels
# changed". (A bottom home-indicator band used to be cropped here too —
# removed; see the null-result comment above home_band_px_for's old spot in
# lib/common.sh. Any other transient chrome, home indicator included, is now
# caught by cmd_tap's post-tap persistence gate instead of a geometric mask —
# EXCEPT the nav-bar title fade, which does not decay and needed the band
# above widened instead; see top_chrome_band_pt_for's comment.)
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
  # 2026-08-30: `--cropOffset $3 0` (offset == the EXACT number of pixels
  # being removed, i.e. `$((h - $3))` + `$3` == `$h`) hits an undocumented
  # sips-316 degenerate case: the crop silently NO-OPs and `--out` writes an
  # untouched byte-for-byte copy of the input at the ORIGINAL dimensions —
  # exit 0, no error, no size mismatch a caller would notice. This was
  # DISCOVERED, not theorized: reproduced directly against real device
  # screenshots and confirmed with a synthetic per-row-labeled test image
  # (every `--cropOffset N 0` value from 0 up to N-1 clamps to a CENTERED
  # crop instead of a top-only one; N-1, N+1, and everything above N crops
  # correctly from the top; exactly N is the one silently-broken value).
  # This means crop_bands had NEVER actually masked anything since the
  # feature's introduction — status bar included — because the original
  # code always passed exactly $3 (== the full delta). Passing `$3 + 1`
  # instead lands one past the broken value, verified (both synthetically
  # and against real screenshots at all three roles' actual band pixel
  # values) to still produce a full top-only crop with the correct
  # dimensions and no horizontal shift. This is not a tuning knob: any value
  # other than exactly $3 in this range produces the same correct crop.
  sips -c $((h - $3)) "$w" --cropOffset $(($3 + 1)) 0 "$1" --out "$2" >/dev/null 2>&1
}

# Masks chrome bands that are not a plain top band — the Duo's status column
# and sideways nav bar (chrome_mask_pt_for in lib/common.sh) — by painting
# them black, then writing headerless PPM so identical pixels give identical
# bytes for the md5 compare. A top-only mask still goes through crop_bands
# above, unchanged, so the three phone/tablet roles keep their measured path.
mask_chrome() {   # $1 = in.jpg, $2 = out, $3 top px, $4 left px, $5 right px
  if [ "$4" -eq 0 ] && [ "$5" -eq 0 ]; then crop_bands "$1" "$2" "$3"; return; fi
  command -v magick >/dev/null 2>&1 \
    || { echo "farm: ImageMagick (magick) is needed to mask a foldable's chrome" >&2; return 1; }
  local w h
  w=$(sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth:/{print $2}')
  h=$(sips -g pixelHeight "$1" 2>/dev/null | awk '/pixelHeight:/{print $2}')
  [[ "$w" =~ ^[0-9]+$ ]] && [[ "$h" =~ ^[0-9]+$ ]] || return 1
  local draw=()
  [ "$3" -gt 0 ] && draw+=(-draw "rectangle 0,0 $((w - 1)),$(($3 - 1))")
  [ "$4" -gt 0 ] && draw+=(-draw "rectangle 0,0 $(($4 - 1)),$((h - 1))")
  [ "$5" -gt 0 ] && draw+=(-draw "rectangle $((w - $5)),0 $((w - 1)),$((h - 1))")
  magick "$1" -fill black "${draw[@]}" "ppm:$2" >/dev/null 2>&1
}

cmd_tap() {
  [ $# -ge 3 ] || { echo "usage: farm tap <role|instance|full-name|udid> <x> <y> [--verify a11y|screenshot|none] [--retries N] [--duration s]" >&2; exit 1; }
  local target="$1" x="$2" y="$3"; shift 3
  local retries=2 duration="" verify=a11y
  while [ $# -gt 0 ]; do
    case "$1" in
      --retries)
        [ $# -ge 2 ] || { echo "farm: --retries needs a value" >&2; exit 1; }
        # Validate BEFORE this reaches `[ "$attempt" -gt "$retries" ]` below:
        # `[` on a non-numeric operand exits 2 with a stderr message, not a
        # true/false verdict — and because that `[ ... ] && break` is the
        # FIRST member of an AND-OR list, `set -e` does not treat status 2 as
        # a failure to abort on. The retry loop's only exit is that `break`,
        # so an unvalidated --retries value taps a live device forever.
        [[ "$2" =~ ^[0-9]+$ ]] \
          || { echo "farm: --retries must be a non-negative integer (got '$2')" >&2; exit 1; }
        retries="$2"; shift 2 ;;
      --duration)
        [ $# -ge 2 ] || { echo "farm: --duration needs a value" >&2; exit 1; }
        [[ "$2" =~ ^[0-9]+(\.[0-9]+)?$ ]] \
          || { echo "farm: --duration must be a non-negative number of seconds (got '$2')" >&2; exit 1; }
        duration="$2"; shift 2 ;;
      --verify)
        [ $# -ge 2 ] || { echo "farm: --verify needs a mode" >&2; exit 1; }
        case "$2" in a11y|screenshot|none) verify="$2" ;;
          *) echo "farm: verify must be a11y, screenshot, or none (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
      *) echo "farm: unknown tap option '$1'" >&2; exit 1 ;;
    esac
  done

  local udid inst="" role="" ref="" posture=""
  if [[ "$target" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]]; then
    udid="$target"   # raw UDID: no geometry gate (role unknown)
  else
    inst=$(instance_of "$target")
    require_instance "$inst"
    role=$(role_of "$inst")
    udid=$(resolve_or_die "$inst")
    # A foldable's reference depends on which panel is lit, so it is read
    # from the device below (the a11y path reuses its own pre-tap tree).
    is_foldable "$role" || ref=$(reference_points_for "$role")
  fi
  # Foldable whose fold state isn't known yet → read it now (one describe-ui).
  foldable_ref_or_die() {
    [ -n "$posture" ] || posture=$(snapshot "$udid" | posture_of 2>/dev/null) || posture=""
    ref=$(reference_points_for "$role" "$posture") || {
      echo "farm: geometry sanity FAILED for $role: fold state '${posture:-unreadable}' is not closed/open/tall — run 'farm fold $inst <state>' (needs baguette >= 0.6) — refusing to tap" >&2
      exit 2
    }
  }

  if [ "$verify" = "none" ]; then
    # No gate and no comparison: only 0 (delivered) or 3 (tool failure).
    if [ -n "$role" ] && is_foldable "$role"; then foldable_ref_or_die; fi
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
    #
    # 2026-08-30 RULING — the ORIGINAL justification for this refusal is
    # FALSIFIED; do not "clean this up" thinking it's a stale artifact. It
    # used to read "the noise lives in this strip" (i.e. the nav-bar-chrome
    # title fade only fires from a touch here). That is now DISPROVEN: the
    # out-of-zone-noise diagnosis (2026-08-30) reproduced the identical
    # title-fade at x=200pt — 89pt INSIDE the leading edge, well outside this
    # strip — with the same bbox, same mechanism, same non-decaying
    # persistence. The noise this refusal was written to avoid is not
    # confined to x<=44pt, and IS now covered anyway by the merged top-chrome
    # mask above (top_chrome_band_pt_for in lib/common.sh), which excludes
    # the whole nav bar regardless of where the tap landed.
    #
    # The refusal SURVIVES for a DIFFERENT, still-real reason: a touch
    # beginning in this leading strip can be claimed by iOS's screen-edge
    # interactive-pop gesture recognizer — a SYSTEM recognizer, not part of
    # the app's view hierarchy — which arms on ANY touch here with no
    # completed gesture required. If that happens, a durable post-tap pixel
    # change may be the SYSTEM popping the navigation stack, not the
    # caller's own control firing. That is a DELIVERY AMBIGUITY: pixel
    # comparison cannot tell "my tap's target reacted" apart from "the OS
    # intercepted my tap and is doing its own navigation" — and the
    # top-chrome mask does NOT resolve it, because a completed system pop
    # repaints the CONTENT area below the nav bar too (a new screen), which
    # is exactly the region this mode exists to trust. Neither the mask nor
    # the persistence gate can distinguish "the app confirmed my tap" from
    # "the OS is mid-navigation because of my tap" — so this mode refuses to
    # guess, rather than risk attributing the system's own action to the
    # caller's control. 44 is UIKit's documented screen-edge-pan gesture
    # width in POINTS (the tap coordinate space, not native pixels).
    # Widening or shrinking it requires reproducing first.
    #
    # $x must be validated as numeric before this comparison: arithmetic or
    # `[ -le ]` on a non-numeric value is one of this project's eight shipped
    # set -e/set -u/expansion bugs — `[ "$x" -le 44 ]` on a non-numeric $x
    # prints a stderr error and evaluates FALSE (not a set -e abort), which
    # would silently let a malformed x sail past this gate.
    [[ "$x" =~ ^-?[0-9]+$ ]] || { echo "farm: tap x must be an integer, got '$x'" >&2; exit 3; }
    if [ "$x" -le 44 ]; then
      echo "farm: --verify screenshot cannot trust a pixel comparison within 44pt of the leading edge (x=$x) — a touch there can be claimed by the system back-swipe gesture recognizer, so a durable change afterward may be the system's own navigation rather than the caller's control; use --verify a11y or --verify none instead" >&2
      exit 3
    fi

    if is_foldable "$role"; then
      foldable_ref_or_die
      # Unfolded in the natural posture the UI's leading edge is the panel
      # buffer's BOTTOM edge (landscape-left in a portrait buffer), so the
      # back-swipe zone is the last 44pt of y, not the first 44pt of x.
      if [ "$posture" = open ]; then
        [[ "$y" =~ ^-?[0-9]+$ ]] || { echo "farm: tap y must be an integer, got '$y'" >&2; exit 3; }
        if [ "$y" -ge $(( ${ref#*x} - 44 )) ]; then
          echo "farm: --verify screenshot cannot trust a pixel comparison within 44pt of the UI's leading edge (unfolded natural posture: y>=$(( ${ref#*x} - 44 ))) — use --verify a11y or --verify none instead" >&2
          exit 3
        fi
      fi
    fi
    local pxref mask_pt
    pxref=$(reference_pixels_for "$role" "$posture")
    mask_pt=$(chrome_mask_pt_for "$role" "$posture")

    local w; w=$(mktemp -d -t farmtapshot)
    trap 'rm -rf "$w"' EXIT

    # The mask is in points; the screenshot is native pixels. Derive the
    # scale from the reference tables rather than hardcoding 2x/3x per role.
    # Computed before any capture: doesn't depend on one.
    local ptref; ptref=$(reference_points_for "$role" "$posture")
    local dev_scale=$(( ${pxref%x*} / ${ptref%x*} ))
    local mt ml mr; read -r mt ml mr <<< "$mask_pt"
    local top_chrome_px=$(( mt * dev_scale )) left_px=$(( ml * dev_scale )) right_px=$(( mr * dev_scale ))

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
      mask_chrome "$w/pre.jpg" "$w/pre-crop.jpg" "$top_chrome_px" "$left_px" "$right_px" \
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
      mask_chrome "$w/post.jpg" "$w/post-crop.jpg" "$top_chrome_px" "$left_px" "$right_px" \
        || { echo "farm: sips crop failed post-tap" >&2; exit 3; }
      if [ "$(md5 -q "$w/pre-crop.jpg")" != "$(md5 -q "$w/post-crop.jpg")" ]; then
        # Persistence gate — the post-tap mirror of the pre-tap quiescence
        # gate above. Chrome transients that DECAY revert; real changes
        # persist — that property separates a still-settling transient from
        # a genuine effect without needing to know the transient's geometry
        # in advance, and it holds for outside-the-mask noise generically
        # (not just the one class this project has diagnosed by name).
        #
        # What this gate does NOT catch: the diagnosed nav-bar-title fade was
        # measured byte-identical from 0.3s through 2.0s post-tap — it does
        # not decay within any window this gate could afford to wait — so it
        # is handled by the WIDENED top-chrome mask above instead (see
        # top_chrome_band_pt_for in lib/common.sh), not by this gate. This
        # gate is what is left standing behind everything the mask doesn't
        # cover: transient chrome elsewhere on screen that DOES settle back
        # within a few hundred ms. Wait ~300ms, re-capture, and only confirm
        # exit 0 if the new crop STILL differs from the PRE-TAP BASELINE —
        # deliberately not "identical to this first post-image": a genuinely
        # still-animating real change can legitimately produce two post-crops
        # that differ from EACH OTHER while both differ from baseline, so
        # comparing post-to-post would false-negative that case. If the crop
        # has snapped back to the baseline, the diff was transient chrome,
        # not a confirmed effect: fall through and let the existing retry
        # loop keep going toward exit 1.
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
        mask_chrome "$w/post2.jpg" "$w/post2-crop.jpg" "$top_chrome_px" "$left_px" "$right_px" \
          || { echo "farm: sips crop failed post-tap persistence recheck" >&2; exit 3; }
        if [ "$(md5 -q "$w/pre-crop.jpg")" != "$(md5 -q "$w/post2-crop.jpg")" ]; then
          echo "farm: pixels changed outside the masked chrome after $attempt tap(s) at ($x,$y) on $inst and persisted across two captures ~300ms apart" >&2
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
  if [ -n "$role" ] && is_foldable "$role"; then
    posture=$(printf '%s' "$pre" | posture_of 2>/dev/null) || posture=""
    foldable_ref_or_die
  fi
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
    # open ↔ tall keeps the inner panel's 669x951, so dims alone can't see it.
    if [ -n "$posture" ] && [ "$(printf '%s' "$post" | posture_of 2>/dev/null)" != "$posture" ]; then
      echo "farm: fold state changed mid-verify (was $posture) — verification untrustworthy" >&2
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
