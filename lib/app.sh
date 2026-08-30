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

# _console_filter — reads simctl's raw `--console-pty` stream on stdin, writes
# only genuine app output to stdout. $1 = bundle id.
#
# Two pty artifacts are scrubbed here so no caller has to re-derive this
# filter (this is the whole point of the feature — see lib/app.sh history /
# the launch-argv report):
#   1. CRLF: the pty line discipline appends \r to every line. `read -r`
#      leaves it on the end of the captured line (it is not a field
#      separator), so it is trimmed explicitly with a suffix removal.
#   2. The confirmation line: on success simctl itself (not the app) prints
#      exactly "<bundle-id>: <pid>" to the same stream. It is dropped, but
#      anchored to the WHOLE line — bundle id, ": ", then digits, and
#      nothing else — rather than just a leading-bundle-id prefix match.
#      A prefix match would also eat a legitimate app log line that happens
#      to start with its own bundle id, which is a common namespaced-logging
#      convention; requiring the rest of the line to be exactly a pid rules
#      that out. Apple restricts bundle ids to alnum/hyphen/period, so the
#      only regex metacharacter that needs escaping is '.'.
#
# This function unconditionally `return 0`s. It sits as the last stage of a
# pipeline (`simctl launch --console-pty ... | _console_filter "$bundle"`)
# under this script's `set -e -o pipefail`. If the app's ONLY output is the
# confirmation line (a silent app), every input line is filtered and a
# grep-shaped last stage would exit 1, and pipefail would abort the whole
# command as if launch had failed — it didn't; there was just nothing to
# print. Because pipefail takes the RIGHTMOST non-zero exit status, and this
# stage always exits 0, `simctl launch`'s own exit status (the pipeline's
# first stage) still comes through uncorrupted, so a genuine launch failure
# still aborts the script via `set -e` as intended.
_console_filter() {
  local bundle="$1" esc line
  esc=${bundle//./\\.}
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    [ -n "$line" ] || continue
    [[ "$line" =~ ^${esc}:\ [0-9]+$ ]] && continue
    printf '%s\n' "$line"
  done
  return 0
}

cmd_launch() {
  local fresh=0 console=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --fresh)   fresh=1; shift ;;
      --console) console=1; shift ;;
      *) break ;;
    esac
  done
  [ $# -ge 1 ] || { echo "usage: farm launch [--fresh] [--console] <bundle-id> [tgt…] [-- <argv…>]" >&2; exit 1; }
  local bundle="$1"; shift

  # Everything after a literal `--` is the app's own launch argv, forwarded
  # verbatim to `simctl launch` (which accepts trailing app args after the
  # bundle id); everything before it is device targets, same as always.
  local -a tgt_args=() app_args=()
  local seen_dashdash=0
  while [ $# -gt 0 ]; do
    if [ "$seen_dashdash" -eq 0 ] && [ "$1" = "--" ]; then
      seen_dashdash=1; shift; continue
    fi
    if [ "$seen_dashdash" -eq 1 ]; then
      app_args+=("$1")
    else
      tgt_args+=("$1")
    fi
    shift
  done

  # "${arr[@]}" on an empty array aborts under this script's `set -u` on
  # bash 3.2 ("unbound variable") — confirmed directly against
  # /bin/bash 3.2.57 on this machine, not merely asserted. Both arrays above
  # are legitimately empty (no explicit targets; no `-- argv`), so every
  # expansion of them below uses the `${arr[@]+"${arr[@]}"}` form, which is
  # the bash-3.2-safe idiom: it expands to zero words when the array is
  # empty instead of one spurious empty-string word (as "${arr[@]:-}" would)
  # or an outright abort.
  local targets; targets=$(targets_from_args "${tgt_args[@]+"${tgt_args[@]}"}")
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }

  if [ "$console" -eq 1 ]; then
    # Counted with a plain loop, not `wc -l`/`grep -c` on a pipe: this
    # script runs under pipefail, and a bare pipe assignment is one more
    # instance of the "X=$(cmd | ...) aborts on pipeline failure" hazard
    # for no benefit here.
    local n=0 _t
    for _t in $targets; do n=$((n + 1)); done
    if [ "$n" -ne 1 ]; then
      echo "farm: --console requires exactly one target device (resolved $n) — interleaved output from multiple devices is unreadable and the failure mode would be confusing; pass a single role/instance to narrow it" >&2
      exit 1
    fi
  fi

  local role u
  for role in $targets; do
    u=$(resolve_or_die "$role")
    if [ "$fresh" -eq 1 ]; then
      simctl terminate "$u" "$bundle" 2>/dev/null || true
    fi
    if [ "$console" -eq 1 ]; then
      simctl launch --console-pty "$u" "$bundle" "${app_args[@]+"${app_args[@]}"}" \
        | _console_filter "$bundle"
    else
      simctl launch "$u" "$bundle" "${app_args[@]+"${app_args[@]}"}" >&2
      echo "launched on $role" >&2
    fi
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
