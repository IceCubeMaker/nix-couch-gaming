# modules/core/gaming.nix
# Gaming: game stores and launchers (emulation comes later). Stores ship their
# own games; launchers front other stores (GOG/Epic/…) or local installs.
# All game files live under gaming.gamesDir (default ~/Games).
# Options: gaming.*  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib)
    mkEnableOption
    mkOption
    types
    ;
  cfg = config.gaming;
  user = config.gaming.user;

  gamesDirAbs = cfg.gamesPath;

  gamingExtraPkgs = map (name: pkgs.${name}) (
    builtins.filter (name: builtins.hasAttr name pkgs) cfg.extraPackages
  );

  # `heroic-launch <runner> <appName>` starts one Heroic game with no window —
  # the Exe of a Steam shortcut for it (gaming.bigpicture.steamShortcuts.apps).
  # Calls Heroic directly, not the sg wrapper of heroic-download-limit.nix:
  # Steam's bwrap sets no_new_privs, so the setuid sg can't switch group there.
  #
  # A Heroic that is already running (opened by hand, or left over) takes the
  # launch request over and this instance just quits: the game then runs
  # outside Steam's process tree, so it gets no Steam overlay (that comes in
  # through Steam's LD_PRELOAD, which Heroic passes on to games it starts)
  # and Steam thinks it ended at once. So an idle Heroic is closed first; one
  # still running a game is left alone. Started with --no-gui, Heroic exits
  # when the game does, so Steam sees the game end.
  heroicLaunch = pkgs.writeShellScriptBin "heroic-launch" ''
    PATH=${
      lib.makeBinPath [
        pkgs.procps
        pkgs.coreutils
      ]
    }:$PATH
    uid=$(id -u)
    main=""
    for p in $(pgrep -u "$uid" -f 'heroic/resources/app.asar'); do
      [ "$(cat /proc/$p/comm 2>/dev/null)" = electron ] || continue
      case "$(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null)" in
        *--type=*) ;;   # Electron's helper processes
        *) main=$p ;;
      esac
    done
    if [ -n "$main" ] && ! pgrep -u "$uid" -f 'proton waitforexitandrun|umu-run|legendary launch|gogdl launch|nile launch' >/dev/null; then
      kill -TERM "$main" 2>/dev/null
      for _ in $(seq 50); do kill -0 "$main" 2>/dev/null || break; sleep 0.2; done
    fi
    exec ${pkgs.heroic}/bin/heroic --no-gui "heroic://launch?appName=$2&runner=$1"
  '';

  # Steam shortcuts that launch through Heroic (exe basename heroic-launch).
  heroicTiles = lib.filterAttrs (_: app: builtins.baseNameOf app.exe == "heroic-launch") (
    if builtins.hasAttr "bigpicture" cfg then cfg.bigpicture.steamShortcuts.apps else { }
  );

  # Steam Input on for every Heroic tile, pinned before Big Picture starts
  # (scripts/steam/steam-launch-options.py; same crc32 appid as the shortcuts
  # writer). Without it a Heroic game launched from its tile gets the desktop
  # config (no bindings) and the pad does nothing in-game.
  heroicSteamInputPin = pkgs.writeShellScript "heroic-steam-input-pin" ''
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (name: app: ''
        id=$(${pkgs.python3}/bin/python3 -I -c 'import sys, zlib; print(zlib.crc32(("\"" + sys.argv[1] + "\"" + sys.argv[2]).encode()) | 0x80000000)' ${lib.escapeShellArg app.exe} ${lib.escapeShellArg name})
        ${pkgs.python3}/bin/python3 ${../../scripts/steam/steam-launch-options.py} --steam-input "$id" 2 || true
      '') heroicTiles
    )}
  '';
in
{
  options.gaming = {
    gamesDir = mkOption {
      type = types.str;
      default = "~/Games";
      description = "Where all your game files live. Leave at the default Games folder.";
    };

    gamesPath = mkOption {
      type = types.str;
      readOnly = true;
      # A leading "~" expanded, so env vars and tmpfiles rules get a real path.
      default =
        let
          gd = cfg.gamesDir;
        in
        if lib.hasPrefix "~/" gd then "/home/${user}" + lib.removePrefix "~" gd else gd;
      defaultText = lib.literalMD "`gamesDir` with a leading `~` expanded to the player's home";
      description = "Absolute path of `gamesDir`.";
    };

    steam = mkEnableOption "Steam (Valve's store and launcher)" // {
      default = true;
    };

    steamPackageArgs = mkOption {
      type = types.attrs;
      default = { };
      internal = true;
      description = ''
        Extra arguments for the one `pkgs.steam.override` below, from other
        modules (console mode sets extraArgs, extraBwrapArgs and
        extraPreBwrapCmds), so extraPkgs and extraEnv are defined once.
      '';
    };

    itch = mkEnableOption "itch.io (indie game store and launcher)" // {
      default = false;
    };

    lutris = mkEnableOption "Lutris (launcher for GOG, Epic, Ubisoft and more)" // {
      default = false;
    };

    heroic = mkEnableOption "Heroic Games Launcher (launcher for Epic, GOG and Amazon)" // {
      default = false;
    };

    heroicLaunchParameters = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = ''
        Heroic appName -> extra launch parameters. Merged into that game's
        GamesConfig (lastUsedLaunchOption.parameters) at activation when the
        game is installed; Heroic's other settings are left untouched.
        Example: { Sugar = "-nomovie -windowed"; }.
      '';
    };

    prismLauncher = mkEnableOption "Prism Launcher (Minecraft instance manager/launcher)" // {
      default = false;
    };

    mangohud = mkEnableOption "MangoHud (FPS overlay)" // {
      default = false;
    };

    gamescope = mkEnableOption "Gamescope" // {
      default = false;
    };

    vkbasalt = mkEnableOption "vkBasalt (post-processing)" // {
      default = false;
    };

    protonup = mkEnableOption "ProtonUp-Qt (custom Proton)" // {
      default = false;
    };

    protontricks = mkEnableOption "Protontricks" // {
      default = false;
    };

    frontend = mkOption {
      type = types.enum [
        "none"
        "steam-rom-manager"
      ];
      default = "none";
      description = "An emulation front-end that organises and launches ROMs across multiple emulators.";
    };

    extraPackages = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Extra gaming programs to install, by package name. Names that don't match a package are ignored.";
    };
  };

  config = {
    programs.steam.enable = lib.mkIf cfg.steam true;
    # Big Picture (Steam's controller-driven gamepad UI) is the default: every
    # way of starting Steam (launcher, steam:// links, .desktop) opens it.
    # -bigpicture is Steam's own flag; the gamepadui is what it shows.
    programs.steam.package = lib.mkIf cfg.steam (
      pkgs.steam.override (
        {
          extraArgs = "-bigpicture";
          # Steam's FHS sandbox needs these for the gamepad UI's video/web views
          # and for controllers' haptics. libxtst + libvdpau: the Remote Play
          # streaming_client (joining a friend) won't start without them.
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
          # On a PRIME-offload laptop, games inherit the dGPU offload variables
          # from Steam (modules/core/prime-offload-games.nix; {} elsewhere).
          extraEnv = pkgs.primeOffloadEnv;
        }
        // cfg.steamPackageArgs
      )
    );
    # ntsync: Wine/Proton's in-kernel NT sync objects (SteamOS ships it;
    # Proton 10+ uses /dev/ntsync whenever it exists, else the older fsync).
    # Built into this kernel but not loaded by default, and root-only.
    boot.kernelModules = lib.mkIf cfg.steam [ "ntsync" ];
    services.udev.extraRules = lib.mkIf cfg.steam ''
      KERNEL=="ntsync", MODE="0666"
    '';
    programs.steam.extraCompatPackages = lib.mkIf cfg.steam [ pkgs.proton-ge-bin ];
    hardware.steam-hardware.enable = lib.mkIf cfg.steam true;
    programs.steam.gamescopeSession.enable = lib.mkIf (cfg.steam && cfg.gamescope) true;

    environment.systemPackages =
      with pkgs;
      (lib.optional cfg.itch itch)
      ++ (lib.optional cfg.lutris lutris)
      ++ (lib.optionals cfg.heroic [
        heroic
        heroicLaunch
      ])
      ++ (lib.optional cfg.prismLauncher prismlauncher)
      ++ (lib.optional cfg.mangohud mangohud)
      ++ (lib.optional cfg.gamescope gamescope)
      ++ (lib.optional cfg.vkbasalt vkbasalt)
      ++ (lib.optional cfg.protonup protonup-qt)
      ++ (lib.optional cfg.protontricks protontricks)
      ++ (lib.optional (cfg.frontend == "steam-rom-manager") pkgs.steam-rom-manager)
      ++ gamingExtraPkgs;

    # Expose the games folder to the session and create it (plus a subfolder
    # per launcher so each has a ready-made home). Lutris uses the games dir
    # root directly.
    environment.sessionVariables.GAMES_DIR = gamesDirAbs;
    systemd.tmpfiles.rules = [
      "d ${gamesDirAbs} 0755 ${user} users -"
      "d ${gamesDirAbs}/Steam 0755 ${user} users -"
      "d ${gamesDirAbs}/Heroic 0755 ${user} users -"
      "d ${gamesDirAbs}/itch 0755 ${user} users -"
    ];

    # Point Heroic at the games folder by default. Seed once, then Heroic
    # manages its own config.json from then on.
    gaming.home.activation.seedHeroicGamePath = ''
      cfg="$HOME/.config/heroic/config.json"
      if [ ! -f "$cfg" ]; then
        mkdir -p "$HOME/.config/heroic"
        printf '%s\n' '{"defaultSettings":{"defaultInstallPath":"${gamesDirAbs}/Heroic"}}' > "$cfg"
      fi
    '';

    # Declarative per-game Heroic launch parameters (e.g. -nomovie -windowed
    # for a game whose exclusive-fullscreen present stalls on this display
    # setup). Idempotent: rewrites only lastUsedLaunchOption.parameters.
    gaming.home.activation.seedHeroicLaunchParameters = lib.mkIf (cfg.heroicLaunchParameters != { }) ''
      ${pkgs.python3}/bin/python3 - <<'PY'
      import json, os
      params = json.loads(${lib.escapeShellArg (builtins.toJSON cfg.heroicLaunchParameters)})
      base = os.path.expanduser("~/.config/heroic/GamesConfig")
      for app, p in params.items():
          path = os.path.join(base, app + ".json")
          if not os.path.exists(path):
              continue
          with open(path) as f:
              data = json.load(f)
          entry = data.get(app)
          if isinstance(entry, dict):
              entry["lastUsedLaunchOption"] = {"name": "Default", "type": "basic", "parameters": p}
              with open(path, "w") as f:
                  json.dump(data, f, indent=2)
      PY
    '';

    # Steam Input on for Heroic tiles (see heroicSteamInputPin above). Only
    # where console mode defines the unit: otherwise this alone made a
    # unit with ExecStartPre but no ExecStart, which systemd rejects.
    systemd.user.services.steam-bigpicture-autostart.serviceConfig.ExecStartPre = lib.mkIf (
      cfg.heroic && heroicTiles != { } && (cfg.console.enable or false)
    ) (lib.mkAfter [ "-${heroicSteamInputPin}" ]);
  };
}
