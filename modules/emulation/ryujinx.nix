# modules/emulation/ryujinx.nix
# Ryujinx's own settings, exposed to the Setup Manager and merged into
# ~/.config/Ryujinx/Config.json on every rebuild. Per-game configs and the
# emulated NAND are separate and never touched.
#
# Ryujinx needs a complete Config.json (an incomplete one crashes it), so the
# merge only runs once Ryujinx has written its own -- which it does on first
# launch.
# Options: gaming.emulation.ryujinx.settings.*  — gaming.
{
  config,
  options,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption types;
  cfg = config.gaming.emulation;
  user = config.gaming.user;
  home = "/home/${user}";
  ry = cfg.ryujinx.settings;

  running = cfg.platforms.switch.enable;
  # Not just switch.enable: see gaming/emulation/cemu.nix's req for why the bundle
  # needs to be checked too, not just the platform's own stale enable value.
  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.switch.enable";
      }
      {
        op = "in";
        path = "gaming.emulation.bundle";
        values = [
          "all"
          "nintendo"
        ];
      }
    ];
  };

  mk = import ./mk-setting.nix {
    inherit lib mkOption;
    subcategory = "Emulation/Nintendo/Switch/Settings";
    requires = req;
  };

  # Nested under the Switch platform itself -- see gaming/emulation/cemu.nix's
  # subcategory comment for why.

  j =
    target: value: "json\t${home}/.config/Ryujinx/Config.json\t${target}\t\t${builtins.toJSON value}";

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: graphics backend, docked mode, full screen, CPU/memory modes, the controller applet and the time zone are what keeps Ryujinx working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  ryujinxOptions = options.gaming.emulation.ryujinx.settings;
  menuSettings = {
    resScale = v: [ (j ".res_scale" v) ];
    maxAnisotropy = v: [ (j ".max_anisotropy" v) ];
    shaderCache = v: [ (j ".enable_shader_cache" v) ];
  };
  # Menu values for settings whose type doesn't list them.
  menuValues = {
    resScale = [
      1
      2
      3
      4
    ];
    maxAnisotropy = [
      (-1.0)
      2.0
      4.0
      8.0
      16.0
    ];
  };
  # What the menu shows for those values.
  menuLabels = {
    resScale = ms.scaleLabel;
    maxAnisotropy = v: if v < 0 then "Game decides" else "${toString (builtins.floor v)}x";
  };
  menuSetting = ms.of {
    prefix = "ryujinx";
    current = ry;
    options = ryujinxOptions;
    inherit menuValues menuLabels;
  };

  spec = pkgs.writeText "ryujinx-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (j ".graphics_backend" ry.graphicsBackend)
        (j ".res_scale_custom" ry.resScaleCustom)
        (j ".enable_ptc" ry.ptc)
        (j ".enable_fs_integrity_checks" ry.fsIntegrityChecks)
        (j ".docked_mode" ry.dockedMode)
        (j ".start_fullscreen" ry.startFullscreen)
        (j ".audio_volume" ry.audioVolume)
        (j ".memory_manager_mode" ry.memoryManagerMode)
        (j ".ignore_applet" ry.ignoreControllerApplet)
        (j ".system_time_zone" ry.timeZone)
        (j ".system_time_offset" 0)
        (j ".match_system_time" true)
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.ryujinx.settings = {
    graphicsBackend = mk {
      kind = "enum";
      type = types.enum [
        "Vulkan"
        "OpenGl"
      ];
      choices = [
        "Vulkan"
        "OpenGl"
      ];
      default = "Vulkan";
      label = "Graphics backend";
      description = "How Ryujinx draws the picture. Vulkan is fastest on most systems; OpenGL is the fallback.";
      order = 1;
    };

    resScale = mk {
      kind = "int";
      type = types.int;
      default = 1;
      label = "Resolution scale";
      description = "Render scale. 1x is native; higher looks sharper and needs a stronger GPU.";
      order = 2;
    };

    resScaleCustom = mk {
      kind = "float";
      type = types.float;
      default = 1.0;
      label = "Custom scale";
      description = "A finer resolution scale used when the one above is set to a custom value.";
      order = 3;
    };

    maxAnisotropy = mk {
      kind = "float";
      type = types.float;
      default = -1.0;
      label = "Anisotropic filtering";
      description = "Sharpen textures seen at an angle. 16x is sharpest.";
      order = 4;
    };

    shaderCache = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Store shaders";
      description = "Keep compiled shaders on disk so later runs avoid stutter. Leave on.";
      order = 5;
    };

    ptc = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Translate at first run";
      description = "Pre-compile game code the first time it runs for smoother later sessions.";
      order = 6;
    };

    fsIntegrityChecks = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Check savedata integrity";
      description = "Verify save files when loading. Leave on unless a game refuses to start.";
      order = 7;
    };

    dockedMode = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Docked mode";
      description = "Run as a TV-connected Switch for higher resolution, instead of handheld mode.";
      order = 8;
    };

    startFullscreen = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Start full screen";
      description = "Open games full screen instead of in a window.";
      order = 9;
    };

    audioVolume = mk {
      kind = "float";
      type = types.float;
      default = 1.0;
      label = "Volume";
      description = "Ryujinx's own volume, from 0 (silent) to 1 (full).";
      order = 10;
    };

    memoryManagerMode = mk {
      kind = "enum";
      type = types.enum [
        "HostMappedUnsafe"
        "HostMapped"
        "HostTracked"
        "Software"
      ];
      choices = [
        "HostMappedUnsafe"
        "HostMapped"
        "HostTracked"
        "Software"
      ];
      default = "HostMappedUnsafe";
      label = "Memory manager";
      description = "How guest memory is mapped. HostMappedUnsafe is fastest; the others are slower but stricter.";
      order = 11;
    };

    ignoreControllerApplet = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Ignore controller applet";
      description = "Skip the emulated Switch controller-setup screen some games open at boot (Tomodachi Life does). Inputs keep working from Ryujinx's controller settings.";
      order = 12;
    };

    timeZone = mk {
      kind = "str";
      type = types.str;
      default = if config.time.timeZone != null then config.time.timeZone else "UTC";
      label = "Console time zone";
      description = "Time zone the emulated Switch uses. Defaults to this machine's NixOS time zone so in-game local time matches the clock.";
      order = 13;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.ryujinx = {
      title = "Nintendo Switch (Ryujinx)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = ryujinxOptions.${name}; })
      ) menuSettings;
    };

    gaming.home.activation.emulationRyujinxSettings = ''
      export PATH="${
        lib.makeBinPath [
          pkgs.jq
          pkgs.lua5_3
          pkgs.coreutils
        ]
      }:$PATH"
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation/emulation-settings.lua} ${spec}
    '';
  };
}
