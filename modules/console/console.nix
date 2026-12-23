# modules/console/console.nix
# Console mode (ChillPuter): Steam opens in Big Picture at login on the desktop
# session, Remote Play can capture the desktop, the power button sleeps, and the
# pad's Home button wakes the PC.
# Options: gaming.console.*  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  # one grid folder for all Steam accounts; runs only while Steam is closed
  shareGrid = "-${pkgs.python3}/bin/python3 ${../../scripts/steam/steam-grid-share.py}";
  inherit (lib)
    mkIf
    mkEnableOption
    mkOption
    types
    ;
  cfg = config.gaming.console;
  # Under mango, Steam is an Xwayland client and needs mango-specific help
  # (screencast portal, window guard, mango-session.target). An X11 window
  # manager (e.g. openbox) needs none of it: Steam and every game are plain X
  # windows, which is also what Steam's in-game overlay expects.
  onMango = config.gaming.windowManager == "mango";
  sessionTarget = if onMango then "mango-session.target" else "graphical-session.target";
  # A game stream counts as a screen too: a streaming host (e.g. a Sunshine
  # prep command) that sizes the X screen for its client with no monitor
  # attached touches $XDG_RUNTIME_DIR/stream-screen, and Big Picture starts
  # for the stream.
  waitForScreen = pkgs.writeShellScript "steam-wait-for-screen" ''
    until ${pkgs.xrandr}/bin/xrandr --current | ${pkgs.gnugrep}/bin/grep -q " connected" \
        || [ -e "''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/stream-screen" ]; do
      sleep 2
    done
  '';
  # The full ROM shortcut sync takes minutes on a huge library, and it ran
  # around every unit stop and start — the steam-input-watchdog's stop/start
  # left Big Picture down for that long (2026-12-18). When the watchdog is
  # mid-restart (lua/steam/steam-input-watchdog.lua touches the marker before
  # stopping and removes it after starting), skip both syncs: the hourly
  # bigpicture-steam-shortcuts.timer catches shortcuts up. The pre-start call
  # clears the marker so a leaked one only skips the next stop-post once.
  shortcutSync = pkgs.writeShellScript "steam-shortcut-sync" ''
    set -u
    marker=/tmp/steam-input-watchdog-restarting
    if [ -e "$marker" ]; then
      echo "steam-shortcut-sync: watchdog restart in progress; skipping"
      [ "''${1-}" = "--if-changed" ] && rm -f "$marker"
      exit 0
    fi
    exec /run/current-system/sw/bin/bigpicture-steam-shortcuts "$@"
  '';
in
{
  options.gaming.console = {
    enable = mkEnableOption "console mode: Steam Big Picture at login, power button sleeps";

    steamSettings = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = {
        SteamController_PSSupport = "2";
      };
      description = ''
        Steam client settings pinned in every Steam user's localconfig.vdf
        before Big Picture starts (scripts/steam/steam-input-settings.py). Steam
        Input keys: SteamController_PSSupport (0 off, 1 when needed, 2 on),
        SteamController_XBoxSupport / _SwitchSupport / _GenericGamepadSupport
        (0/1).
      '';
    };

    hideCursor = mkOption {
      type = types.bool;
      default = true;
      description = "Hide the mouse pointer from login on (Big Picture, emulators, every game); it shows again while the mouse moves and hides after a second still. X11 window managers only (unclutter-xfixes).";
    };

    sharedGridArt = mkOption {
      type = types.bool;
      default = false;
      description = ''
        One set of library art (SteamGridDB picks, ROM tile art) for every
        Steam account on this machine: before Big Picture starts, each
        account's userdata/<id>/config/grid becomes a link to
        ~/.local/share/steam-shared-grid (scripts/steam/steam-grid-share.py;
        the first run merges the existing folders, newest file per slot,
        and keeps each as grid.before-share).
      '';
    };

    steamOSMode = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Start Big Picture with -steamos3, Steam's SteamOS mode: it adds the
        Bluetooth (pair headphones and pads from the couch), Internet and
        Display pages to Settings. Steam's SteamOS first-boot setup is marked
        done before every start. Its power menu gains a "Switch to Desktop"
        entry that does nothing here (no steamos-manager).
        Off: on ChillPuter (Broadcom BCM20702 USB dongle) Steam's Bluetooth
        handling hung the adapter and soft-locked every CPU for 5 minutes
        when a headset disconnected (2026-12-09, hci0 tx timeout).
      '';
    };

    steamHooks = {
      # For other modules sharing Steam, e.g. franz's per-person profiles.
      bwrapArgs = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Extra bubblewrap arguments for Steam's sandbox (e.g. bind mounts).";
      };
      preBwrapCmds = mkOption {
        type = types.lines;
        default = "";
        description = "Shell run before Steam's sandbox starts, every launch.";
      };
      exitCommands = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "ExecStopPost commands of the Big Picture autostart unit (run when Steam ends).";
      };
    };

    screencastOutput = mkOption {
      type = types.str;
      default = "HDMI-A-2";
      description = "DRM connector Steam's -pipewire screencast captures (ChillPuter's TV).";
    };
  };

  config = mkIf cfg.enable {

    # Remote Play of the desktop / Big Picture (as opposed to a game, which Steam
    # captures from inside the game) needs a screencast: Steam runs on rootless
    # Xwayland here, so without -pipewire it sees an empty X screen and streams a
    # black frame ("Desktop capture unavailable, try running Steam with
    # -pipewire"). With it, it goes through xdg-desktop-portal-wlr, which mango's
    # screencopy supports.
    #
    # extraPreBwrapCmds runs on every `steam` launch, before the launch:
    # lua/steam/steam-launch-guard.lua drops "start in Big Picture" and
    # restarts a client that is running with no window (every launch would
    # otherwise be forwarded to it and nothing would appear).
    # mkForce: modules/core/gaming.nix defines a -bigpicture package for every setup
    # (2026-11-02); this one stays on the desktop UI. Same extraPkgs as there.
    programs.steam.package = lib.mkForce (
      pkgs.steam.override {
        # X11 on NVIDIA: without -system-composer Big Picture's web view fails on
        # GLX (black screen, GLXBadPixmap) and turning GPU compositing off makes it
        # crawl at 4K (steam-for-linux#11488).
        extraArgs = if onMango then "-pipewire" else "-system-composer";
        # Shared game library, per-profile Proton prefixes (modules/desktop/login/profiles.nix).
        extraBwrapArgs = cfg.steamHooks.bwrapArgs;
        extraPkgs =
          p: with p; [
            libgdiplus
            keyutils
            libkrb5
            libpng
            libpulseaudio
            libvorbis
            stdenv.cc.cc.lib
            libxcursor
            libxi
            libxinerama
            libxscrnsaver
            libxtst
            libvdpau
          ];
        extraPreBwrapCmds = cfg.steamHooks.preBwrapCmds + ''
          ${pkgs.lua5_4}/bin/lua ${../../lua/steam/steam-launch-guard.lua} "$0" "$@" || true
        '';
      }
    );

    # Steam's -pipewire screencast request goes to xdg-desktop-portal-wlr, whose
    # default chooser is slurp's monitor picker: at every login Steam asked, and
    # the screen sat in a crosshair "screenshot mode" until someone clicked a
    # monitor. Name the output instead, so the request is answered silently.
    # (Checked 2026-11-08: the portal was ignoring this file, see the unit below.)
    environment.etc."xdg/xdg-desktop-portal-wlr/config" = mkIf onMango {
      text = ''
        [screencast]
        chooser_type=none
        output_name=${cfg.screencastOutput}
      '';
    };
    # xdg-desktop-portal-wlr only reads $XDG_CONFIG_HOME/.../config by itself, never
    # /etc/xdg, so point it at the file (the empty entry clears the packaged ExecStart).
    systemd.user.services.xdg-desktop-portal-wlr.serviceConfig.ExecStart = mkIf onMango [
      ""
      "${pkgs.xdg-desktop-portal-wlr}/libexec/xdg-desktop-portal-wlr --config=/etc/xdg/xdg-desktop-portal-wlr/config"
    ];

    # Open Steam in Big Picture as soon as the session is up; under mango,
    # steam-window-guard makes mango show the window at all
    # (lua/steam/steam-window-guard.lua).
    # mango-session.target is reached once mango has imported DISPLAY into the
    # user manager, which Steam (Xwayland) needs.
    systemd.user.services.steam-bigpicture-autostart = {
      description = "Start Steam in Big Picture at login";
      wantedBy = [ sessionTarget ];
      partOf = [ sessionTarget ];
      after = [ sessionTarget ] ++ lib.optional onMango "steam-window-guard.service";
      wants = lib.optional onMango "steam-window-guard.service";
      # pgrep for the shortcut sync and any exitCommands that need it (the
      # unit PATH is NixOS's minimal default, without procps)
      path = [ pkgs.procps ];
      # A rebuild must never restart Steam: that ends the running game (it cut
      # OoT's shader preparation off, 2026-12-21). The new unit applies at the
      # next login or Steam restart.
      restartIfChanged = false;
      serviceConfig = {
        # ROMs -> Steam shortcuts + art. It only writes while Steam is closed;
        # the pre-launch pass covers new ROMs (skipped when no ROM/art folder
        # changed, so the login screen comes up seconds sooner), and the
        # stop-post pass does a full sync ("-": never block Steam).
        # X11: Big Picture started while the TV is off (HDMI "disconnected") finds
        # no display, creates no window and never retries ("CreateOutputWindow:
        # Could not find display info"), leaving the TV on a bare desktop once it
        # wakes. Wait for a connected screen first.
        ExecStartPre =
          lib.optional (!onMango) waitForScreen
          # before the shortcut sync, so it writes its art into the shared folder
          ++ lib.optional cfg.sharedGridArt shareGrid
          ++ [ "-${shortcutSync} --if-changed" ]
          ++ lib.optional cfg.steamOSMode "-${pkgs.python3}/bin/python3 ${../../scripts/steam/steam-oobe-done.py}"
          ++
            lib.optional (cfg.steamSettings != { })
              "-${pkgs.python3}/bin/python3 ${../../scripts/steam/steam-input-settings.py} ${lib.escapeShellArg (builtins.toJSON cfg.steamSettings)}";
        ExecStart =
          "/run/current-system/sw/bin/steam -gamepadui" + lib.optionalString cfg.steamOSMode " -steamos3";
        TimeoutStartSec = lib.mkIf (!onMango) "infinity"; # waitForScreen
        # Steam can segfault on re-exec after a game exits; relaunch Big Picture
        # instead of leaving the TV on a dead desktop (clean quits stay quits).
        Restart = "on-failure";
        RestartSec = 5;
        # Quit Steam (and no game is running): back to the profile picker, like leaving a console's game mode
        # (modules/desktop/login/profiles.nix). Always retry the shortcut sync here.
        # share first here too: a Steam account first signed in during this
        # session still has its own grid folder, and art the sync wrote into
        # it would be newer than (and on the next merge replace) the real
        # SteamGridDB art in the shared folder (happened 2026-12-21).
        ExecStopPost =
          lib.optional cfg.sharedGridArt shareGrid
          ++ [ "-${shortcutSync}" ]
        ++ cfg.steamHooks.exitCommands;
      };
    };

    # A console has no pointer: hide it from the start, for every window.
    # XFixes hides it server-wide, so emulators that draw the system cursor
    # over their window (Dolphin, Cemu, Ryujinx, RetroArch) lose it too.
    # Moving the mouse shows it until it rests for a second.
    systemd.user.services.hide-cursor = mkIf (cfg.hideCursor && !onMango) {
      description = "Hide the mouse pointer unless it moves";
      wantedBy = [ sessionTarget ];
      partOf = [ sessionTarget ];
      after = [ sessionTarget ];
      serviceConfig = {
        ExecStart = "${pkgs.unclutter-xfixes}/bin/unclutter --start-hidden --timeout 1 --jitter 2 --ignore-scrolling";
        Restart = "on-failure";
        RestartSec = 3;
      };
    };

    # Steam writes its own XDG autostart entry ("Run Steam when my computer
    # starts"); under an X11 WM it raced steam-bigpicture-autostart and left a
    # small desktop-mode window. Big Picture is started above, so drop the
    # entry at every login, before the session's autostart runs.
    systemd.user.tmpfiles.rules = [ "r %h/.config/autostart/steam.desktop" ];

    # Console-style boot: no systemd-boot menu, straight into the newest
    # generation. Hold Space while the PC starts to get the menu back (older
    # generations, rollback).

    # Power button = sleep, like a console. Waking works with the pad's Home
    # button (modules/console/controller-wake.nix); shut down from Big Picture's power
    # menu. A long press still forces the PC off.
    services.logind.settings.Login.HandlePowerKey = "suspend";

    # X11 has no compositor here, so NVIDIA tears in Big Picture and in games;
    # the driver's full composition pipeline syncs every frame to vblank.
    hardware.nvidia.forceFullCompositionPipeline = mkIf (
      !onMango && lib.elem "nvidia" config.services.xserver.videoDrivers
    ) true;
  };
}
