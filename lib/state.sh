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
