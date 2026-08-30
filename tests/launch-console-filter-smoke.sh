#!/bin/bash
# launch-console-filter-smoke.sh — fast checks of the `farm launch --console`
# pty-output filter (_console_filter in lib/app.sh): CRLF stripping, blank-line
# dropping, and dropping simctl's own "<bundle-id>: <pid>" confirmation line
# without eating a legitimate app line that merely starts with the bundle id.
# Creates NO simulators; sources lib/app.sh directly and pipes synthetic
# fixtures through the real function used by `cmd_launch --console`.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
fails=0

# lib/app.sh is sourced (not executed) and has no dependency on lib/common.sh
# at parse time, but cmd_launch (not exercised here) does — source common.sh
# too so this matches how bin/farm actually loads it, in case that ever
# changes. Neither module sets shell options or touches a real farm.
. "$REPO/lib/common.sh"
. "$REPO/lib/app.sh"

check_eq() {  # $1 = description, $2 = actual, $3 = expected
  if [ "$2" = "$3" ]; then
    echo "ok: $1"
  else
    echo "FAIL: $1"
    echo "  expected: $(printf '%q' "$3")"
    echo "  actual:   $(printf '%q' "$2")"
    fails=$((fails + 1))
  fi
}

# --- fixture 1: CRLF + blank line + confirmation line, mixed with real output
fixture1=$'first line\r\nsecond line\r\n\r\ncom.example.app: 12345\r\nthird line\r\n'
actual1=$(printf '%s' "$fixture1" | _console_filter "com.example.app")
expected1=$'first line\nsecond line\nthird line'
check_eq "CRLF stripped, blank line dropped, confirmation line dropped" "$actual1" "$expected1"

# --- fixture 2: confirmation line is the ONLY output (silent app). This is
# the pipefail hazard case: every input line is filtered, and a naive
# grep-shaped last stage would exit 1, which under this repo's pipefail
# would abort the whole `farm launch --console` command as a false failure.
fixture2=$'com.example.app: 999\r\n'
out2=$(printf '%s' "$fixture2" | _console_filter "com.example.app"; echo "rc=$?")
check_eq "all-filtered input still exits 0 (no false pipefail abort)" "$out2" "rc=0"
actual2=$(printf '%s' "$fixture2" | _console_filter "com.example.app")
check_eq "all-filtered input produces no output" "$actual2" ""

# --- fixture 3: a legitimate app line that starts with the bundle id but is
# NOT the confirmation line (a namespaced-logging convention) must survive —
# this is the anchoring precision the filter has to get right.
fixture3=$'com.example.app: user tapped snapshot button\r\ncom.example.app: 42\r\n'
actual3=$(printf '%s' "$fixture3" | _console_filter "com.example.app")
expected3='com.example.app: user tapped snapshot button'
check_eq "bundle-id-prefixed app log line is NOT eaten; only the exact pid line is" "$actual3" "$expected3"

# --- fixture 4: a bundle id containing '.' must not act as a regex wildcard
# — "comXexampleXapp: 7" must not be treated as a confirmation line for
# bundle id "com.example.app".
fixture4=$'comXexampleXapp: 7\r\n'
actual4=$(printf '%s' "$fixture4" | _console_filter "com.example.app")
expected4='comXexampleXapp: 7'
check_eq "bundle id's literal dots are not regex wildcards" "$actual4" "$expected4"

echo
if [ "$fails" -eq 0 ]; then echo "launch-console-filter-smoke: ALL OK"; else
  echo "launch-console-filter-smoke: $fails FAILURE(S)"; exit 1; fi
