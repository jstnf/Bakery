# slim.sh — which of a farm's devices are slim (bin/farm-slim). Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail`.
#
# A farm records what each device it makes should be, and sets the override
# file from that record before every boot: /private/var/tmp, where CoreSimulator
# keeps the file, does not outlive a restart of the Mac. A device with no record
# was made by something else and is left as it is.

slim_record() { echo "$1/.slim/$2"; }   # $1 = device set path, $2 = udid

slim_wish() { cat "$(slim_record "$1" "$2")" 2>/dev/null || true; }   # slim, stock or empty

slim_state() { "$FARM_ROOT/bin/farm-slim" state "$1"; }   # $1 = udid → slim, partial or stock

slim_set_wish() {   # $1 = device set path, $2 = udid, $3 = slim|stock
  mkdir -p "$1/.slim"
  echo "$3" > "$(slim_record "$1" "$2")"
}

slim_new_device() {   # $1 = device set path, $2 = udid; right after a create or a clone
  case "${FARM_STOCK:-0}" in
    0) slim_set_wish "$1" "$2" slim ;;
    *) slim_set_wish "$1" "$2" stock ;;
  esac
  slim_apply "$1" "$2"
}

slim_apply() {   # $1 = device set path, $2 = udid; the device is shut down
  local wish; wish=$(slim_wish "$1" "$2")
  case "$wish" in
    slim)  "$FARM_ROOT/bin/farm-slim" on "$2" >/dev/null ;;
    stock) "$FARM_ROOT/bin/farm-slim" off "$2" >/dev/null ;;
  esac || echo "farm: warning — could not make $2 $wish; it boots as it is" >&2
}

slim_confirm() {   # $1 = udid, $2 = name, $3 = what its file says; the device is booted
  [ "$3" = slim ] || return 0
  local really
  really=$("$FARM_ROOT/bin/farm-slim" status "$1" --json 2>/dev/null | jq -r .state) || true
  if [ -n "$really" ] && [ "$really" != slim ]; then
    echo "farm: warning — $2 was set slim and came up $really: its runtime may ignore the file" >&2
  fi
}

slim_shown() {   # $1 = device set path, $2 = udid, $3 = simctl state → for `farm status`
  [ -n "$2" ] || return 0
  local now; now=$(slim_state "$2")
  # Only a farm boot writes the file again after a restart of the Mac.
  if [ "$now" != slim ] && [ "$3" = Shutdown ] && [ "$(slim_wish "$1" "$2")" = slim ]; then
    now=pending
  fi
  echo "$now"
}

slim_forget() { if [ -n "$2" ]; then rm -f "$(slim_record "$1" "$2")"; fi; }   # device set path, udid

cmd_slim() {
  local verb="${1:-}" target inst udid
  if [ $# -gt 0 ]; then shift; fi
  case "$verb" in on|off|status) ;; *) verb="" ;; esac
  if [ -z "$verb" ] || { [ "$verb" != status ] && [ $# -ne 1 ]; }; then
    echo "usage: farm slim on|off <target>   |   farm slim status [target…] [--json]" >&2; exit 1
  fi
  if [ "$verb" = status ]; then
    local json="" targets=() listed
    for target in "$@"; do
      if [ "$target" = --json ]; then json=--json; else targets+=("$target"); fi
    done
    listed=$(targets_from_args ${targets[@]+"${targets[@]}"})
    for inst in $listed; do
      udid=$(resolve_or_die "$inst")
      if [ -n "$json" ]; then
        "$FARM_ROOT/bin/farm-slim" status "$udid" --json | jq -c --arg i "$inst" '{instance:$i} + .'
      else
        printf '%-12s %s\n' "$inst" "$("$FARM_ROOT/bin/farm-slim" status "$udid")"
      fi
    done
    return 0
  fi
  inst=$(instance_of "$1"); require_instance "$inst"
  udid=$(resolve_or_die "$inst")
  local wish=slim; if [ "$verb" = off ]; then wish=stock; fi
  slim_set_wish "$FARM_SET" "$udid" "$wish"
  if [ "$(state_in_set "$FARM_SET" "$udid")" = Shutdown ]; then
    slim_apply "$FARM_SET" "$udid"
    echo "$inst is $wish from its next boot" >&2
  else
    echo "$inst is booted and stays as it is; it is $wish from its next boot by farm" >&2
  fi
}
