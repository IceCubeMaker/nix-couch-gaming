# modules/emulation/switch2.nix
# Declarative Switch 2 emulators and Steam-ready launchers for the two games chillputer plays: OoT through Fritchii, Pokopia through upstream Eglantine (PokeDinner kept for reference).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.gaming.emulation.switch2;
  user = config.gaming.user;
  # Injected at the top of each launcher: when Steam starts the tile, hand it
  # to the play-together donor (the ROM tiles' path), so overlay, Steam Input
  # and Remote Play Together apply. The donor replays the launcher name via
  # bigpicture-retroarch, whose appDispatches case runs the same launcher with
  # PLAY_TOGETHER_INNER=1, which skips the redirect.
  playTogetherRedirect = config.gaming.bigpicture.playTogetherRedirect or "";
  nvidiaIcd = lib.optionalString (
    config.hardware.nvidia.package != null
  ) "export VK_ICD_FILENAMES=${config.hardware.nvidia.package}/share/vulkan/icd.d/nvidia_icd.json";

  mkEmulator =
    {
      pname,
      version,
      url,
      hash,
      homepage,
    }:
    pkgs.appimageTools.wrapType2 {
      inherit pname version;
      src = pkgs.fetchurl { inherit url hash; };
      # Qt 6.5+'s xcb plugin needs libxcb-cursor; PokeDinner's AppImage doesn't
      # bundle it and aborted before drawing a window.
      extraPkgs = p: [ p.libxcb-cursor ];
      # chillputer is X11 (openbox); force Qt's X11 backend and the matching NVIDIA ICD.
      profile = ''
        export QT_QPA_PLATFORM=xcb
        ${nvidiaIcd}
      '';
      meta = {
        description = "Switch 2 emulator (${pname} ${version})";
        inherit homepage;
        license = lib.licenses.gpl3Only;
        mainProgram = pname;
        platforms = [ "x86_64-linux" ];
        sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
      };
    };

  emulators = {
    fritchii = mkEmulator {
      pname = "fritchii";
      version = "6.5";
      url = "https://github.com/Frizti/Fritchii/releases/download/fritchii-v6.5/Fritchii-v6.5-Linux-x86_64.AppImage";
      hash = "sha256-gEtnm3IMgrtc7ixfaKxZxfvo/8fxavN3a6HEoV0NJD0=";
      homepage = "https://github.com/Frizti/Fritchii";
    };
    lichii = mkEmulator {
      pname = "lichii";
      version = "410";
      url = "https://github.com/zortos293/Lichii/releases/download/build-410/lichii-linux-x86_64-pgo.AppImage";
      hash = "sha256-HQAUyFh1nccKu1XL0UCf0X0JwJFDA+YTjvHq65lJgYU=";
      homepage = "https://github.com/zortos293/Lichii";
    };
    pokedinner = mkEmulator {
      pname = "pokedinner";
      version = "2.5.0";
      url = "https://git.eden-emu.dev/Franseven/PokeDinner-a-Eglantine-Fork/releases/download/2.5.0/Eglantine-PokeDinner-2.5.0-linux-x86_64.AppImage";
      hash = "sha256-l91FM6IAajoFi2mzxfEOptwZ9CYZKfFp3DPA6CLAIbg=";
      homepage = "https://git.eden-emu.dev/Franseven/PokeDinner-a-Eglantine-Fork";
    };
    eglantine = mkEmulator {
      pname = "eglantine";
      version = "daily-20261209";
      url = "https://github.com/Eglantine-Community/Eglantine/releases/download/daily-20261209/eglantine-linux-x86_64.AppImage";
      hash = "sha256-MJwlfJDXFjCrKHl1cTk+q+0IsM4zXy8GNxDO+ZDs9kQ=";
      homepage = "https://github.com/Eglantine-Community/Eglantine";
    };
  };

  # Steam's virtual pads, players 1-4 by port. Eden-family emulators zero the
  # name CRC in SDL GUIDs (input_common/drivers/sdl_driver.cpp GetGUID), so all
  # Steam pads share this GUID, the same one bigpicture-controller-prep gives
  # Ryujinx. Raw joystick ids of the X-Box 360 layout; faces mapped by position
  # like a Switch pad (Switch A on the right button, B on the bottom), unlike the
  # Ryujinx config.
  steamGuid = "03000000de280000ff11000001000000";
  padControls =
    port:
    let
      dev = "engine:sdl,port:${toString port},guid:${steamGuid}";
      btn = n: "${dev},button:${toString n}";
      hat = d: "${dev},hat:0,direction:${d}";
      trig = a: "${dev},axis:${toString a},threshold:0.5,invert:+";
      stick =
        x: y:
        "${dev},axis_x:${toString x},axis_y:${toString y},offset_x:0,offset_y:0,invert_x:+,invert_y:+,deadzone:0.15,range:0.95";
    in
    {
      connected = "true";
      type = "0";
      button_a = btn 1;
      button_b = btn 0;
      button_x = btn 3;
      button_y = btn 2;
      button_l = btn 4;
      button_r = btn 5;
      button_minus = btn 6;
      button_plus = btn 7;
      button_home = btn 8;
      button_lstick = btn 9;
      button_rstick = btn 10;
      button_zl = trig 2;
      button_zr = trig 5;
      button_dup = hat "up";
      button_ddown = hat "down";
      button_dleft = hat "left";
      button_dright = hat "right";
      lstick = stick 0 1;
      rstick = stick 3 4;
    };
  # The launcher's settings for qt-config.ini as one INI snippet, merged in
  # a single crudini call (one process per key took ~7 s per launch).
  # QSettings reads unquoted commas as a list, so every pad value is quoted.
  qtConfigSnippet =
    name:
    pkgs.writeText "${name}-qt-config.ini" (
      "[Controls]\n"
      + lib.concatStrings (
        lib.concatMap (
          port:
          lib.mapAttrsToList (key: value: ''
            player_${toString port}_${key} = "${value}"
            player_${toString port}_${key}\default = false
          '') (padControls port)
        ) [ 0 1 2 3 ]
      )
      # Exclusive fullscreen (1) stays black on NVIDIA X11; borderless (0) works.
      + ''
        [Renderer]
        fullscreen_mode = 0
        fullscreen_mode\default = false
      ''
      # Nightly builds otherwise open an "Update Available" window at every
      # start, which a controller can't dismiss; Nix pins the version anyway.
      + ''
        [UI]
        check_for_updates = false
        check_for_updates\default = false
      ''
    );

  # Per-game settings ("Section/key" = value) as an INI snippet. Eden ignores
  # a value whose "\default" flag is true (it writes that on exit), so each
  # key except the "\use_global" switches also gets "<key>\default = false".
  gameSettingsSnippet =
    name: gameSettings:
    let
      split = key: {
        section = lib.head (lib.splitString "/" key);
        key = lib.last (lib.splitString "/" key);
      };
      bySection = lib.groupBy (e: e.section) (
        lib.mapAttrsToList (k: value: split k // { inherit value; }) gameSettings
      );
    in
    pkgs.writeText "${name}-game.ini" (
      lib.concatStrings (
        lib.mapAttrsToList (
          section: entries:
          "[${section}]\n"
          + lib.concatMapStrings (
            e:
            "${e.key} = ${e.value}\n"
            + lib.optionalString (!lib.hasSuffix "\\use_global" e.key) "${e.key}\\default = false\n"
          ) entries
        ) bySection
      )
    );

  # Finds the user's own dump by title ID, so the Steam tile survives a rename
  # or a switch between NSP/NUP files and extracted update/exefs dumps. A loose
  # dump is opened through exefs/main (the emulator finds romfs next to exefs),
  # newest update first. `dataName` is the emulator's XDG dir name.
  mkLauncher =
    {
      name,
      emulator,
      binName,
      dataName,
      titleId,
      gameSettings ? { },
    }:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [
        pkgs.crudini
        pkgs.coreutils
      ];
      text = ''
        # Steam started this tile: relaunch through the play-together donor
        # (Remote Play Together, Steam Input, overlay), like the ROM tiles.
        set -- ${lib.escapeShellArg name}
        ${playTogetherRedirect}

        romDir=${lib.escapeShellArg cfg.romDir}
        titleId=${lib.escapeShellArg titleId}
        game=""
        for candidate in "$romDir"/*"$titleId"*; do
          [ -e "$candidate" ] || continue
          game="$candidate"
          if [ -d "$candidate" ]; then
            game=""
            mapfile -t mains < <(printf '%s\n' "$candidate"/updates/*/exefs/main | sort -V -r)
            for main in "''${mains[@]}" "$candidate"/base/exefs/main "$candidate"/exefs/main; do
              [ -f "$main" ] && game="$main" && break
            done
          fi
          break
        done
        if [ -z "$game" ]; then
          echo "No dumped game for ${titleId} in $romDir" >&2
          exit 1
        fi

        # Keys and firmware from Ryujinx, so no "keys missing" box and NSP/XCI dumps load.
        data="''${XDG_DATA_HOME:-$HOME/.local/share}/${dataName}"
        conf="''${XDG_CONFIG_HOME:-$HOME/.config}/${dataName}"
        ryu="$HOME/.config/Ryujinx"
        mkdir -p "$data/keys" "$data/nand/system/Contents" "$conf/custom"
        for k in prod.keys title.keys; do
          [ -e "$data/keys/$k" ] || [ ! -e "$ryu/system/$k" ] || ln -s "$ryu/system/$k" "$data/keys/$k"
        done
        reg="$data/nand/system/Contents/registered"
        if [ -d "$ryu/bis/system/Contents/registered" ] && { [ ! -e "$reg" ] || [ -z "$(ls -A "$reg")" ]; }; then
          rmdir "$reg" 2>/dev/null || true
          ln -s "$ryu/bis/system/Contents/registered" "$reg"
        fi

        # One crudini pass per file; crudini rewrites the file only when a
        # value actually changes.
        ini="$conf/qt-config.ini"
        touch "$ini"
        crudini --merge "$ini" < ${qtConfigSnippet name}
        ${lib.optionalString (gameSettings != { }) ''
          crudini --merge "$conf/custom/${titleId}.ini" < ${gameSettingsSnippet name gameSettings}
        ''}
        # Steam injects gameoverlayrenderer.so through LD_PRELOAD. It cannot attach
        # to these Qt windows (same limit the Azahar patch works around) and its own
        # renderer has been asserting, which took Fritchii's heap down with it. Drop
        # the injection for the emulator only: the donor keeps the Steam identity, so
        # Remote Play Together and the on-screen game audio are unaffected.
        exec env -u LD_PRELOAD ${emulator}/bin/${binName} -f -g "$game"
      '';
    };

  launchers = {
    oot = mkLauncher {
      name = "switch2-oot";
      emulator = emulators.fritchii;
      binName = "fritchii";
      dataName = "fritchii";
      titleId = "0400486024DEC000";
    };
    pokopia = mkLauncher {
      name = "switch2-pokopia";
      # Upstream Eglantine: PokeDinner 2.5.0 hangs on a black screen at boot (startup race fixed upstream).
      # Its own XDG dir; the launcher creates it first, so no "migrate LegacyEden data" box.
      emulator = emulators.eglantine;
      binName = "eglantine";
      dataName = "eglantine";
      titleId = "0400A3A01EE4C000";
      # Pokopia needs the 12 GiB memory layout (4); with the default it runs out
      # of memory (the "Pokopia Fix" repair tool sets only this).
      gameSettings = {
        "Core/memory_layout_mode\\use_global" = "false";
        "Core/memory_layout_mode" = "4";
      };
    };
  };
in
{
  options.gaming.emulation.switch2 = {
    enable = lib.mkEnableOption "declarative Switch 2 emulators and Steam launchers";
    romDir = lib.mkOption {
      type = lib.types.str;
      default = "${config.gaming.gamesPath}/ROMs/Switch2";
      defaultText = lib.literalExpression ''"''${config.gaming.gamesPath}/ROMs/Switch2"'';
      description = "Folder containing your own dumped Switch 2 games.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      emulators.fritchii
      emulators.lichii
      emulators.pokedinner
      launchers.oot
      launchers.pokopia
    ];
    systemd.tmpfiles.rules = [ "d ${cfg.romDir} 0775 ${user} users -" ];
  };
}
