# app.sh — app install/launch/terminate commands. Sourced by bin/farm.

cmd_install() {
  [ $# -ge 1 ] || { echo "usage: farm install <path/to/.app> [tgt…]" >&2; exit 1; }
  local app="$1"; shift
  [ -d "$app" ] || { echo "farm: no .app bundle at '$app'" >&2; exit 1; }

  # Terminate after installing so "install then launch" is deterministic:
  # simctl leaves the app running on some devices and not others, and a plain
  # launch against a running app is a no-op that leaves a stale screen up.
  local bundle=""
  bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist" 2>/dev/null) || bundle=""
  if [ -z "$bundle" ]; then
    echo "farm: warning — could not read CFBundleIdentifier from '$app/Info.plist';" >&2
    echo "      installing without terminating (install-then-launch is not deterministic)" >&2
  fi

  local targets; targets=$(targets_from_args "$@")
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }
  local role u
  for role in $targets; do
    u=$(resolve_or_die "$role")
    simctl install "$u" "$app"
    if [ -n "$bundle" ]; then
      simctl terminate "$u" "$bundle" 2>/dev/null || true
    fi
    echo "installed on $role" >&2
  done
  [ -n "$bundle" ] && echo "farm: $bundle terminated on all targets — 'farm launch $bundle' now starts a fresh process" >&2
  return 0
}

cmd_launch() {
  local fresh=0
  if [ "${1:-}" = "--fresh" ]; then fresh=1; shift; fi
  [ $# -ge 1 ] || { echo "usage: farm launch [--fresh] <bundle-id> [tgt…]" >&2; exit 1; }
  local bundle="$1"; shift
  local targets; targets=$(targets_from_args "$@")
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }
  local role u
  for role in $targets; do
    u=$(resolve_or_die "$role")
    if [ "$fresh" -eq 1 ]; then
      simctl terminate "$u" "$bundle" 2>/dev/null || true
    fi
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
