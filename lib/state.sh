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
_CLONE_LOCK="" _CLONE_SRC_INST="" _CLONE_SRC_UDID="" _CLONE_SRC_STATE=""

clone_cleanup() {
  if [ "$_CLONE_SRC_STATE" = "Booted" ] && [ -n "$_CLONE_SRC_INST" ] \
     && [ "$(state_for "$_CLONE_SRC_INST")" != "Booted" ]; then
    echo "farm: restoring source $_CLONE_SRC_INST to Booted…" >&2
    baguette boot --udid "$_CLONE_SRC_UDID" --device-set "$FARM_SET" >&2 || true
  fi
  [ -n "$_CLONE_LOCK" ] && rmdir "$_CLONE_LOCK" 2>/dev/null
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

  # Take the destination farm's add-lock: the free-slot scan below and
  # `farm add` in that farm are both non-atomic and would race onto one slot.
  _CLONE_LOCK="$dst_set/.add.lock"
  local tries=0
  until mkdir "$_CLONE_LOCK" 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -ge 60 ]; then
      echo "farm: timed out waiting for the add-lock at $_CLONE_LOCK — if no 'farm" >&2
      echo "      add' or 'farm clone' is running in farm '$dst_farm', clear it with:" >&2
      echo "      rmdir '$_CLONE_LOCK'" >&2
      _CLONE_LOCK=""   # not ours; do not remove it in the trap
      exit 3
    fi
    sleep 0.5
  done
  _CLONE_SRC_INST="$src_inst"; _CLONE_SRC_UDID="$src_udid"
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
    simctl shutdown "$src_udid" 2>/dev/null || true
  fi

  local new_udid
  if [ "$dst_set" = "$FARM_SET" ]; then
    new_udid=$(simctl clone "$src_udid" "$dst_farm-$dst_inst") \
      || { echo "farm: clone failed" >&2; exit 1; }
  else
    # Intentionally bypasses the simctl() wrapper on the third argument: it is
    # the DESTINATION device set, which by definition is not $FARM_SET.
    new_udid=$(xcrun simctl --set "$FARM_SET" clone "$src_udid" "$dst_farm-$dst_inst" "$dst_set") \
      || { echo "farm: clone failed" >&2; exit 1; }
  fi
  echo "cloned $src_inst → $dst_farm-$dst_inst ($new_udid)" >&2

  # Tags describe the state, and the state is what we just copied.
  local srcf; srcf=$(tags_file "$src_udid")
  if [ -f "$srcf" ]; then
    mkdir -p "$dst_set/.tags"
    cp "$srcf" "$dst_set/.tags/$new_udid.json"
  fi

  if [ "$boot" -eq 1 ]; then
    baguette boot --udid "$new_udid" --device-set "$dst_set" >&2
  fi

  jq -nc --arg inst "$dst_inst" --arg role "$role" --arg farm "$dst_farm" \
    --arg name "$dst_farm-$dst_inst" --arg udid "$new_udid" \
    '{instance:$inst, role:$role, farm:$farm, name:$name, udid:$udid}'
}
