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
RUNTIME="com.apple.CoreSimulator.SimRuntime.iOS-26-5"

# Role catalog: role → device type + MEASURED portrait reference geometry.
# The farm-tap geometry gate keys on reference_points_for, so adding a role
# REQUIRES a measured value: boot one device of the type, run describe-ui in
# portrait, and record the root frame here as WxH. Keep CATALOG, the five
# case tables, and this comment in sync.
CATALOG=(iphone ipad small)

# Standing matrix: always-ready devices, identical in every farm. Anything in
# a set that is NOT named <farm>-<standing role> is ephemeral by definition.
STANDING=(iphone ipad small)

devicetype_for() {
  case "$1" in
    iphone) echo com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro ;;
    ipad)   echo com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB ;;
    small)  echo com.apple.CoreSimulator.SimDeviceType.iPhone-16e ;;
    *)      return 1 ;;
  esac
}

reference_points_for() {
  case "$1" in
    iphone) echo "402x874" ;;
    ipad)   echo "1032x1376" ;;
    small)  echo "390x844" ;;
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
    *)      return 1 ;;
  esac
}

# Status-bar band height in POINTS (unit is in the name — see home_band_px_for
# below, which is PIXELS; the two are numerically unrelated and must never be
# compared or summed without converting one to the other's unit first), masked
# out before comparing screenshots: the clock ticks once a minute and would
# register as a spurious change. This is the pixel-mode equivalent of the
# clock-label filter in the a11y diff. Measured as the clock label's bottom
# edge (describe-ui), rounded up to the next multiple of 2:
# iphone 43->44, ipad 25->26, small 35->36.
status_band_pt_for() {
  case "$1" in
    iphone) echo 44 ;;
    ipad)   echo 26 ;;
    small)  echo 36 ;;
    *)      return 1 ;;
  esac
}

# Home-indicator band height in native PIXELS (unit is in the name — see
# status_band_pt_for above, which is POINTS). Masked out along with the status
# bar before comparing screenshots: the home indicator dims on idle and
# brightens on touch, and farm tap's pre-tap capture (idle) vs 0.4s-post-tap
# capture (just touched) straddles exactly that transition — a plain
# byte-equality compare reads the brightness change as a false "something
# moved" (screenshot mode is meant to report a NO-OP as exit 1; the direction
# of this failure is a false exit 0, i.e. a false confirmation of an
# ineffective tap, which is the one direction this primitive must never get
# wrong).
#
# iphone value is taken directly from a field report of screenshot-regression
# tooling on the same device type (iPhone 17 Pro): 44 native px. small shares
# iphone's device pixel ratio (3x — both 1170-2622-class native height at
# 390/402pt width bases, see reference_pixels_for/reference_points_for), so
# the same measurement is reused as-is rather than re-derived. ipad is 2x, so
# the value is scaled down proportionally from the shared 3x measurement
# (44px / 3 * 2 = 29.3, rounded up to the next even number): 30.
#
# NOT independently confirmed per role by a local bottom-band screenshot diff:
# repeated idle-then-tap screenshot pairs captured here via `baguette
# screenshot` on booted iphone and small devices came back pixel-identical
# (or differed only inside the already-masked status-bar band) — this harness
# did not reproduce the artifact directly. The mask is applied defensively on
# the strength of the field report, which used a different capture pipeline;
# it costs nothing when the device doesn't exhibit the effect and prevents a
# false exit 0 when it does. If a role's home-indicator noise is ever observed
# directly in this harness, replace its estimate below with that measurement.
home_band_px_for() {
  case "$1" in
    iphone) echo 44 ;;
    ipad)   echo 30 ;;
    small)  echo 44 ;;
    *)      return 1 ;;
  esac
}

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
  for r in "${STANDING[@]}"; do [ "$1" = "$r" ] && return 0; done
  return 1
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

ensure_created() {   # $1 = role → echoes udid
  local u; u=$(udid_for "$1")
  if [ -z "$u" ]; then
    u=$(simctl create "$(name_for "$1")" "$(devicetype_for "$1")" "$RUNTIME")
    echo "created $1 → $u" >&2
  fi
  echo "$u"
}

emit_device_json() {   # $1 = instance, $2 = tier
  local u; u=$(udid_for "$1")
  jq -nc --arg inst "$1" --arg tier "$2" --arg role "$(role_of "$1")" \
    --arg name "$(name_for "$1")" --arg udid "$u" \
    --arg state "$(state_for "$1")" \
    --argjson tags "$(tags_read "$u")" \
    '{instance:$inst, role:$role, tier:$tier, name:$name,
      udid:(if $udid=="" then null else $udid end),
      state:(if $state=="" then "missing" else $state end),
      tags:$tags}'
}

print_device_row() {   # $1 = instance, $2 = tier
  local u s; u=$(udid_for "$1"); s=$(state_for "$1")
  printf '%-12s %-10s %-22s %-38s %-10s %s\n' \
    "$1" "$2" "$(name_for "$1")" "${u:-—}" "${s:-missing}" "$(tags_flat "$u")"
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
dims() { jq -r '"\(.frame.width|round)x\(.frame.height|round)"'; }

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
