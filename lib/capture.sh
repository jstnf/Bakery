# capture.sh — screen recording and timed frame extraction. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail`.
#
# Why this wraps simctl io recordVideo rather than baguette stream: at baguette
# 0.1.85 `stream` emits its multipart header and then zero frames
# (docs/upstream/07-stream-emits-no-frames.md). recordVideo works, but takes a
# HOST-level lock that is not farm-scoped — hence the pidfile discipline below.

record_lockfile() { echo "$FARM_SET/.record.$1.pid"; }   # $1 = udid

# now_s() lives in lib/common.sh (shared with lib/wait.sh) — see it there.

# EXIT-trap cleanup for cmd_record. Uses script-global (NOT local) state —
# same pattern as lib/state.sh's clone_cleanup/_CLONE_SRC_STATE — so it works
# correctly however cmd_record's process ends: normal completion, an
# explicit `exit N`, or set -e aborting mid-function on an unguarded failure
# (e.g. `sleep "$secs"` on bad input, or a failing command substitution like
# `ptref=$(reference_points_for "$role")`). Without this, any of those left
# the pidfile behind naming a device we were STILL ACTIVELY RECORDING —
# every later `farm record` against that device then refused forever, and
# the abandoned recorder ran unbounded (the exact bug fixed below, reached
# through a different door).
_record_cleanup() {
  if [ -n "${_RECORD_RPID:-}" ]; then
    local child
    child=$(pgrep -P "$_RECORD_RPID" 2>/dev/null | head -1) || true
    if [ -n "$child" ]; then
      kill -INT "$child" 2>/dev/null || true
    fi
    kill -INT "$_RECORD_RPID" 2>/dev/null || true
    wait "$_RECORD_RPID" 2>/dev/null || true
  fi
  if [ -n "${_RECORD_LOCK:-}" ]; then
    rm -f "$_RECORD_LOCK"
  fi
  true
}

cmd_record() {
  [ $# -ge 1 ] || { echo "usage: farm record <target> -o <dir> [--for <seconds>] [--tap <x,y>] [--frames <ms,…>]" >&2; exit 1; }
  local target="$1"; shift
  local outdir="" secs=3 tapxy="" frames=""

  while [ $# -gt 0 ]; do
    case "$1" in
      -o|--output)
        [ $# -ge 2 ] || { echo "farm: -o needs a directory" >&2; exit 1; }
        outdir="$2"; shift 2 ;;
      --for)
        [ $# -ge 2 ] || { echo "farm: --for needs a number of seconds" >&2; exit 1; }
        # Accept plain integers or decimals (e.g. `2` or `1.5`) — sleep(1) on
        # macOS accepts fractional seconds and the rest of this codebase
        # already uses decimal literals (e.g. the 1.2s spin-up sleep below),
        # so a caller asking for a sub-second window is legitimate. Anything
        # else (empty, a unit suffix, negative, multiple dots) is rejected
        # HERE, before a lock is ever taken or a recorder ever started —
        # letting a bad value reach `sleep "$secs"` is exactly the C2 leak
        # this task's review caught (set -e abort mid-recording, pidfile
        # left behind naming a still-live recorder).
        if ! [[ "$2" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
          echo "farm: --for must be a positive number of seconds, e.g. 2 or 1.5 (got '$2')" >&2
          exit 1
        fi
        secs="$2"; shift 2 ;;
      --tap)
        [ $# -ge 2 ] || { echo "farm: --tap needs x,y" >&2; exit 1; }
        case "$2" in
          [0-9]*,[0-9]*) tapxy="$2" ;;
          *) echo "farm: --tap needs x,y (got '$2')" >&2; exit 1 ;;
        esac
        shift 2 ;;
      --frames)
        [ $# -ge 2 ] || { echo "farm: --frames needs a list of millisecond offsets" >&2; exit 1; }
        case "$2" in
          *[!0-9,]*|""|,*|*,) echo "farm: --frames must be a comma-separated list of millisecond offsets (got '$2')" >&2; exit 1 ;;
        esac
        # Reject leading zeros ("007") per-offset: they pass the charset
        # check above but python3 rejects them as a syntax error in the
        # f-string arithmetic below ("leading zeros in decimal integer
        # literals are not permitted"), which would otherwise abort the
        # whole command with no JSON and no verdict. Caught here, at parse
        # time, with a clear message — not discovered mid-recording.
        local _fm
        for _fm in $(printf '%s' "$2" | tr ',' ' '); do
          if ! [[ "$_fm" =~ ^(0|[1-9][0-9]*)$ ]]; then
            echo "farm: --frames offsets must not have leading zeros (got '$_fm' in '$2')" >&2
            exit 1
          fi
        done
        frames="$2"
        shift 2 ;;
      *) echo "farm: unknown record option '$1'" >&2; exit 1 ;;
    esac
  done
  [ -n "$outdir" ] || { echo "farm: record needs -o <dir>" >&2; exit 1; }

  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local role; role=$(role_of "$inst")
  local u; u=$(resolve_or_die "$inst")
  # Resolved before the recorder starts: on a foldable it costs a describe-ui
  # read and can refuse, and neither belongs inside the recorded window.
  local ptref=""
  if [ -n "$tapxy" ]; then
    ptref=$(tap_space_for "$role" "$u") \
      || { echo "farm: $inst reports no fold state the farm knows — run 'farm fold $inst <state>' first" >&2; exit 2; }
  fi

  mkdir -p "$outdir"
  local mov="$outdir/out.mov"
  local lock; lock=$(record_lockfile "$u")

  # Our own lock: alive means this farm is already recording this device;
  # dead means a previous run of ours died and left the pidfile behind.
  if [ -f "$lock" ]; then
    local old; old=$(cat "$lock" 2>/dev/null)
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
      echo "farm: farm '$FARM' is already recording $inst (pid $old) — refusing" >&2
      exit 1
    fi
    echo "farm: reaping our own stale record lock (pid ${old:-?} is gone)" >&2
    rm -f "$lock"
  fi

  local t0; t0=$(now_s)
  simctl io "$u" recordVideo --force --codec h264 "$mov" >"$outdir/record.log" 2>&1 &
  local rpid=$!
  echo "$rpid" > "$lock"

  # Arm the safety net BEFORE anything else can fail: from this line on,
  # however cmd_record's process ends, _record_cleanup stops the recorder
  # and removes the lock. See its own comment above for why this can't just
  # be "clean up at the end of the function" the way the rest of this
  # codebase's happy-path cleanup usually works.
  _RECORD_RPID="$rpid"
  _RECORD_LOCK="$lock"
  trap _record_cleanup EXIT

  # recordVideo needs ~1s of spin-up, and it captures whatever is already on
  # screen during it — expect lead-in frames from before your trigger.
  sleep 1.2

  if ! kill -0 "$rpid" 2>/dev/null; then
    if grep -qi "already in progress" "$outdir/record.log" 2>/dev/null; then
      echo "farm: the HOST recording lock is held and it is NOT ours — another" >&2
      echo "      session or farm is recording. Not force-clearing it. Wait, or" >&2
      echo "      ask the human who owns that session." >&2
      exit 1
    fi
    echo "farm: recorder exited immediately — see $outdir/record.log" >&2
    exit 3
  fi

  local tap_offset=0
  if [ -n "$tapxy" ]; then
    local x="${tapxy%,*}" y="${tapxy#*,}"
    local t1; t1=$(now_s)
    baguette tap --udid "$u" --device-set "$FARM_SET" --x "$x" --y "$y" \
      --width "${ptref%x*}" --height "${ptref#*x}" >/dev/null 2>&1 \
      || echo "farm: warning — baguette tap failed mid-recording" >&2
    tap_offset=$(python3 -c "print(f'{$t1 - $t0:.3f}')")
  fi

  sleep "$secs"

  # Deliberate stop: same mechanics as _record_cleanup (find the real child
  # via pgrep -P since $rpid is a bash wrapper that does not forward SIGINT
  # to it in this environment — confirmed directly: without this, the real
  # recorder ran unbounded for 15+ minutes after `kill -INT "$rpid"` alone),
  # done explicitly here (rather than waiting for the EXIT trap) so the lock
  # is released and the recorder freed BEFORE the ffmpeg post-processing
  # below, not after it. Clearing _RECORD_RPID/_RECORD_LOCK makes the later
  # EXIT trap firing a safe no-op instead of redundant work.
  _record_cleanup
  _RECORD_RPID=""
  _RECORD_LOCK=""

  [ -s "$mov" ] || { echo "farm: recording produced no movie — see $outdir/record.log" >&2; exit 3; }

  # Duration sanity check: simctl io recordVideo's video timeline is
  # damage-driven (frames accumulate only while the screen visibly changes,
  # not on a fixed clock — verified directly: an idle SpringBoard recorded
  # for a real 3 wall-clock seconds came back with a ~0.5s frame timeline,
  # while the same recording with continuous on-screen motion came back
  # full-length; see docs/upstream/08-recordvideo-damage-driven-timeline.md).
  # A caller whose recording came back much shorter than requested — most
  # likely because nothing visible happened on screen for some stretch of
  # it — needs to know that rather than trust a plausible-looking but
  # incomplete movie. movie_duration_s is always reported when ffprobe is
  # available; the warning fires well below the noise of normal spin-up
  # rounding (movies are consistently ~1-1.5s shorter than the full
  # spin-up+tap+secs wall-clock span even when fully "successful").
  local movie_duration=""
  if command -v ffprobe >/dev/null 2>&1; then
    movie_duration=$(ffprobe -v error -show_entries format=duration \
      -of default=noprint_wrappers=1:nokey=1 "$mov" 2>/dev/null) || true
    if [[ "$movie_duration" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
      local half_secs; half_secs=$(python3 -c "print($secs / 2.0)" 2>/dev/null) || true
      if [[ "$half_secs" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        if python3 -c "import sys; sys.exit(0 if $movie_duration < $half_secs else 1)" 2>/dev/null; then
          echo "farm: warning — recorded movie is ${movie_duration}s, well under the" >&2
          echo "      requested --for ${secs}s. simctl io recordVideo's timeline only" >&2
          echo "      advances while the screen visibly changes — this usually means" >&2
          echo "      little or nothing happened on screen during the recording, not" >&2
          echo "      a tool failure. Frame extraction past ${movie_duration}s will find" >&2
          echo "      nothing." >&2
        fi
      fi
    else
      movie_duration=""
    fi
  fi

  local extracted=""
  if [ -n "$frames" ]; then
    if ! command -v ffmpeg >/dev/null 2>&1; then
      echo "farm: ffmpeg not found — movie kept at $mov, frame extraction SKIPPED" >&2
    else
      local ms sec out
      for ms in $(printf '%s' "$frames" | tr ',' ' '); do
        # Guard the arithmetic before using it: a python3 failure here (it
        # shouldn't happen post-validation above, but tap_offset is itself
        # computed the same way and this is defense in depth, per the
        # house rule of never feeding unguarded arithmetic output to
        # ffmpeg/printf) must degrade to the same "no frame" warning path
        # below, not silently abort the whole command under set -e.
        sec=$(python3 -c "print(f'{$tap_offset + $ms/1000.0:.3f}')" 2>/dev/null) || true
        if ! [[ "$sec" =~ ^[0-9]+\.[0-9]+$ ]]; then
          echo "farm: warning — could not compute a seek time for +${ms}ms — skipping" >&2
          continue
        fi
        out="$outdir/f${ms}.jpg"
        # A bare failing command here (bad seek past EOF, decode error, or —
        # observed directly in this environment — a broken ffmpeg install
        # missing a codec .dylib) aborts the whole function under set -e,
        # silently dropping the tap_offset and JSON result the caller needs.
        # The [ -s "$out" ] check right below already treats "no frame
        # produced" as a normal, reported outcome — let it, instead of
        # letting ffmpeg's own exit status end the command early.
        ffmpeg -nostdin -loglevel error -ss "$sec" -i "$mov" -frames:v 1 -q:v 2 -y "$out" 2>/dev/null || true
        if [ -s "$out" ]; then
          extracted="$extracted $out"
        else
          echo "farm: warning — no frame at +${ms}ms (${sec}s into the movie); the recording may be shorter than that" >&2
        fi
      done
    fi
  fi

  jq -nc --arg movie "$mov" --arg inst "$inst" --arg offset "$tap_offset" \
    --arg duration "$movie_duration" \
    --arg frames "$(echo $extracted)" \
    '{instance:$inst, movie:$movie, tap_offset_s:($offset|tonumber),
      movie_duration_s:(if $duration=="" then null else ($duration|tonumber) end),
      frames:($frames | split(" ") | map(select(length > 0)))}'
}
