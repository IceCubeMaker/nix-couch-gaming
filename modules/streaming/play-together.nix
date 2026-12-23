# modules/streaming/play-together.nix
# Steam Remote Play Together for the ROM tiles and emulators. Steam only
# offers it for games whose developer enabled it, never for non-Steam
# shortcuts, so there are two ways in:
#
# 1. Donor game (donorAppId, the main path). One real Steam game with Remote
#    Play Together, Steam's free RetroArch (1118310) on ChillPuter, stands in
#    for every ROM tile:
#      - A tile starts bigpicture-retroarch as usual. Its first step (the
#        playTogetherRedirect hook) sees Steam started it, but not as the
#        donor. It saves its arguments to ~/.cache/play-together/next, asks
#        Steam to run the donor, and exits.
#      - The donor's launch options are "play-together-launch %command%".
#        With a fresh saved ROM that runs bigpicture-retroarch with it, so
#        whichever emulator the tile uses (RetroArch, Dolphin, Cemu, ...)
#        runs as the donor. Without one it runs %command%, the donor itself.
#      - Steam treats the emulator as the donor game, so Guide -> Remote Play
#        Together invites friends or makes a guest link, and guests' pads
#        come in through Steam Input like in any supported game.
#      - Ryujinx and Dolphin pick up a guest's pad when it appears; Gopher64
#        and Cemu only see pads that were there at launch.
#        `play-together restart` (Y in the both-sticks popup) ends the emulator
#        and play-together-launch starts it again in the same session.
#    The donor is only the Steam identity: Steam shows it as running, and
#    ROM play time counts as its. It is installed by itself (an "update
#    required" manifest, scripts/steam/steam-app-install.py) and the hand-off
#    waits until it is. The launch options and Steam Input for it are
#    written right before Big Picture starts, while Steam is closed.
#
# 2. RemotePlayWhatever (Casual-Gamer8001's fork) asks Steam for a session
#    for whatever runs. A fallback: guests' input is unreliable with it.
#      play-together link [--qr]    guest link, opened in the free Steam Link app
#      play-together invite <name>  invite a Steam friend
#      play-together status / end
#    Both sticks held in, in a game: inviteui shows a guest link as a QR code
#    (no keyboard on the TV), from play-together.service, which holds the
#    session until the game closes (scripts/streaming/play-together.sh,
#    tools/play-together/invite-gui.py).
#
# Guests' controllers reach the emulators as Steam virtual pads, numbered
# after the local ones. Steam shares the whole screen, and sound only while
# the game is in front.
#
# Options: gaming.playTogether.*  — gaming / Remote Play.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib)
    mkIf
    mkOption
    mkEnableOption
    types
    ;
  cfg = config.gaming.playTogether;

  rpw = pkgs.appimageTools.wrapType2 rec {
    pname = "remoteplaywhatever";
    version = "122";
    src = pkgs.fetchurl {
      url = "https://github.com/Casual-Gamer8001/RemotePlayWhatever/releases/download/build-${version}/RemotePlayWhatever-linux-x86_64.AppImage";
      sha256 = "1p6kv6q0j32wqnkirkw98lqmfv5hslaakyibrfpw6b2z47c44395";
    };
  };

  state = "$HOME/.cache/play-together/next";
  donor = toString cfg.donorAppId;
  sessions = "$HOME/.local/share/play-together/playtime";

  # Step 1, at the top of bigpicture-retroarch (gaming/bigpicture/emulator-launch.nix).
  # SteamGameId is set for anything Steam starts; PLAY_TOGETHER_INNER marks
  # the donor's own call. TUI/ES-DE launches don't come from Steam, so they're
  # left alone, and so is everything until Steam has finished installing the
  # donor (StateFlags 4 in its manifest, in any library).
  redirect = ''
    play_together_donor_ready() {
      local steamapps="$HOME/.local/share/Steam/steamapps" lib found=""
      while IFS= read -r lib; do
        if ${pkgs.gnugrep}/bin/grep -qE '"StateFlags"[[:space:]]+"4"' "$lib/appmanifest_${donor}.acf" 2>/dev/null; then
          found=yes
          break
        fi
      done < <(
        echo "$steamapps"
        ${pkgs.gnused}/bin/sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"$/\1\/steamapps/p' "$steamapps/libraryfolders.vdf" 2>/dev/null
      )
      [ "$found" = yes ]
    }
    if [ -n "''${SteamGameId:-}" ] && [ -z "''${PLAY_TOGETHER_INNER:-}" ] \
        && [ "''${SteamGameId}" != "${donor}" ] && play_together_donor_ready; then
      mkdir -p "$HOME/.cache/play-together"
      printf '%s\0' "$@" > "${state}"
      # The tile's own game id, so its playtime can be counted (step 3).
      echo "''${SteamGameId}" > "${state}-gameid"
      # Outside Steam's reaper (it ends this tile's process tree), and after
      # the tile has exited: Steam runs one game at a time.
      ${pkgs.systemd}/bin/systemd-run --user --collect --quiet -- \
        ${pkgs.bash}/bin/sh -c 'sleep 2; exec /run/current-system/sw/bin/steam steam://rungameid/${donor}'
      exit 0
    fi
  '';

  # Step 2. Written into the donor's launch options as a /run/current-system
  # path, so it survives garbage collection of old generations.
  launch = pkgs.writeShellScriptBin "play-together-launch" ''
    state="${state}"
    # Only a ROM saved in the last minute; an older one is a failed hand-off.
    if [ -n "$(${pkgs.findutils}/bin/find "$state" -mmin -1 2>/dev/null)" ]; then
      mapfile -d "" args < "$state"
      gameid=$(cat "$state-gameid" 2>/dev/null)
      rm -f "$state" "$state-gameid"
      # Step 3: Steam counts this time for the donor, so log it for the tile.
      # The file is touched every 30 s while this shell lives, so its mtime
      # is the end even if Steam kills us; steam-shortcut-playtime.py adds
      # it to the tile's playtime before Steam next starts.
      if [ -n "$gameid" ]; then
        mkdir -p "${sessions}"
        session="${sessions}/$gameid-$(date +%s).session"
        echo "$gameid $(date +%s) $$" > "$session"
        # The sleep runs as a waited-on child that the trap ends too: a bare
        # `sleep 30` outlived the game, and Steam, seeing a process left in
        # the stand-in game's tree, kept Big Picture on "Abort game" with the
        # pad on the game's layout (unusable) for up to 30 s.
        ( trap 'kill $s 2>/dev/null; exit 0' TERM
          while kill -0 $$ 2>/dev/null; do touch "$session"; sleep 30 & s=$!; wait $s; done ) &
        ticker=$!
      fi
      # Not exec'd: this shell stays the donor's process, so `play-together
      # restart` can end the emulator and the loop starts it again, inside the
      # same Steam session, with the guests' pads now counted.
      dir="$HOME/.cache/play-together"
      echo $$ > "$dir/loop.pid"
      rm -f "$dir/restart"
      # After a restart, Steam kept telling the guests "Input is temporarily
      # disabled while the host is busy": it marks the host busy while the old
      # window goes away and missed the new one taking over. Moving focus to
      # Big Picture and back to the new emulator window makes it look again
      # (X11 only; under Wayland there is no DISPLAY to do it with).
      refocus() {
        [ -n "''${DISPLAY:-}" ] || return 0
        local x=${pkgs.xdotool}/bin/xdotool pid win="" bp i
        for i in $(seq 60); do
          sleep 1
          kill -0 $$ 2>/dev/null || return 0  # game over: don't linger in its tree
          pid=$(cat "$HOME/.cache/bigpicture/launch.pid" 2>/dev/null) || continue
          # the last match is the emulator's main (game) window
          win=$($x search --onlyvisible --pid "$pid" 2>/dev/null | tail -1)
          [ -n "$win" ] && break
        done
        [ -n "$win" ] || return 0
        sleep 2
        bp=$($x search --onlyvisible --classname steamwebhelper 2>/dev/null | head -1)
        [ -n "$bp" ] && $x windowfocus "$bp" 2>/dev/null
        sleep 1
        $x windowfocus "$win" 2>/dev/null
        $x windowraise "$win" 2>/dev/null
      }
      # Steam recreates every virtual pad when a guest joins or leaves (the
      # host's too). Gopher64 only opens pads that exist when it starts, so it
      # is restarted inside the session whenever the pad count changes.
      # Cemu 2.6 handles SDL_EVENT_GAMEPAD_ADDED/REMOVED itself (its SDL input
      # provider re-reads the controllers), so it is left alone: restarting it
      # on every join killed it mid-boot and it came back crashing in coreinit.
      # Dolphin and Ryujinx also pick pads up on their own.
      padwatch() {
        trap 'kill $s 2>/dev/null; exit 0' TERM
        local last cur pid cmd tries
        count() { grep -c 'Name="Microsoft X-Box 360 pad' /proc/bus/input/devices; }
        last=$(count)
        while kill -0 $$ 2>/dev/null; do
          sleep 2 & s=$!; wait $s
          cur=$(count)
          [ "$cur" = "$last" ] && continue
          sleep 5 & s=$!; wait $s   # let a join or leave settle
          # only act on a count that has stopped moving: Steam recreates pads
          # one at a time, and acting mid-wave restarts the emulator again and
          # again for a single join
          tries=0
          while [ "$tries" -lt 10 ]; do
            cur=$(count)
            sleep 2 & s=$!; wait $s
            if [ "$(count)" = "$cur" ]; then break; fi
            tries=$((tries + 1))
          done
          last=$(count)
          pid=$(cat "$HOME/.cache/bigpicture/launch.pid" 2>/dev/null) || continue
          cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null) || continue
          case "$cmd" in
            *gopher64*) /run/current-system/sw/bin/play-together restart ;;
            # DS and 3DS split-screen follow the pads themselves (players join
            # and leave without restarting anyone); a DS game started alone
            # (RetroArch's melonDS core): relaunch so the tile picks split
            # screen for the new count
            ${lib.optionalString (config.gaming.emulation.splitScreen.enable or false)
              "*\"split-screen.py 3ds\"*|*\"split-screen.py nds\"*) ;; *split-screen*|*melonds*|*azahar*) /run/current-system/sw/bin/play-together restart ;;"
            }
          esac
        done
      }
      padwatch &
      watcher=$!
      first=1
      while :; do
        [ -n "$first" ] || refocus &
        first=""
        PLAY_TOGETHER_INNER=1 /run/current-system/sw/bin/bigpicture-retroarch "''${args[@]}"
        rc=$?
        [ -e "$dir/restart" ] || break
        rm -f "$dir/restart"
      done
      rm -f "$dir/loop.pid"
      kill "$watcher" 2>/dev/null
      if [ -n "$gameid" ]; then
        kill "$ticker" 2>/dev/null
        touch "$session"
      fi
      exit "$rc"
    fi
    rm -f "$state"
    exec "$@"
  '';

  playTogether = pkgs.writeShellApplication {
    name = "play-together";
    runtimeInputs = [
      rpw
      pkgs.jq
      pkgs.qrencode
      pkgs.coreutils
      pkgs.systemd
      pkgs.procps
    ];
    text = builtins.readFile ../../scripts/streaming/play-together.sh;
  };
in
{
  options.gaming.playTogether = {
    enable = mkEnableOption "Remote Play Together for any game, emulators included" // {
      default = false;
      description = "Friends can join games through Steam Remote Play Together, ROM tiles and emulators included: with a stand-in Steam game set, from Steam's own Guide menu, otherwise via the play-together command, which makes a Steam guest link (or invites a Steam friend) for the game that's running, ROM tiles and emulators included. Friends join with Steam or the free Steam Link app, without needing the game. For non-Steam games Steam shares the whole screen.";
    };

    donorAppId = mkOption {
      type = types.nullOr types.ints.positive;
      default = null;
      example = 1118310;
      description = "Steam appid of a game with Remote Play Together that ROM tiles start through, so Steam's own menu can invite friends. It's installed automatically; the account must own it (Steam's RetroArch, 1118310, is free). Launched on its own, it still runs the game itself.";
    };

    donorInstallDir = mkOption {
      type = types.str;
      default = "RetroArch";
      description = "Folder under steamapps/common the donor installs into (Steam's own name for it), used when asking Steam to install it.";
    };
  };

  config = lib.mkMerge [
    (mkIf cfg.enable {
      assertions = [
        {
          assertion = config.programs.steam.enable;
          message = "gaming.playTogether drives Steam's Remote Play, so it needs Steam (programs.steam.enable).";
        }
      ];
      environment.systemPackages = [ playTogether ];
      systemd.user.services.play-together = {
        description = "Hold a Remote Play Together session for the running game";
        serviceConfig = {
          ExecStart = "${playTogether}/bin/play-together host";
          ExecStopPost = "${pkgs.coreutils}/bin/rm -rf %t/play-together";
        };
      };
      programs.steam.remotePlay.openFirewall = true;
    })

    (mkIf (cfg.enable && cfg.donorAppId != null) {
      assertions = [
        {
          assertion = config.gaming.console.enable;
          message = "gaming.playTogether.donorAppId writes the donor's launch options before Big Picture starts, so it needs gaming.console enabled.";
        }
      ];
      gaming.bigpicture.playTogetherRedirect = redirect;
      environment.systemPackages = [ launch ];
      # After console.nix's own pre-start steps (shortcuts, Steam Input settings).
      # %% is systemd's escape for a literal %; Steam then substitutes %command%.
      systemd.user.services.steam-bigpicture-autostart.serviceConfig.ExecStartPre = lib.mkAfter [
        "-${pkgs.python3}/bin/python3 ${../../scripts/steam/steam-app-install.py} ${donor} ${lib.escapeShellArg cfg.donorInstallDir}"
        "-${pkgs.python3}/bin/python3 ${../../scripts/steam/steam-launch-options.py} ${donor} \"/run/current-system/sw/bin/play-together-launch %%command%%\""
        # ROM tiles' minutes played through the donor -> their own playtime.
        "-${pkgs.coreutils}/bin/env STEAM_LAUNCH_OPTIONS=${../../scripts/steam/steam-launch-options.py} ${pkgs.python3}/bin/python3 ${../../scripts/steam/steam-shortcut-playtime.py} %h/.local/share/play-together/playtime"
      ];
    })
  ];
}
