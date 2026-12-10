# Remote Play Together for whatever runs, ROM tiles included, via RemotePlayWhatever --serve.
# Usage: play-together link [--qr] | invite <friend name or SteamID64> | status | end | share | restart
#
# Each call starts the serve mode, sends one command, reads the answer and
# sends "quit", which exits without ending the session: Steam keeps it, so
# nothing stays running in between. Protocol: docs/serve-protocol.md in
# Casual-Gamer8001/RemotePlayWhatever. Prints the answer event as JSON;
# `link` prints the bare URL.
#
# A session may not outlive the RemotePlayWhatever process that opened it, so
# for the TV `share` keeps one open: it starts play-together.service (`host`:
# holds the session until the game closes) and asks it for a fresh guest link
# through a FIFO; the controller popup (inviteui) shows it as a QR code.
#
# `restart` ends the running emulator so the donor's play-together-launch
# loop starts it again, Remote Play session kept: Gopher64 and Cemu only see
# pads that existed at launch, so guests who joined since get none until then.

usage() { echo "usage: play-together link [--qr] | invite <friend> | status | end | share | restart" >&2; exit 2; }
die() { echo "play-together: $*" >&2; exit 1; }
dir=${XDG_RUNTIME_DIR:?}/play-together

cmd=${1:-}
case $cmd in
  link | status | end) [ $# -le 2 ] || usage ;;
  invite) [ $# -eq 2 ] || usage ;;
  host) [ $# -eq 1 ] || usage ;;
  share)
    systemctl --user start play-together.service
    for _ in $(seq 50); do [ -p "$dir/cmd" ] && break; sleep 0.2; done
    [ -p "$dir/cmd" ] || die "play-together.service didn't start"
    rm -f "$dir/link"
    # shellcheck disable=SC2016 # $1 expands in the inner sh
    timeout 5 sh -c 'echo link > "$1"' _ "$dir/cmd" || die "play-together.service isn't listening"
    for _ in $(seq 150); do [ -s "$dir/link" ] && break; sleep 0.2; done
    [ -s "$dir/link" ] || die "no guest link within 30 s"
    ev=$(cat "$dir/link")
    jq -e '.event == "error" or .result == "failed"' <<<"$ev" >/dev/null && die "$(jq -r .message <<<"$ev")"
    jq -r .url <<<"$ev"
    exit 0 ;;
  restart)
    [ $# -eq 1 ] || usage
    loop=$(cat "$HOME/.cache/play-together/loop.pid" 2>/dev/null) || loop=
    if [ -z "$loop" ] || ! kill -0 "$loop" 2>/dev/null; then
      die "no ROM running through the Remote Play stand-in game; quit and start it again instead"
    fi
    pid=$(cat "$HOME/.cache/bigpicture/launch.pid" 2>/dev/null) || pid=
    # The emulator bigpicture-retroarch exec'd into, a child of the loop (a
    # stale or recycled pid is not).
    if [ -z "$pid" ] || [ "$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')" != "$loop" ]; then
      die "can't find the running emulator"
    fi
    touch "$HOME/.cache/play-together/restart"
    kill -TERM "$pid"
    for _ in $(seq 20); do kill -0 "$pid" 2>/dev/null || exit 0; sleep 0.1; done
    kill -KILL "$pid" 2>/dev/null || true
    exit 0 ;;
  *) usage ;;
esac

coproc RPW { exec remoteplaywhatever --serve 2>/dev/null; }
# Copied: bash unsets RPW and RPW_PID once the coprocess exits.
# shellcheck disable=SC2153 # RPW_PID is set by coproc
rpw_out=${RPW[0]} rpw_in=${RPW[1]} rpw_pid=$RPW_PID
trap 'echo quit >&"$rpw_in" 2>/dev/null; sleep 1; kill "$rpw_pid" 2>/dev/null || true' EXIT

# Sets ev to the next event named $1 (a jq regex) or an error event, within 30 s.
# Not called as $(await): coproc pipes aren't open in subshells.
await() {
  local line deadline=$((SECONDS + 30))
  while [ $SECONDS -lt $deadline ] && IFS= read -r -t 30 line <&"$rpw_out"; do
    if jq -e --arg want "^($1|error)$" '.event | test($want)' <<<"$line" >/dev/null 2>&1; then
      ev=$line
      return 0
    fi
  done
  die "no answer from RemotePlayWhatever (is Steam running and signed in?)"
}
failed() { jq -e '.event == "error" or .result == "failed"' <<<"$1" >/dev/null; }

await ready
failed "$ev" && die "$(jq -r .message <<<"$ev")"

case $cmd in
  invite)
    id=$2
    if ! [[ $id =~ ^[0-9]{17}$ ]]; then
      echo friends >&"$rpw_in"
      await friends
      id=$(jq -r --arg n "${2,,}" '[.friends[] | select(.name | ascii_downcase | contains($n))]
        | if length == 1 then .[0].steamid else empty end' <<<"$ev")
      [ -n "$id" ] || die "not exactly one friend matches '$2'"
    fi
    echo "invite $id" >&"$rpw_in"; await invite ;;
  host)
    # Commands arrive on the FIFO; every 10 s without one, check the game still runs.
    mkdir -p "$dir"; rm -f "$dir/cmd" "$dir/link"; mkfifo "$dir/cmd"
    exec 4<>"$dir/cmd"
    for _ in $(seq 8640); do
      if read -r -t 10 c <&4; then
        [ "$c" = link ] || continue
        echo link >&"$rpw_in"; await invite
        printf '%s\n' "$ev" > "$dir/link.new" && mv "$dir/link.new" "$dir/link"
      else
        echo status >&"$rpw_in"; await status
        # for split-screen's player names (guests, join order)
        printf '%s\n' "$ev" > "$dir/status.new" && mv "$dir/status.new" "$dir/status.json"
        jq -e '.game == null' <<<"$ev" >/dev/null && break
      fi
    done
    rm -f "$dir/status.json"
    echo end >&"$rpw_in"; await ended ;;
  link) echo link >&"$rpw_in"; await invite ;;
  end) echo end >&"$rpw_in"; await ended ;;
  status) echo status >&"$rpw_in"; await status ;;
esac

failed "$ev" && die "$(jq -r .message <<<"$ev")"
if [ "$cmd" = link ]; then
  url=$(jq -r .url <<<"$ev")
  echo "$url"
  [ "${2:-}" = --qr ] && qrencode -t ansiutf8 "$url"
else
  printf '%s\n' "$ev"
fi
exit 0
