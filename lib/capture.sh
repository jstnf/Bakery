# capture.sh — screen recording and timed frame extraction. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail`.
#
# Why this wraps simctl io recordVideo rather than baguette stream: at baguette
# 0.1.85 `stream` emits its multipart header and then zero frames
# (docs/upstream/07-stream-emits-no-frames.md). recordVideo works, but takes a
# HOST-level lock that is not farm-scoped — hence the pidfile discipline below.

record_lockfile() { echo "$FARM_SET/.record.$1.pid"; }   # $1 = udid

now_s() { python3 -c 'import time; print(time.time())'; }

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
          *) frames="$2" ;;
        esac
        shift 2 ;;
      *) echo "farm: unknown record option '$1'" >&2; exit 1 ;;
    esac
  done
  [ -n "$outdir" ] || { echo "farm: record needs -o <dir>" >&2; exit 1; }

  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local role; role=$(role_of "$inst")
  local u; u=$(resolve_or_die "$inst")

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

  # recordVideo needs ~1s of spin-up, and it captures whatever is already on
  # screen during it — expect lead-in frames from before your trigger.
  sleep 1.2

  if ! kill -0 "$rpid" 2>/dev/null; then
    rm -f "$lock"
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
    local ptref; ptref=$(reference_points_for "$role")
    local t1; t1=$(now_s)
    baguette tap --udid "$u" --device-set "$FARM_SET" --x "$x" --y "$y" \
      --width "${ptref%x*}" --height "${ptref#*x}" >/dev/null 2>&1 \
      || echo "farm: warning — baguette tap failed mid-recording" >&2
    tap_offset=$(python3 -c "print(f'{$t1 - $t0:.3f}')")
  fi

  sleep "$secs"
  # $rpid is the pid bash assigned when backgrounding the `simctl()` wrapper
  # call above. In this environment (macOS bash 3.2, this Xcode/CoreSimulator
  # build) that pid is NOT the real `xcrun simctl … recordVideo` process: the
  # wrapper forks a direct child to run it rather than exec'ing into it in
  # place (redirection + a shell-function call block the tail-call
  # optimization), and while blocked in wait() for that child it does not
  # forward SIGINT. Confirmed directly in this harness — `kill -INT "$rpid"`
  # alone left the real recorder running unbounded (15+ minutes, tens of MB)
  # until the actual child pid was signaled. Find that child (if bash didn't
  # fork one here, $rpid IS the recorder and this is simply empty) and signal
  # both so the real recorder gets INT regardless of which shape occurred.
  local real_pid
  real_pid=$(pgrep -P "$rpid" 2>/dev/null | head -1) || true
  kill -INT "$rpid" 2>/dev/null || true
  if [ -n "$real_pid" ]; then
    kill -INT "$real_pid" 2>/dev/null || true
  fi
  wait "$rpid" 2>/dev/null || true
  rm -f "$lock"

  [ -s "$mov" ] || { echo "farm: recording produced no movie — see $outdir/record.log" >&2; exit 3; }

  local extracted="[]"
  if [ -n "$frames" ]; then
    if ! command -v ffmpeg >/dev/null 2>&1; then
      echo "farm: ffmpeg not found — movie kept at $mov, frame extraction SKIPPED" >&2
    else
      local ms sec out
      extracted=""
      for ms in $(printf '%s' "$frames" | tr ',' ' '); do
        sec=$(python3 -c "print(f'{$tap_offset + $ms/1000.0:.3f}')")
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
    --arg frames "$(echo $extracted)" \
    '{instance:$inst, movie:$movie, tap_offset_s:($offset|tonumber),
      frames:($frames | split(" ") | map(select(length > 0)))}'
}
