# common.sh — farm identity, role catalog, device lookup. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail` (bin/farm owns
# shell options; setting them here would also apply to any test that sources
# this module directly).

valid_farm_name() {   # $1 = candidate farm name → 0 valid, 1 invalid
  # Locale-scoped: under LANG=en_US.UTF-8 (this machine's default), bash's
  # bracket-range collation is locale-aware, so an unscoped [a-z0-9-] here
  # would also match uppercase (e.g. "BADNAME" would pass). `local` confines
  # LC_ALL=C to this function's execution and is restored on return — do NOT
  # hoist this to a process-wide LC_ALL in bin/farm or any module: lib/tap.sh's
  # clock-matching regex depends on literal non-ASCII characters (U+202F,
  # U+00A0), which a global C locale risks breaking.
  local LC_ALL=C
  case "$1" in
    ""|-*|*[!a-z0-9-]*) return 1 ;;
    *) return 0 ;;
  esac
}

FARM="${FARM:-bakery}"
valid_farm_name "$FARM" || {
  echo "farm: invalid farm name '$FARM' (must match ^[a-z0-9][a-z0-9-]*$)" >&2
  exit 1
}
FARMS_ROOT="$HOME/Library/Developer/Farms"
FARM_SET="$FARMS_ROOT/$FARM"

# Role catalog: role → device type + runtime + MEASURED portrait reference
# geometry. The farm-tap geometry gate keys on reference_points_for, so adding
# a role REQUIRES a measured value: boot one device of the type, run
# describe-ui in portrait, and record the root frame here as WxH. Keep
# CATALOG, the case tables, and this comment in sync.
CATALOG=(iphone ipad small duo)

# Standing matrix: always-ready devices, identical in every farm. Anything in
# a set that is NOT named <farm>-<standing role> is ephemeral by definition.
STANDING=(iphone ipad small)

# Opt-in standing roles: standing when present (never swept by clean, rm
# needs --standing), but only created on request — `farm up duo` — so every
# farm's plain `farm up` doesn't pay for an iOS 27 foldable it never drives.
# A plain `farm up` still boots one that already exists.
OPTIONAL_STANDING=(duo)

runtime_for() {
  case "$1" in
    iphone|ipad|small) echo com.apple.CoreSimulator.SimRuntime.iOS-26-5 ;;
    # The iPhone Duo device type exists only on iOS 27.1 and on this
    # device-specific 27.2 runtime; every Duo measurement in this file was
    # taken on 27.2 (24B91016s).
    duo)               echo com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4 ;;
    *)                 return 1 ;;
  esac
}

devicetype_for() {
  case "$1" in
    iphone) echo com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro ;;
    ipad)   echo com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB ;;
    small)  echo com.apple.CoreSimulator.SimDeviceType.iPhone-16e ;;
    duo)    echo com.apple.CoreSimulator.SimDeviceType.iPhone-Duo ;;
    *)      return 1 ;;
  esac
}

# Foldables have no single reference geometry: which panel is lit (and so the
# coordinate space, pixel size and chrome mask) depends on fold state. Their
# lookups below take a posture as $2 — closed | open | tall, see posture_of.
is_foldable() { [ "$1" = duo ]; }

# Duo geometry, measured 2026-12-16 with baguette 0.6.0 on iOS 27.2. Gesture
# space and describe-ui child frames are the LIT PANEL's own portrait grid
# (describe-ui's `.screen`), the same grid as `baguette screenshot`'s pixels
# ÷ 3 — NOT the app window: unfolded in its natural posture the window is
# 951x669 landscape, drawn sideways in a 669x951 panel, and the screenshot is
# that panel buffer, unrotated.
#   closed  outer panel (screenId 1, litPanel primary)    466x678  1398x2034
#   open    inner panel, natural landscape-left posture   669x951  2007x2853
#   tall    inner panel, UI upright (held tall)           669x951  2007x2853
reference_points_for() {   # $1 = role, $2 = posture (foldables only)
  case "$1" in
    iphone) echo "402x874" ;;
    ipad)   echo "1032x1376" ;;
    small)  echo "390x844" ;;
    duo)
      case "${2:-}" in
        closed)    echo "466x678" ;;
        open|tall) echo "669x951" ;;
        *)         return 1 ;;
      esac ;;
    *)      return 1 ;;
  esac
}

# Native screenshot pixel dimensions at --scale 1. Used by `farm tap --verify
# screenshot` for its geometry gate, which cannot afford a 1.8s describe-ui.
# Same rule as reference_points_for: adding a role REQUIRES a measurement.
reference_pixels_for() {
  case "$1" in
    iphone) echo "1206x2622" ;;
    ipad)   echo "2064x2752" ;;
    small)  echo "1170x2532" ;;
    duo)
      case "${2:-}" in
        closed)    echo "1398x2034" ;;
        open|tall) echo "2007x2853" ;;
        *)         return 1 ;;
      esac ;;
    *)      return 1 ;;
  esac
}

# Top-chrome band height in POINTS, masked out before comparing screenshots.
# Covers row 0 through the bottom of the navigation bar — folds what used to
# be two separate masks (a status-bar-only band, and no nav-bar band at all)
# into ONE region, because both live in the same non-content strip and both
# were independently found to produce pixel-only noise unrelated to any real
# tap effect:
#   - the status bar's clock ticks once a minute (unrelated to any tap) and
#     would register as a spurious change if left unmasked — the original
#     reason this band existed at all;
#   - the nav-bar TITLE was directly observed fading to fully transparent
#     after an unrelated dead-space tap, well outside any gesture zone
#     (2026-08-25 false-confirm diagnosis and out-of-zone-noise diagnosis,
#     `small` role: rows 187-235 native px / pt 62-78, cols 436-733 native /
#     pt 145-244, byte-identical from 0.3s through 2.0s post-tap — it does
#     NOT decay, so the post-tap persistence gate in lib/tap.sh cannot catch
#     it); a SEPARATE diagnosis session (persistence-gate-report.md) found a
#     second, distinct pixel-only diff near the BACK BUTTON in the same bar
#     (a ~32x40px highlight-edge change, native x=176-207 y=164-203) that a
#     crop of only the observed title bbox would have missed entirely.
# Two independent elements in the same bar both produced pixel-only noise
# from the same underlying mechanism ("nav-bar chrome renders pixel-only
# effects", of which the measured title bbox is one sampled instance) — so
# this mask covers the WHOLE bar, not just the one measured bbox, to exclude
# that class BY CONSTRUCTION rather than patch around a single sample.
# Detection cost of doing this is near zero: no legitimate tap effect lives
# SOLELY in system-chrome rows — a real navigation or state change always
# repaints the content area below the nav bar too, so nothing this mode
# exists to catch becomes invisible by widening the crop here.
#
# Measured PER ROLE — NOT derived from `small` by arithmetic; nav-bar
# padding and back-button placement are not a fixed ratio of status-bar
# height across these three device families. Measured 2026-08-30 on a
# throwaway `chromeband` farm: booted each role, opened Settings >
# Accessibility (the screen this project's own tests already navigate to —
# a real nav-bar-with-title-and-back-button screen), and read the bottom
# edge of the tallest chrome element in `describe-ui`'s output, rounded up
# to the next multiple of 2 (same convention the old status-only band used):
#   iphone: BackButton frame {y:62 height:44} -> bottom 106pt (already even)
#   small:  BackButton frame {y:47 height:44} -> bottom 91pt  -> 92
#   ipad:   this role's Settings app is a permanent sidebar (no push
#           navigation stack for a top-level item like Accessibility), so
#           there is no back button on this screen at all — the only chrome
#           element describe-ui exposes is the title heading itself,
#           {y:43.5 height:21} -> bottom 64.5pt -> 66
# On iphone/small the back button (44pt tall) extends below the title text
# and is what actually bounds the noise — this matches the persistence-gate
# report's back-button-highlight finding, which sits inside 0-92 (small) but
# outside the OLD title-bbox-only band. On ipad, no such second element
# exists on this screen to widen against, so the measured band there is the
# title bottom alone; a future investigator finding real ipad nav-bar noise
# outside 0-66pt should re-measure on a screen where ipad DOES show a back
# button (e.g. one level deeper) rather than assume this value transfers.
top_chrome_band_pt_for() {
  case "$1" in
    iphone) echo 106 ;;
    ipad)   echo 66 ;;
    small)  echo 92 ;;
    *)      return 1 ;;
  esac
}

# Chrome mask as "TOP LEFT RIGHT" bands in POINTS of the screenshot's own
# (panel) grid. Every non-foldable role is a top band only (above). The Duo's
# status items and navigation chrome move with fold state, measured
# 2026-12-16 on Settings > General / About in each posture:
#   closed  right column: status items AND the back chevron sit at x>=399pt
#           (safe-area right inset 84pt) — no top nav bar at all.
#   open    the UI is landscape-left inside a portrait buffer, so its right
#           edge (status items, back button: y<=67pt; safe-area 84pt) is the
#           buffer's TOP band and its top edge (nav title, x<=59pt → 60) is
#           the buffer's LEFT band.
#   tall    top band: back button bottom 72pt, safe-area top 82pt → 82.
chrome_mask_pt_for() {   # $1 = role, $2 = posture (foldables only)
  case "$1" in
    duo)
      case "${2:-}" in
        closed) echo "0 0 84" ;;
        open)   echo "84 60 0" ;;
        tall)   echo "82 0 0" ;;
        *)      return 1 ;;
      esac ;;
    *) local t; t=$(top_chrome_band_pt_for "$1") || return 1; echo "$t 0 0" ;;
  esac
}

# REMOVED: a bottom home-indicator mask (44 native px on iphone/small, 30 on
# ipad) used to live here as `home_band_px_for`, applied defensively on the
# strength of a field report — from a different (ImageMagick-based) capture
# pipeline on different hardware — that the home indicator brightens on
# touch and would otherwise read as a false pixel change.
#
# Null result, measured on this hardware/pipeline (iPhone 16e, 3x, native
# 1170x2532): across 55 direct, uncropped pre/post capture pairs — including
# the ~0.4s post-tap window where a touch-brighten would appear, if it exists
# here — the bottom 44-60 native px were byte-identical in every single pair,
# zero exceptions. The original 44px figure was never reproduced on this
# hardware or pipeline; the mask was blinding the diff to 44px of real UI for
# a phenomenon that did not occur once here.
#
# It is safe to have removed without reintroducing the false-exit-0 risk it
# guarded against, because `cmd_tap`'s post-tap persistence gate (lib/tap.sh)
# now requires any pixel diff outside the top-chrome band above to survive a
# second capture ~300ms later, re-checked against the pre-tap baseline,
# before producing exit 0. That covers a transient brighten anywhere on
# screen generically — it no longer takes a geometric mask, specific to one
# band, to catch it. (NOTE: the top-chrome-title-fade noise this project
# later diagnosed does NOT decay — byte-identical from 0.3s to 2.0s — so the
# persistence gate alone could not have caught THAT one; it needed the band
# above widened instead. Both mitigations are independently necessary.)
#
# Before ever re-adding a bottom mask: reproduce a real, PERSISTENT (i.e. one
# the gate above cannot absorb — such as an effect that keeps re-triggering
# itself past the ~300ms recheck) bottom-band artifact directly on the
# hardware/OS/capture pipeline in use, and measure its extent the same way
# the top-chrome band above was measured (tallest chrome element's bottom
# edge via describe-ui) rather than carrying a number forward from different
# hardware.

name_for() { echo "$FARM-$1"; }          # $1 = instance: "iphone" or "iphone-2"

instance_of_in_farm() {                  # $1 = farm, $2 = full name or instance
  local t="$2"
  case "$t" in "$1"-*) t="${t#"$1"-}" ;; esac
  echo "$t"
}

instance_of() { instance_of_in_farm "$FARM" "$1"; }   # full name or instance → instance

role_of() { echo "$1" | sed -E 's/-[0-9]+$//'; }   # "iphone-2" → "iphone"

is_standing() {                          # $1 = instance
  local r
  for r in "${STANDING[@]}" "${OPTIONAL_STANDING[@]}"; do [ "$1" = "$r" ] && return 0; done
  return 1
}

is_optional_standing() {                 # $1 = instance
  local r
  for r in "${OPTIONAL_STANDING[@]}"; do [ "$1" = "$r" ] && return 0; done
  return 1
}

standing_present() {   # core standing roles always; opt-in ones only if created
  local r
  for r in "${STANDING[@]}"; do echo "$r"; done
  for r in "${OPTIONAL_STANDING[@]}"; do [ -n "$(udid_for "$r")" ] && echo "$r"; done
  return 0
}

require_role() {
  devicetype_for "$1" >/dev/null 2>&1 \
    || { echo "farm: unknown role '$1' (catalog: ${CATALOG[*]})" >&2; exit 1; }
}

require_instance() { require_role "$(role_of "$1")"; }

simctl() { xcrun simctl --set "$FARM_SET" "$@"; }

udid_for() {
  simctl list devices -j 2>/dev/null \
    | jq -r --arg n "$(name_for "$1")" \
        '[.devices[][] | select(.name == $n) | .udid] | first // empty' || true
}

state_for() {
  simctl list devices -j 2>/dev/null \
    | jq -r --arg n "$(name_for "$1")" \
        '[.devices[][] | select(.name == $n) | .state] | first // empty' || true
}

all_devices_tsv() {   # every device in this farm's set: name<TAB>udid per line
  simctl list devices -j 2>/dev/null \
    | jq -r '.devices[][] | [.name, .udid] | @tsv' || true
}

udid_in_set() {   # $1 = device set path, $2 = full device name → udid or empty
  # Intentionally bypasses the simctl() wrapper (scoped to $FARM_SET): clone
  # has to look into a DESTINATION farm's set, which by definition is not ours.
  xcrun simctl --set "$1" list devices -j 2>/dev/null \
    | jq -r --arg n "$2" '[.devices[][] | select(.name == $n) | .udid] | first // empty' || true
}

create_in_turn() {   # $1 = instance → echoes udid; the caller has the turn
  local u role; role=$(role_of "$1")
  u=$(bounded xcrun simctl --set "$FARM_SET" create "$(name_for "$1")" "$(devicetype_for "$role")" "$(runtime_for "$role")") \
    || return 1
  slim_new_device "$FARM_SET" "$u"
  echo "created $1 → $u" >&2
  echo "$u"
}

ensure_created() {   # $1 = role → echoes udid
  local u; u=$(udid_for "$1")
  if [ -z "$u" ]; then
    turn_take "creating $(name_for "$1")"
    u=$(udid_for "$1")   # another session may have made it while this one waited
    if [ -z "$u" ]; then u=$(create_in_turn "$1") || true; fi
    turn_give
  fi
  echo "$u"
}

emit_device_json() {   # $1 = instance, $2 = tier
  local u s; u=$(udid_for "$1"); s=$(state_for "$1")
  jq -nc --arg inst "$1" --arg tier "$2" --arg role "$(role_of "$1")" \
    --arg name "$(name_for "$1")" --arg udid "$u" \
    --arg state "$s" --arg slim "$(slim_shown "$FARM_SET" "$u" "$s")" \
    --argjson tags "$(tags_read "$u")" \
    '{instance:$inst, role:$role, tier:$tier, name:$name,
      udid:(if $udid=="" then null else $udid end),
      state:(if $state=="" then "missing" else $state end),
      slim:(if $slim=="" then null else $slim end),
      tags:$tags}'
}

print_device_row() {   # $1 = instance, $2 = tier
  local u s slim; u=$(udid_for "$1"); s=$(state_for "$1")
  slim=$(slim_shown "$FARM_SET" "$u" "$s")
  printf '%-12s %-10s %-22s %-38s %-10s %-8s %s\n' \
    "$1" "$2" "$(name_for "$1")" "${u:-—}" "${s:-missing}" "${slim:-—}" "$(tags_flat "$u")"
}

ephemeral_instances() {   # every non-standing device in the set, as instances
  local name udid
  while IFS=$'\t' read -r name udid; do
    [ -n "$name" ] || continue
    local inst; inst=$(instance_of "$name")
    is_standing "$inst" || echo "$inst"
  done < <(all_devices_tsv)
}

targets_from_args() {   # echoes instances; no args = every device in the farm
  if [ $# -eq 0 ]; then
    local name udid
    while IFS=$'\t' read -r name udid; do
      if [ -n "$name" ]; then instance_of "$name"; fi
    done < <(all_devices_tsv)
  else
    local t
    for t in "$@"; do
      local inst; inst=$(instance_of "$t")
      require_instance "$inst"
      echo "$inst"
    done
  fi
}

resolve_or_die() {   # $1 = instance
  local u; u=$(udid_for "$1")
  [ -n "$u" ] || { echo "farm: '$1' not created in farm '$FARM' — run 'farm up' (standing) or 'farm add <role>' (ephemeral)" >&2; exit 1; }
  echo "$u"
}

# --- describe-ui snapshot helpers: shared by `farm tap` (a11y-diff) and
# `farm wait` (a11y-poll). Hoisted from cmd_tap's inline closures and
# parameterized by udid rather than closing over it, so both commands share
# one implementation instead of two drifting copies. -------------------------

now_s() { python3 -c 'import time; print(time.time())'; }   # shared by
# lib/capture.sh and lib/wait.sh for sub-second wall-clock timestamps —
# macOS `date` has no sub-second resolution (`date +%N` does not work here).

snapshot() {   # $1 = udid → sanitized describe-ui JSON on stdout (stderr
               # dropped so baguette's own diagnostics never corrupt the JSON)
  baguette describe-ui --udid "$1" --device-set "$FARM_SET" 2>/dev/null
}
# Status-bar clock labels tick once a minute and would register as a spurious
# a11y "change" (observed live); exclude clock-pattern labels from the diff.
project()  { jq -S '[.. | objects | select(has("role")) |
                     select(((.label // "") | test("^[0-9]{1,2}:[0-9]{2}([\\s  ]?[AP]M)?$")) | not) |
                     {role, label, value,
                      frame: {x: (.frame.x|round), y: (.frame.y|round),
                              w: (.frame.width|round), h: (.frame.height|round)}}]'; }
# Gesture space: describe-ui's `.screen` (baguette >= 0.5, the lit panel's
# own grid) when present, else the root frame (older baguette). The two agree
# on every non-foldable role; on an unfolded Duo the root frame is the
# sideways app window (951x669 at y=282) and only `.screen` is tap space.
dims() { jq -r '(.screen // .frame) | "\(.width|round)x\(.height|round)"'; }

# Fold state from one describe-ui tree: closed | open | tall, or "other"
# (inner panel at an orientation the farm does not drive) / "none" (no lit
# panel reported — not a foldable, or a baguette without `.screen`).
posture_of() {
  jq -r '.screen as $s
    | if ($s.target.litPanel // null) == null then "none"
      elif $s.target.litPanel == "primary" then "closed"
      elif $s.orientation == "landscape-left" then "open"
      elif $s.orientation == "portrait" then "tall"
      else "other" end'
}

# Tap coordinate space for a device, as WxH: the role's reference for fixed
# roles, the lit panel's for a foldable (one describe-ui read). Returns 1 when
# a foldable reports no posture the farm knows.
tap_space_for() {   # $1 = role, $2 = udid
  if is_foldable "$1"; then
    local p; p=$(snapshot "$2" | posture_of 2>/dev/null) || return 1
    reference_points_for "$1" "$p"
  else
    reference_points_for "$1"
  fi
}

# --- tags: free-form per-device annotations, keyed by UDID -------------------
# Keyed by UDID, not name, so a clone copies state explicitly (see farm clone)
# rather than inheriting whatever a reused name used to mean.

tags_dir()  { echo "$FARM_SET/.tags"; }
tags_file() { echo "$FARM_SET/.tags/$1.json"; }   # $1 = udid

tags_read() {   # $1 = udid → JSON object on stdout; {} when unset or unknown
  local f
  [ -n "$1" ] || { echo '{}'; return 0; }
  f=$(tags_file "$1")
  if [ -f "$f" ]; then cat "$f"; else echo '{}'; fi
}

tags_flat() {   # $1 = udid → "k=v,k=v" for the table, or "—" when empty
  local s
  s=$(tags_read "$1" | jq -r 'to_entries | map("\(.key)=\(.value)") | join(",")')
  if [ -n "$s" ]; then echo "$s"; else echo "—"; fi
}

tags_delete() { [ -n "$1" ] && rm -f "$(tags_file "$1")"; return 0; }   # $1 = udid
