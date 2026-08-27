# app.sh — app install/launch/terminate commands. Sourced by bin/farm.

cmd_install() {
  [ $# -ge 1 ] || { echo "usage: farm install <path/to/.app> [role…]" >&2; exit 1; }
  local app="$1"; shift
  [ -d "$app" ] || { echo "farm: no .app bundle at '$app'" >&2; exit 1; }
  local targets; targets=$(targets_from_args "$@")
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }
  for role in $targets; do
    local u; u=$(resolve_or_die "$role")
    simctl install "$u" "$app"
    echo "installed on $role" >&2
  done
}

cmd_launch() {
  [ $# -ge 1 ] || { echo "usage: farm launch <bundle-id> [role…]" >&2; exit 1; }
  local bundle="$1"; shift
  local targets; targets=$(targets_from_args "$@")
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }
  for role in $targets; do
    local u; u=$(resolve_or_die "$role")
    simctl launch "$u" "$bundle" >&2
    echo "launched on $role" >&2
  done
}

cmd_terminate() {
  [ $# -ge 1 ] || { echo "usage: farm terminate <bundle-id> [role…]" >&2; exit 1; }
  local bundle="$1"; shift
  local targets; targets=$(targets_from_args "$@")
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }
  for role in $targets; do
    local u; u=$(resolve_or_die "$role")
    simctl terminate "$u" "$bundle" 2>/dev/null || true
    echo "terminated on $role" >&2
  done
}
