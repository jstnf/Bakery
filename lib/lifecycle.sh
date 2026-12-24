# lifecycle.sh — farm and device lifecycle commands (status, farms, add, rm,
# clean, up, boot, down, reset, serve, udid). Sourced by bin/farm.

cmd_status() {
  local ver; ver=$(baguette --version)
  local ephemerals; ephemerals=$(ephemeral_instances)
  if [ "${1:-}" = "--json" ]; then
    {
      for inst in $(standing_present); do emit_device_json "$inst" standing; done
      while IFS= read -r inst; do
        if [ -n "$inst" ]; then emit_device_json "$inst" ephemeral; fi
      done <<< "$ephemerals"
    } | jq -sc --arg baguette "$ver" --arg farm "$FARM" --arg set "$FARM_SET" \
          '{farm:$farm, baguette:$baguette, deviceSet:$set, devices:.}'
  else
    echo "farm '$FARM' — baguette $ver — set: $FARM_SET"
    printf '%-12s %-10s %-22s %-38s %-10s %-8s %s\n' INSTANCE TIER NAME UDID STATE SLIM TAGS
    for inst in $(standing_present); do print_device_row "$inst" standing; done
    while IFS= read -r inst; do
      if [ -n "$inst" ]; then print_device_row "$inst" ephemeral; fi
    done <<< "$ephemerals"
  fi
}

cmd_farms() {
  [ -d "$FARMS_ROOT" ] || { echo "no farms under $FARMS_ROOT" >&2; exit 0; }
  # This listing is routinely piped into `grep -q`/`head`, which close their
  # read end as soon as they're satisfied — often before every farm below has
  # been printed (e.g. matching farm 4 of 5). Without ignoring SIGPIPE here,
  # this function's next write after that hangup kills the whole `farm farms`
  # process (exit 141), and pipefail in the CALLER then reports the pipeline
  # as failed even though the reader already got the line it wanted.
  trap '' PIPE
  local d name js total booted marker
  for d in "$FARMS_ROOT"/*/; do
    [ -d "$d" ] || continue
    name=$(basename "$d")
    # Intentionally bypasses the simctl() wrapper (scoped to $FARM_SET) — this
    # enumerates every farm's set read-only, not just the current one.
    js=$(xcrun simctl --set "$d" list devices -j 2>/dev/null) || js='{"devices":{}}'
    # A non-zero exit isn't the only failure mode: under concurrent
    # CoreSimulatorService load, simctl can exit 0 with empty or truncated
    # stdout. Validate the VALUE is parseable JSON, not just the exit status.
    printf '%s' "$js" | jq . >/dev/null 2>&1 || js='{"devices":{}}'
    marker=""; [ "$name" = "$FARM" ] && marker="   ← current"
    if total=$(printf '%s' "$js" | jq '[.devices[][]] | length' 2>/dev/null) \
        && booted=$(printf '%s' "$js" | jq '[.devices[][] | select(.state=="Booted")] | length' 2>/dev/null); then
      printf '%-24s %2d device(s), %d booted%s\n' "$name" "$total" "$booted" "$marker" || true
    else
      printf '%-24s (device set unreadable)%s\n' "$name" "$marker" || true
    fi
  done
}

cmd_add() {
  [ $# -ge 1 ] || { echo "usage: farm add <role> [N] [--json]" >&2; exit 1; }
  local role="$1"; shift
  require_role "$role"
  local n=1 json=0
  if [ $# -gt 0 ] && [[ "$1" =~ ^[0-9]+$ ]]; then n="$1"; shift; fi
  if [ "${1:-}" = "--json" ]; then json=1; shift; fi
  [ $# -eq 0 ] || { echo "usage: farm add <role> [N] [--json]" >&2; exit 1; }
  mkdir -p "$FARM_SET"
  if [ -z "$(udid_for "${STANDING[0]}")" ]; then
    echo "farm: warning — standing matrix not created in farm '$FARM' (run 'farm up'); is FARM='$FARM' the farm you meant?" >&2
  fi

  local i k inst u
  for i in $(seq 1 "$n"); do
    # The free slot is looked up and filled in one turn, so that two adds never
    # land on the same one.
    turn_take "adding a $role to farm '$FARM'"
    k=2
    while [ -n "$(udid_for "$role-$k")" ]; do k=$((k + 1)); done
    inst="$role-$k"
    u=$(create_in_turn "$inst") || { echo "farm: could not create $inst" >&2; exit 1; }
    turn_give
    boot_device "$FARM_SET" "$u" "$(name_for "$inst")"
    if [ "$json" -eq 1 ]; then
      jq -nc --arg inst "$inst" --arg role "$role" --arg name "$(name_for "$inst")" \
        --arg udid "$u" --arg state "$(state_for "$inst")" \
        '{instance:$inst, role:$role, name:$name, udid:$udid, state:$state}'
    fi
  done
}

cmd_rm() {
  local standing=0
  if [ "${1:-}" = "--standing" ]; then standing=1; shift; fi

  if [ "$standing" -eq 1 ] && [ $# -ne 1 ]; then
    echo "farm: --standing takes exactly one instance — it destroys a standing" >&2
    echo "      device, so name it explicitly." >&2
    exit 1
  fi
  [ $# -ge 1 ] || { echo "usage: farm rm <instance…>   |   farm rm --standing <instance>" >&2; exit 1; }

  local t inst u
  for t in "$@"; do
    inst=$(instance_of "$t")
    require_instance "$inst"
    if is_standing "$inst"; then
      if [ "$standing" -eq 0 ]; then
        echo "farm: refusing to rm standing device '$inst' — pass --standing to destroy" >&2
        echo "      it (then 'farm clone' or 'farm up' to refill the slot), or use" >&2
        echo "      'farm reset' to empty the whole set." >&2
        exit 1
      fi
    elif [ "$standing" -eq 1 ]; then
      echo "farm: '$inst' is not a standing device — drop --standing" >&2
      exit 1
    fi
    u=$(udid_for "$inst")
    [ -n "$u" ] || { echo "farm: no device '$inst' in farm '$FARM'" >&2; exit 1; }
    shutdown_device "$FARM_SET" "$u" "$(name_for "$inst")"
    simctl delete "$u"
    tags_delete "$u"; slim_forget "$FARM_SET" "$u"
    echo "deleted $inst ($u)" >&2
  done
}

cmd_clean() {
  [ $# -eq 0 ] || { echo "usage: farm clean" >&2; exit 1; }
  local count=0 name udid
  while IFS=$'\t' read -r name udid; do
    [ -n "$name" ] || continue
    is_standing "$(instance_of "$name")" && continue
    shutdown_device "$FARM_SET" "$udid" "$name"
    simctl delete "$udid"
    tags_delete "$udid"; slim_forget "$FARM_SET" "$udid"
    echo "cleaned $name ($udid)" >&2
    count=$((count + 1))
  done < <(all_devices_tsv)
  echo "farm '$FARM': $count ephemeral device(s) removed" >&2
}

cmd_up() {   # [opt-in role…] — e.g. `farm up duo` also creates <farm>-duo
  local r e extra=()
  for r in "$@"; do
    require_role "$r"
    is_optional_standing "$r" \
      || { echo "farm: '$r' is not an opt-in standing role (opt-in: ${OPTIONAL_STANDING[*]}); core roles are always brought up" >&2; exit 1; }
    extra+=("$r")
  done
  mkdir -p "$FARM_SET"
  # Opt-in roles already in the set are booted too; named ones are created.
  local roles=("${STANDING[@]}")
  for r in "${OPTIONAL_STANDING[@]}"; do
    if [ -n "$(udid_for "$r")" ]; then roles+=("$r"); continue; fi
    for e in ${extra[@]+"${extra[@]}"}; do
      if [ "$e" = "$r" ]; then roles+=("$r"); fi
    done
  done
  for role in "${roles[@]}"; do
    local u; u=$(ensure_created "$role")
    [ -n "$u" ] || { echo "farm: failed to create $role" >&2; exit 1; }
    boot_device "$FARM_SET" "$u" "$(name_for "$role")"
  done
  if baguette lifetime 2>/dev/null | grep -q "shuts the device down"; then
    echo "note: Simulator.app lifetime would shut devices down on quit;" >&2
    echo "      run 'baguette lifetime --detach' (machine-wide) to keep the farm up." >&2
  fi
  cmd_status
}

cmd_boot() {   # boots only what it is given; creates a missing standing device
  [ $# -ge 1 ] || { echo "usage: farm boot <target…>" >&2; exit 1; }
  local t inst u insts=()
  # Every target is checked before anything is created or booted.
  for t in "$@"; do
    inst=$(instance_of "$t")
    require_instance "$inst"
    is_standing "$inst" || resolve_or_die "$inst" >/dev/null
    insts+=("$inst")
  done
  mkdir -p "$FARM_SET"
  for inst in "${insts[@]}"; do
    u=$(ensure_created "$inst")
    [ -n "$u" ] || { echo "farm: failed to create $inst" >&2; exit 1; }
    boot_device "$FARM_SET" "$u" "$(name_for "$inst")"
    echo "$u"
  done
}

shutdown_all() {   # one device at a time
  local name udid
  while IFS=$'\t' read -r name udid; do
    if [ -n "$name" ]; then shutdown_device "$FARM_SET" "$udid" "$name"; fi
  done < <(all_devices_tsv)
}

cmd_down() {
  if [ $# -gt 0 ] && ! { [ $# -eq 1 ] && [ "$1" = "--clean" ]; }; then
    echo "usage: farm down [--clean]" >&2; exit 1
  fi
  [ "${1:-}" = "--clean" ] && cmd_clean
  shutdown_all
  echo "farm '$FARM' shut down (standing devices kept)" >&2
}

cmd_reset() {
  mkdir -p "$FARM_SET"
  shutdown_all
  simctl delete all
  rm -rf "$FARM_SET/.tags" "$FARM_SET/.slim"
  echo "farm set emptied" >&2
  for role in "${STANDING[@]}"; do ensure_created "$role" >/dev/null; done
  echo "matrix recreated (not booted — run 'farm up'; opt-in roles such as duo need 'farm up duo')" >&2
}

cmd_serve() {
  local port="${FARM_PORT:-8421}" mode="fg" pidfile="$FARM_SET/.serve.pid"
  case "${1:-}" in
    --detach) mode="detach" ;;
    --stop)   mode="stop" ;;
    "")       ;;
    *) echo "usage: farm serve [--detach|--stop]" >&2; exit 1 ;;
  esac

  if [ "$mode" = "stop" ]; then
    if [ -f "$pidfile" ]; then
      local pid; pid=$(cat "$pidfile")
      if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true; rm -f "$pidfile"
        echo "farm: serve (pid $pid) stopped" >&2; exit 0
      fi
      rm -f "$pidfile"
      echo "farm: removed stale pidfile (pid $pid not running)" >&2; exit 0
    fi
    if lsof -ti ":${port}" >/dev/null 2>&1; then
      echo "farm: no pidfile; port ${port} held by pid $(lsof -ti ":${port}" | head -1) (not started with --detach?)" >&2
    else
      echo "farm: no pidfile and port ${port} is free — nothing to stop" >&2
    fi
    exit 1
  fi

  # Pre-flight: device names collide across farms by design, so a healthy
  # server on this port is NOT proof it serves THIS farm — only UDIDs are.
  local server_json
  if server_json=$(curl -sf --max-time 5 "http://localhost:${port}/simulators.json"); then
    local ours=""
    for role in "${STANDING[@]}"; do
      local u; u=$(udid_for "$role"); [ -n "$u" ] && ours="$ours $u"
    done
    local matched=0 total=0
    for u in $ours; do
      total=$((total + 1))
      printf '%s' "$server_json" | jq -e --arg u "$u" \
        '[.. | objects | select(.udid? == $u)] | length > 0' >/dev/null && matched=$((matched + 1))
    done
    if [ "$total" -gt 0 ] && [ "$matched" -eq "$total" ]; then
      echo "farm: already serving farm '$FARM' — http://localhost:${port}/farm" >&2
      exit 0
    fi
    echo "farm: port ${port} is serving a DIFFERENT device set — not farm '$FARM' (${matched}/${total} of its UDIDs found)." >&2
    echo "      Retry with FARM_PORT=$((port + 1)) farm serve" >&2
    exit 1
  fi
  if lsof -ti ":${port}" >/dev/null 2>&1; then
    echo "farm: port ${port} is in use but didn't answer /simulators.json within 5s —" >&2
    echo "      either a non-farm process or a saturated farm server. Check: lsof -nP -i :${port}" >&2
    echo "      To serve this farm elsewhere: FARM_PORT=$((port + 1)) farm serve" >&2
    exit 1
  fi

  if [ "$mode" = "detach" ]; then
    nohup baguette serve --device-set "$FARM_SET" --port "$port" >/dev/null 2>&1 &
    local pid=$!
    disown
    echo "$pid" > "$pidfile"
    local i
    for i in $(seq 1 20); do
      if curl -sf --max-time 1 "http://localhost:${port}/simulators.json" >/dev/null; then
        echo "farm '$FARM' view: http://localhost:${port}/farm (pid $pid, detached)" >&2
        exit 0
      fi
      sleep 0.5
    done
    kill "$pid" 2>/dev/null || true; rm -f "$pidfile"
    echo "farm: detached serve did not answer within 10s — killed" >&2
    exit 1
  fi

  echo "farm '$FARM' view: http://localhost:${port}/farm" >&2
  exec baguette serve --device-set "$FARM_SET" --port "$port"
}

cmd_udid() {
  [ $# -eq 1 ] || { echo "usage: farm udid <role|instance|full-name>" >&2; exit 1; }
  local inst; inst=$(instance_of "$1")
  require_instance "$inst"
  resolve_or_die "$inst"
}
