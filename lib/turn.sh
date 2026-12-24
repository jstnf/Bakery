# turn.sh — one boot, shutdown, create or clone at a time on the whole Mac.
# Sourced, never executed: no shebang, no `set -euo pipefail`.
#
# Every farm shares one lock, held for a single operation and not for a whole
# command, so two sessions bringing farms up take turns device by device. The
# cost of a boot is the minute after it, so the next operation also waits out
# a gap that starts with the last boot. Load is not looked at: builds alone can
# hold it high, and then nobody could boot.
#
# The lock is flock(2) through lockf(1), on file descriptor 9. The kernel
# drops it when its holder dies, however it dies, so there is no stale lock to
# reap. A boot command still running when `farm` is killed inherits the
# descriptor and keeps the lock until it ends, which `bounded` limits.

TURN_LOCK="$FARMS_ROOT/.turn.lock"       # what is locked; never deleted
TURN_HOLDER="$FARMS_ROOT/.turn.holder"   # who holds it, for the waiting message
TURN_NEXT="$FARMS_ROOT/.turn.next"       # epoch second before which nothing starts

# Seconds. Measured on an 18-core Mac: boots 33 s (slim) and 64 s (stock) apart
# kept the load average under 17, stock shutdowns 20 s apart under 34, and slim
# shutdowns hardly showed.
SLIM_BOOT_GAP="${FARM_SLIM_BOOT_GAP:-30}"
STOCK_BOOT_GAP="${FARM_STOCK_BOOT_GAP:-60}"
SLIM_SHUTDOWN_GAP="${FARM_SLIM_SHUTDOWN_GAP:-5}"
STOCK_SHUTDOWN_GAP="${FARM_STOCK_SHUTDOWN_GAP:-20}"
OPERATION_LIMIT="${FARM_OPERATION_LIMIT:-300}"

load_now() { sysctl -n vm.loadavg | awk '{print $2}'; }

bounded() {   # run a command, ended after OPERATION_LIMIT seconds (macOS has no timeout(1))
  perl -e 'alarm shift; exec @ARGV or die "farm: cannot run $ARGV[0]: $!\n"' "$OPERATION_LIMIT" "$@"
}

turn_holder() {   # "farm 'x' (pid 12), booting x-iphone for 9s"
  local pid farm since what
  IFS=$'\t' read -r pid farm since what 2>/dev/null < "$TURN_HOLDER" || true
  if [ -z "${what:-}" ]; then echo "another farm command"; return 0; fi
  echo "farm '$farm' (pid $pid), $what for $(( $(date +%s) - since ))s"
}

turn_take() {   # $1 = what for, e.g. "booting mine-iphone"
  mkdir -p "$FARMS_ROOT"
  exec 9>>"$TURN_LOCK"
  if ! lockf -s -t 1 9; then
    echo "farm: waiting for a turn, $1 — held by $(turn_holder); load $(load_now)" >&2
    until lockf -s -t 30 9; do
      echo "farm: still waiting, $1 — held by $(turn_holder); load $(load_now)" >&2
    done
  fi
  printf '%s\t%s\t%s\t%s\n' "$$" "$FARM" "$(date +%s)" "$1" > "$TURN_HOLDER"
  local next wait
  next=$(cat "$TURN_NEXT" 2>/dev/null) || true
  case "$next" in ""|*[!0-9]*) next=0 ;; esac
  wait=$((next - $(date +%s)))
  # A clock set back must not hold every session up.
  if [ "$wait" -gt "$STOCK_BOOT_GAP" ]; then wait="$STOCK_BOOT_GAP"; fi
  if [ "$wait" -gt 0 ]; then
    echo "farm: ${wait}s to let the last boot or shutdown settle, then $1" >&2
    sleep "$wait" 9>&-   # an orphaned sleep must not keep the lock
  fi
}

turn_gap() {   # $1 = seconds from now during which nothing else starts
  echo $(( $(date +%s) + $1 )) > "$TURN_NEXT"
}

turn_give() {   # safe to call when the lock is not held
  # Unlocked outright, because closing the descriptor would leave the lock with
  # any child that inherited it.
  perl -e 'open(my $f, ">&=", 9) and flock($f, 8)' 2>/dev/null || true
  exec 9>&-
}

gap_for() {   # $1 = boot|shutdown, $2 = slim|partial|stock → seconds
  case "$1:$2" in
    boot:slim)     echo "$SLIM_BOOT_GAP" ;;
    boot:*)        echo "$STOCK_BOOT_GAP" ;;
    shutdown:slim) echo "$SLIM_SHUTDOWN_GAP" ;;
    *)             echo "$STOCK_SHUTDOWN_GAP" ;;
  esac
}

state_in_set() {   # $1 = device set path, $2 = udid → simctl's state or empty
  xcrun simctl --set "$1" list devices -j 2>/dev/null \
    | jq -r --arg u "$2" '[.devices[][] | select(.udid == $u) | .state] | first // empty' || true
}

boot_device() {   # $1 = device set path, $2 = udid, $3 = name; a no-op when booted
  if [ "$(state_in_set "$1" "$2")" = Booted ]; then return 0; fi
  turn_take "booting $3"
  local rc=0
  if [ "$(state_in_set "$1" "$2")" != Booted ]; then boot_in_turn "$@" || rc=$?; fi
  turn_give
  return "$rc"
}

boot_in_turn() {   # as boot_device, for a caller that has the turn and a shut-down device
  slim_apply "$1" "$2"
  local kind rc=0; kind=$(slim_state "$2")
  echo "booting $3 ($kind, headless)…" >&2
  turn_gap "$(gap_for boot "$kind")"   # before the boot, so it stands if this process is killed
  bounded baguette boot --udid "$2" --device-set "$1" >&2 || rc=$?
  if [ "$rc" -eq 0 ]; then
    bounded xcrun simctl --set "$1" bootstatus "$2" >/dev/null 2>&1 || true
    slim_confirm "$2" "$3" "$kind"
  else
    echo "farm: $3 did not boot (exit $rc)" >&2
  fi
  return "$rc"
}

shutdown_device() {   # $1 = device set path, $2 = udid, $3 = name; a no-op when shut down
  if [ "$(state_in_set "$1" "$2")" = Shutdown ]; then return 0; fi
  turn_take "shutting down $3"
  shutdown_in_turn "$1" "$2"
  turn_give
}

shutdown_in_turn() {   # $1 = device set path, $2 = udid; the caller has the turn
  bounded xcrun simctl --set "$1" shutdown "$2" 2>/dev/null || true
  turn_gap "$(gap_for shutdown "$(slim_state "$2")")"
}

cmd_locked() {   # for tools that boot simulators of their own
  local kind="${1:-}"
  case "$kind" in boot|shutdown|create) shift ;; *) kind="" ;; esac
  if [ -z "$kind" ] || [ "${1:-}" != "--" ] || [ $# -lt 2 ]; then
    echo "usage: farm locked <boot|shutdown|create> -- <command…>" >&2; exit 1
  fi
  shift
  local udid slim=stock rc=0
  udid=$(printf '%s\n' "$*" | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -1) || true
  if [ -n "$udid" ]; then slim=$(slim_state "$udid"); fi
  turn_take "$kind ${udid:-$1}"
  if [ "$kind" = boot ]; then turn_gap "$(gap_for boot "$slim")"; fi
  bounded "$@" || rc=$?
  if [ "$kind" = shutdown ]; then turn_gap "$(gap_for shutdown "$slim")"; fi
  turn_give
  exit "$rc"
}
