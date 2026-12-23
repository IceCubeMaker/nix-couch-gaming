# modules/games/game-settings-app.nix
# Emulator Settings: a fullscreen, controller-friendly window (tools/game-settings,
# built on guikit) for the emulators' graphics and performance settings and
# the game-mods mod manager, also as a Big Picture tile.
#
# What it shows comes from here, at build time: every option under the
# emulator settings sections below, with its label, description, kind,
# choices and the value this generation actually has, as one JSON file. So
# the window opens instantly and always matches the running config.
#
# What it changes goes to the setup's game-settings.json (see
# game-settings-overrides.nix, which the setup imports and which tells this
# module where that file is). Saving then runs `game-settings-apply`: a boot
# build of the setup (scripts/quiet-rebuild.sh), then the new generation's
# home-manager activation, which is what writes the emulators' own config
# files -- so changes reach the emulators at once, without a live system
# switch under a running Steam.
#
# Options: gaming.settingsApp.*  — gaming.
{
  config,
  lib,
  pkgs,
  options,
  ...
}:

let
  inherit (lib)
    mkIf
    mkOption
    mkEnableOption
    types
    ;
  cfg = config.gaming.settingsApp;
  em = config.gaming.emulation;
  p = em.platforms;

  # Sections in the order the sidebar shows them, each shown only when its
  # emulator is in use.
  sections = lib.filter (s: s.show) [
    {
      id = "cemu-graphics";
      title = "Wii U graphics";
      sub = "Cemu graphic packs";
      path = [
        "emulation"
        "cemu"
        "graphics"
      ];
      show = p.wiiu.enable;
    }
    {
      id = "cemu";
      title = "Wii U";
      sub = "Cemu";
      path = [
        "emulation"
        "cemu"
        "settings"
      ];
      show = p.wiiu.enable;
    }
    {
      id = "dolphin";
      title = "GameCube & Wii";
      sub = "Dolphin";
      path = [
        "emulation"
        "dolphin"
        "settings"
      ];
      show = p.gc.enable || p.wii.enable;
    }
    {
      id = "ryujinx";
      title = "Switch";
      sub = "Ryujinx";
      path = [
        "emulation"
        "ryujinx"
        "settings"
      ];
      show = p.switch.enable;
    }
    {
      id = "azahar";
      title = "3DS";
      sub = "Azahar";
      path = [
        "emulation"
        "azahar"
        "settings"
      ];
      show = p.n3ds.enable;
    }
    {
      id = "gopher64";
      title = "Nintendo 64";
      sub = "Gopher64";
      path = [
        "emulation"
        "gopher64"
        "settings"
      ];
      show = p.n64.enable && p.n64.emulator == "Gopher64";
    }
    {
      id = "retroarch";
      title = "Retro consoles";
      sub = "RetroArch (NES, SNES, Game Boy, DS)";
      path = [
        "emulation"
        "retroarch"
        "settings"
      ];
      show = em.retroarch.enable;
    }
  ];

  # Choices: the option's own meta list, else the values of an enum type.
  choicesOf =
    o:
    o.meta.choices
      or (if (o.type.name or "") == "enum" then o.type.functor.payload.values or null else null);

  # Couch Settings' menu labels (menu-setting.nix), by menu id "<section id>.<option>":
  # [ [ value label ] ... ], so both menus use the same words ("60 FPS (default)").
  menuLabels = lib.listToAttrs (
    lib.concatMap (
      m: map (e: lib.nameValuePair e.id (lib.zipListsWith (v: l: [ v l ]) e.values e.labels)) m.settings
    ) (lib.attrValues (config.gaming.emulation.menus or { }))
  );

  optionMeta = s: name: o: {
    labels = menuLabels."${s.id}.${name}" or null;
    key = lib.concatStringsSep "." ([ "gaming" ] ++ s.path ++ [ name ]);
    label = o.label or name;
    description = o.description or "";
    kind = o.meta.kind or "str";
    choices = choicesOf o;
    order = o.meta.order or 0;
    default = o.default or null;
    value = lib.attrByPath (s.path ++ [ name ]) null config.gaming;
  };

  sectionMeta = s: {
    inherit (s) id title sub;
    options = lib.sort (a: b: a.order < b.order) (
      lib.mapAttrsToList (optionMeta s) (
        lib.filterAttrs (_: lib.isOption) (lib.attrByPath s.path { } options.gaming)
      )
    );
  };

  meta = pkgs.writeText "game-settings-meta.json" (
    builtins.toJSON {
      overridesFile = cfg.overridesFile;
      sections = map sectionMeta sections;
      mods = config.gaming.emulation.mods.enable or false;
      # What decides whether a mod can take effect here: texture packs for N64
      # install into RetroArch's Mupen64Plus core, port mods into the native ports.
      n64Emulator = p.n64.emulator or "";
      nativePorts = config.gaming.emulation.mods.nativePorts or false;
    }
  );

  # game-settings-apply: boot-build the active setup, then run the new
  # generation's home-manager activation. One line per step for the window;
  # the final "done:" says whether a restart is still needed.
  apply = pkgs.writeShellApplication {
    name = "game-settings-apply";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
    ];
    text = ''
      # Started from a Steam tile the PATH is Steam's minimal one: the setuid
      # sudo (/run/wrappers/bin) and the system tools quiet-rebuild needs
      # would be missing.
      export PATH="/run/wrappers/bin:/run/current-system/sw/bin:$PATH"
      echo "step: Building the new settings..."
      out=$(${cfg.rebuildCommand} 2>&1)
      log=$(printf '%s\n' "$out" | sed -n 's/^log: //p' | head -1)
      [ -n "$log" ] || { echo "error: the build did not start: $out"; exit 1; }
      # optional "pid: <n>" from the rebuild command: the process to watch
      pid=$(printf '%s\n' "$out" | sed -n 's/^pid: //p' | head -1)
      marker() { grep -aoE '=== REBUILD (OK|FAILED[^=]*) ===' "$log" 2>/dev/null | tail -1 || true; }
      # A rebuild that dies without writing its marker (killed, OOM, a custom
      # command that crashed) must not leave the window at "Saving..." forever.
      deadline=$(( $(date +%s) + 3 * 3600 ))
      until result=$(marker) && [ -n "$result" ]; do
        if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
          result=$(marker) # it may have finished between the two checks
          [ -n "$result" ] && break
          echo "error: the build stopped without finishing, see $log"
          tail -20 "$log" 2>/dev/null | sed 's/^/log: /' || true
          exit 1
        fi
        if [ "$(date +%s)" -ge "$deadline" ]; then
          echo "error: the build is still not done after 3 hours, see $log"
          exit 1
        fi
        sleep 3
        # || true: under errexit+pipefail a log with no such line yet ended the script
        line=$(grep -aE 'building|copying|evaluat' "$log" 2>/dev/null | tail -1 | cut -c1-120 || true)
        [ -z "$line" ] || echo "progress: $line"
      done
      case "$result" in
        *OK*) ;;
        *) echo "error: the build failed, see $log"; tail -20 "$log" | sed 's/^/log: /'; exit 1 ;;
      esac
      echo "step: Applying to the emulators..."
      gen=$(readlink -f /nix/var/nix/profiles/system)
      # `nixos-rebuild boot` (the default) leaves the running system on the
      # old generation until the next restart; a switch makes it current.
      if [ "$gen" = "$(readlink -f /run/current-system)" ]; then switched=1; else switched=; fi
      hm=$(grep -o '/nix/store/[a-z0-9]*-home-manager-generation' "$gen/etc/systemd/system/home-manager-$USER.service" 2>/dev/null | head -1 || true)
      if [ -n "$hm" ]; then
        # the new generation's own activation: emulator configs change now
        "$hm/activate" >/dev/null 2>&1 || { echo "error: applying the settings failed"; exit 1; }
        if [ -n "$switched" ]; then
          echo "done: Saved. The new settings are active."
        else
          echo "done: Saved. Emulator settings are active; the rest needs a restart."
        fi
      elif [ -n "$switched" ]; then
        # Without home-manager the steps live in a user oneshot service.
        if ${pkgs.systemd}/bin/systemctl --user restart gaming-home-activation >/dev/null 2>&1; then
          echo "done: Saved. The new settings are active."
        else
          echo "done: Saved. The new settings apply at the next login."
        fi
      else
        # That service is still the running system's, with the old values:
        # restarting it would apply nothing new.
        echo "done: Saved. The new settings apply after a restart."
      fi
    '';
  };

  launcher = pkgs.writeShellScriptBin "game-settings" ''
    # From a Big Picture tile this runs inside Steam's runtime container,
    # which has no /etc/nixos (nothing to save to) and no working sudo (no
    # build), and misses font files. So hand over to the user's systemd: the
    # window runs as a normal session program, and --wait keeps the tile
    # "running" in Steam until it closes.
    if [ -n "''${SteamGameId:-}" ] && [ -z "''${GAME_SETTINGS_HOST:-}" ]; then
      exec ${pkgs.systemd}/bin/systemd-run --user --wait --collect --quiet \
        --unit="game-settings-$$" --setenv=GAME_SETTINGS_HOST=1 \
        /run/current-system/sw/bin/game-settings "$@"
    fi
    # Readable from the couch: 2x on a 4K desktop, and somewhat larger text
    # on any (on 1080p the window is otherwise sized for a desk).
    h=$(${pkgs.xrandr}/bin/xrandr --current 2>/dev/null | ${pkgs.gnused}/bin/sed -n 's/^Screen 0:.* current [0-9]* x \([0-9]*\),.*/\1/p')
    if [ "''${h:-0}" -ge 2000 ]; then export GDK_SCALE=2; fi
    export GDK_DPI_SCALE=1.3
    export GAME_SETTINGS_META=${meta}
    export GAME_SETTINGS_APPLY=${apply}/bin/game-settings-apply
    # absolute: a Steam tile starts this with Steam's minimal PATH
    exec ${toString cfg.guiCommand} "$@"
  '';

  # The Big Picture tile's own cover, banner, hero, logo and icon, drawn in
  # the theme's palette (tools/game-settings/tile-art.py).
  tileArt =
    pkgs.runCommandLocal "game-settings-tile-art"
      {
        nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.pillow ])) ];
        palette = builtins.toJSON config.gaming.palette;
        passAsFile = [ "palette" ];
      }
      ''
        python3 -I ${../../tools/game-settings/tile-art.py} "$palettePath" \
          ${pkgs.inter}/share/fonts/truetype/Inter.ttc $out
      '';
in
{
  options.gaming.settingsApp = {
    enable = mkEnableOption "the Emulator Settings app" // {
      default = false;
      description = "A fullscreen, controller-friendly window for the emulators' graphics and performance settings and the mod manager, also as a tile in Steam Big Picture.";
    };

    tileArt = mkOption {
      type = types.str;
      default = "${tileArt}";
      readOnly = true;
      internal = true;
      description = "The folder with the tile's art, for gaming.bigpicture.steamShortcuts.apps.<title>.art.";
    };

    rebuildCommand = mkOption {
      type = types.str;
      default = "${pkgs.writeShellScript "game-settings-rebuild" ''
        # Starts `nixos-rebuild boot` in the background; needs sudo without a
        # password for nixos-rebuild (a controller can't type one).
        log=$(mktemp /tmp/game-settings-rebuild.XXXXXX.log)
        echo "log: $log"
        (
          if sudo -n /run/current-system/sw/bin/nixos-rebuild boot >>"$log" 2>&1
          then echo "=== REBUILD OK ===" >>"$log"
          else echo "=== REBUILD FAILED $? ===" >>"$log"
          fi
        ) </dev/null >/dev/null 2>&1 &
        echo "pid: $!"
      ''}";
      defaultText = lib.literalMD "`sudo -n nixos-rebuild boot` in the background";
      description = ''
        Starts the rebuild after the app saved: prints `log: <file>` and returns
        at once; the log ends with `=== REBUILD OK ===` or `=== REBUILD FAILED <n> ===`.
        It may also print `pid: <n>`, the background process doing the rebuild:
        the app then reports an error as soon as that process is gone without
        a marker, instead of waiting out its 3-hour limit.
        The default needs passwordless sudo for nixos-rebuild, e.g.
        `security.sudo.extraRules = [{ users = [ "alex" ]; commands = [{ command = "/run/current-system/sw/bin/nixos-rebuild"; options = [ "NOPASSWD" ]; }]; }];`
      '';
    };

    guiCommand = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "/run/current-system/sw/bin/game-settings-gui";
      description = ''
        The program that draws the window (tools/game-settings/game-settings-gui.py,
        given the settings as GAME_SETTINGS_META). It is built on the guikit GTK
        library, which this flake does not package, so the app needs you to
        install that program and give its absolute path here; until then the
        app stays off (gaming.couchMode leaves it off, enabling it by hand fails
        with an explanation).
      '';
    };

    overridesFile = mkOption {
      type = types.str;
      default = "";
      internal = true;
      description = "The setup's game-settings.json, set by game-settings-overrides.nix; where the app saves.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.overridesFile != "";
        message = "gaming.settingsApp needs the setup to import modules/games/game-settings-overrides.nix with its game-settings.json, so the app knows where to save.";
      }
      {
        assertion = cfg.guiCommand != null;
        message = "gaming.settingsApp needs gaming.settingsApp.guiCommand: the window (tools/game-settings/game-settings-gui.py) is built on guikit, which this flake does not install.";
      }
    ];
    environment.systemPackages = [
      launcher
      apply
    ];

    # Steam Input off for the Big Picture tile (when there is one): Steam
    # otherwise also reads the pad while the window is open and acts on it
    # (A brought Big Picture to the front), next to gamepad-nav, which is what
    # drives the window (kit.pad_ui). Guide still reaches Steam. The tile's
    # appid is Steam's crc32 of the quoted exe + name, as in
    # bigpicture-steam-shortcuts-vdf.lua. Before Big Picture starts, after the
    # shortcuts are written. Console mode only: it defines that unit.
    systemd.user.services.steam-bigpicture-autostart.serviceConfig.ExecStartPre =
      lib.mkIf
        (
          (config.gaming.console.enable or false)
          && config.gaming.bigpicture.steamShortcuts.apps ? "Emulator Settings"
        )
        (
          lib.mkAfter [
            "-${pkgs.writeShellScript "game-settings-steam-input" ''
              app=${lib.escapeShellArg "Emulator Settings"}
              exe=${lib.escapeShellArg config.gaming.bigpicture.steamShortcuts.apps."Emulator Settings".exe}
              id=$(${pkgs.python3}/bin/python3 -I -c 'import sys, zlib; print(zlib.crc32(("\"" + sys.argv[1] + "\"" + sys.argv[2]).encode()) | 0x80000000)' "$exe" "$app")
              exec ${pkgs.python3}/bin/python3 ${../../scripts/steam/steam-launch-options.py} --steam-input "$id" 0
            ''}"
          ]
        );
  };
}
