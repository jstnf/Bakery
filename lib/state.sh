# state.sh — device state: tags and cloning. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail`.

cmd_tag() {
  [ $# -ge 1 ] || { echo "usage: farm tag <target> [k=v…] [--rm <key>]" >&2; exit 1; }
  # Scoped to C: in en_US.UTF-8 (this machine's default), bash's bracket-range
  # collation matches [a-z] against uppercase letters too, so the key
  # validation below would silently accept "Bad=x". `local` restores the
  # caller's locale on return.
  local LC_ALL=C
  local target="$1"; shift
  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local u; u=$(resolve_or_die "$inst")

  if [ $# -eq 0 ]; then tags_read "$u"; return 0; fi

  local json k v
  json=$(tags_read "$u")
  while [ $# -gt 0 ]; do
    case "$1" in
      --rm)
        [ $# -ge 2 ] || { echo "farm: --rm needs a key" >&2; exit 1; }
        json=$(printf '%s' "$json" | jq --arg k "$2" 'del(.[$k])')
        shift 2 ;;
      *=*)
        k="${1%%=*}"; v="${1#*=}"
        case "$k" in
          ""|[!a-z]*|*[!a-z0-9_-]*)
            echo "farm: invalid tag key '$k' (must match ^[a-z][a-z0-9_-]*\$)" >&2; exit 1 ;;
        esac
        json=$(printf '%s' "$json" | jq --arg k "$k" --arg v "$v" '.[$k]=$v')
        shift ;;
      *)
        echo "farm: bad tag argument '$1' (want k=v or --rm <key>)" >&2; exit 1 ;;
    esac
  done

  mkdir -p "$(tags_dir)"
  printf '%s\n' "$json" > "$(tags_file "$u")"
  printf '%s\n' "$json"
}

# Set by cmd_clone for the EXIT trap below. The trap is what guarantees the
# source comes back up even if the clone itself fails partway.
_CLONE_SRC_NAME="" _CLONE_SRC_UDID="" _CLONE_SRC_STATE=""

clone_cleanup() {
  turn_give
  if [ "$_CLONE_SRC_STATE" = "Booted" ]; then
    boot_device "$FARM_SET" "$_CLONE_SRC_UDID" "$_CLONE_SRC_NAME" || true
  fi
  return 0
}

cmd_clone() {
  [ $# -ge 1 ] || { echo "usage: farm clone <source> [--as <instance>] [--to <farm>] [--no-boot]" >&2; exit 1; }
  local source="$1"; shift
  local as="" to="" boot=1
  while [ $# -gt 0 ]; do
    case "$1" in
      --as)      [ $# -ge 2 ] || { echo "farm: --as needs an instance" >&2; exit 1; }; as="$2"; shift 2 ;;
      --to)      [ $# -ge 2 ] || { echo "farm: --to needs a farm name" >&2; exit 1; }; to="$2"; shift 2 ;;
      --no-boot) boot=0; shift ;;
      *) echo "farm: unknown clone option '$1'" >&2; exit 1 ;;
    esac
  done

  local dst_farm="${to:-$FARM}"
  if ! valid_farm_name "$dst_farm"; then
    echo "farm: invalid farm name '$dst_farm' (must match ^[a-z0-9][a-z0-9-]*\$)" >&2
    exit 1
  fi
  local dst_set="$FARMS_ROOT/$dst_farm"

  local src_inst; src_inst=$(instance_of "$source")
  require_instance "$src_inst"
  local src_udid; src_udid=$(resolve_or_die "$src_inst")
  local role; role=$(role_of "$src_inst")

  mkdir -p "$dst_set"
  if [ -z "$(udid_in_set "$dst_set" "$dst_farm-${STANDING[0]}")" ]; then
    echo "farm: warning — standing matrix not created in farm '$dst_farm' (run 'FARM=$dst_farm farm up'); is '$dst_farm' the farm you meant?" >&2
  fi

  # One turn covers the free-slot lookup, the source's shutdown, the copy and
  # the source's boot.
  turn_take "cloning $(name_for "$src_inst") to farm '$dst_farm'"
  _CLONE_SRC_NAME=$(name_for "$src_inst"); _CLONE_SRC_UDID="$src_udid"
  _CLONE_SRC_STATE=$(state_for "$src_inst")
  trap clone_cleanup EXIT

  local dst_inst
  if [ -n "$as" ]; then
    dst_inst=$(instance_of_in_farm "$dst_farm" "$as")
    require_instance "$dst_inst"
    if [ -n "$(udid_in_set "$dst_set" "$dst_farm-$dst_inst")" ]; then
      echo "farm: '$dst_inst' already exists in farm '$dst_farm'." >&2
      echo "      farm clone never deletes a device. Free the slot first:" >&2
      if is_standing "$dst_inst"; then
        echo "        FARM=$dst_farm farm rm --standing $dst_inst" >&2
      else
        echo "        FARM=$dst_farm farm rm $dst_inst" >&2
      fi
      exit 1
    fi
  else
    local k=2
    while [ -n "$(udid_in_set "$dst_set" "$dst_farm-$role-$k")" ]; do k=$((k + 1)); done
    dst_inst="$role-$k"
  fi

  if [ "$_CLONE_SRC_STATE" = "Booted" ]; then
    echo "farm: shutting down source $src_inst — simctl cannot clone a booted device; it will be re-booted afterward" >&2
    shutdown_in_turn "$FARM_SET" "$src_udid"
  fi

  local new_udid
  if [ "$dst_set" = "$FARM_SET" ]; then
    new_udid=$(bounded xcrun simctl --set "$FARM_SET" clone "$src_udid" "$dst_farm-$dst_inst") \
      || { echo "farm: clone failed" >&2; exit 1; }
  else
    # The third argument is the DESTINATION device set, which by definition is
    # not $FARM_SET.
    new_udid=$(bounded xcrun simctl --set "$FARM_SET" clone "$src_udid" "$dst_farm-$dst_inst" "$dst_set") \
      || { echo "farm: clone failed" >&2; exit 1; }
  fi
  # The override file is keyed by UDID, so the copy has none of its own yet.
  slim_new_device "$dst_set" "$new_udid"
  # In the same turn, so a source someone is using is down for seconds only.
  if [ "$_CLONE_SRC_STATE" = "Booted" ]; then
    boot_in_turn "$FARM_SET" "$src_udid" "$_CLONE_SRC_NAME" || true
  fi
  turn_give
  echo "cloned $src_inst → $dst_farm-$dst_inst ($new_udid)" >&2

  # Tags describe the state, and the state is what we just copied.
  local srcf; srcf=$(tags_file "$src_udid")
  if [ -f "$srcf" ]; then
    mkdir -p "$dst_set/.tags"
    cp "$srcf" "$dst_set/.tags/$new_udid.json"
  fi

  if [ "$boot" -eq 1 ]; then
    boot_device "$dst_set" "$new_udid" "$dst_farm-$dst_inst"
  fi

  jq -nc --arg inst "$dst_inst" --arg role "$role" --arg farm "$dst_farm" \
    --arg name "$dst_farm-$dst_inst" --arg udid "$new_udid" \
    '{instance:$inst, role:$role, farm:$farm, name:$name, udid:$udid}'
}
