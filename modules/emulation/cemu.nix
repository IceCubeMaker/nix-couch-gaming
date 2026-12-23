# modules/emulation/cemu.nix
# Cemu's own settings, exposed to the Setup Manager and merged into
# ~/.config/Cemu/settings.xml on every rebuild. Controller profiles and
# per-game profiles are separate and never touched.
#
# Cemu needs a valid settings.xml (it rewrites the whole file on save), so the
# merge only runs once Cemu has written its own -- which it does on first
# launch.
# Options: gaming.emulation.cemu.settings.*  — gaming.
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
  ce = cfg.cemu.settings;

  running = cfg.platforms.wiiu.enable;
  # Not just wiiu.enable: that row (and this settings screen) both need the
  # Wii U platform's own bundle still selected too -- a stale enable = true
  # left over from before the bundle changed away shouldn't keep this
  # settings screen visible.
  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.wiiu.enable";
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
    subcategory = "Emulation/Nintendo/Wii U/Settings";
    requires = req;
  };

  # Nested under the Wii U platform itself (Emulation/Nintendo/Wii U),
  # not a bare "Emulation/Cemu" -- that put these settings as a
  # top-level sibling of every *bundle* (Emulation/Sony, .../Nintendo,
  # ...) instead of a child of the one platform they're actually for,
  # so they could sort anywhere relative to the platform's own
  # enable/emulator picker instead of always appearing under it.

  x = xpath: raw: "xml\t${home}/.config/Cemu/settings.xml\t${xpath}\t${raw}\t";
  b = v: if v then "true" else "false";
  pick = map: label: toString map.${label};

  graphicApis = {
    "Vulkan" = 1;
    "OpenGL" = 0;
    "Metal" = 2;
  };
  upsample = {
    "Linear" = 0;
    "Bicubic" = 1;
    "Bicubic (Hermite)" = 2;
    "Nearest" = 3;
  };
  downscale = {
    "Linear" = 0;
    "Bicubic" = 1;
    "Bicubic (Hermite)" = 2;
    "Nearest" = 3;
  };
  vsyncModes = {
    "Off" = 0;
    "Double buffering" = 1;
    "Triple buffering" = 2;
    "Match emulated display" = 3;
  };
  audioApis = {
    "Cubeb" = 3;
    "XAudio2" = 2;
  };
  channels = {
    "Mono" = 0;
    "Stereo" = 1;
    "Surround" = 2;
  };

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: graphics/audio API,
  # scaling mode and the TV sound device are what keeps Cemu working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  cemuOptions = options.gaming.emulation.cemu.settings;
  menuSettings = {
    vsync = v: [ (x "//Graphic/VSync" (pick vsyncModes v)) ];
    upscaleFilter = v: [ (x "//Graphic/UpscaleFilter" (pick upsample v)) ];
    downscaleFilter = v: [ (x "//Graphic/DownscaleFilter" (pick downscale v)) ];
  };
  menuSetting = ms.of { prefix = "cemu"; current = ce; options = cemuOptions; };

  spec = pkgs.writeText "cemu-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (x "//Graphic/api" (pick graphicApis ce.graphicApi))
        (x "//Graphic/FullscreenScaling" (if ce.fullscreenScaling == "Stretch" then "1" else "0"))
        (x "//Graphic/AsyncCompile" (b ce.asyncCompile))
        (x "//Graphic/GX2DrawdoneSync" (b ce.gx2DrawdoneSync))
        (x "//Audio/api" (pick audioApis ce.audioApi))
        # Cemu plays no TV sound at all while TVDevice is empty (its first-run
        # state); "default" is Cubeb's default device, i.e. PipeWire's default sink.
        (x "//Audio/TVDevice" "default")
        (x "//Audio/TVChannels" (pick channels ce.tvChannels))
        (x "//Audio/TVVolume" (toString ce.tvVolume))
        (x "//Audio/delay" (toString ce.audioDelay))
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.cemu.settings = {
    graphicApi = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames graphicApis);
      choices = ms.menuOrder (builtins.attrNames graphicApis);
      default = "Vulkan";
      label = "Graphics backend";
      description = "How Cemu draws the picture. Vulkan is fastest on most systems; OpenGL is the fallback.";
      order = 1;
    };

    vsync = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames vsyncModes);
      choices = ms.menuOrder (builtins.attrNames vsyncModes);
      default = "Off";
      label = "VSync";
      description = "How drawing syncs to the monitor. Off is lowest latency; buffering modes reduce tearing.";
      order = 2;
    };

    upscaleFilter = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames upsample);
      choices = ms.menuOrder (builtins.attrNames upsample);
      default = "Bicubic (Hermite)";
      label = "Upscale filter";
      description = "How the picture is enlarged. Bicubic (Hermite) is a sharp, balanced default.";
      order = 3;
    };

    downscaleFilter = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames downscale);
      choices = ms.menuOrder (builtins.attrNames downscale);
      default = "Linear";
      label = "Downscale filter";
      description = "How the picture is shrunk when the window is smaller than the render size.";
      order = 4;
    };

    fullscreenScaling = mk {
      kind = "enum";
      type = types.enum [
        "Keep aspect ratio"
        "Stretch"
      ];
      choices = [
        "Keep aspect ratio"
        "Stretch"
      ];
      default = "Keep aspect ratio";
      label = "Fullscreen scaling";
      description = "Keep the picture's shape in full screen, or stretch it to fill the display.";
      order = 5;
    };

    asyncCompile = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Asynchronous shaders";
      description = "Build shaders in the background to reduce stutter, at a small risk of visual glitches.";
      order = 6;
    };

    gx2DrawdoneSync = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "GX2 draw-done sync";
      description = "Accurate GPU sync that most games need. Turn off only if a game runs very slowly.";
      order = 7;
    };

    audioApi = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames audioApis);
      choices = ms.menuOrder (builtins.attrNames audioApis);
      default = "Cubeb";
      label = "Audio backend";
      description = "How Cemu sends sound to the system. Cubeb is the safe default on Linux.";
      order = 8;
    };

    tvChannels = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames channels);
      choices = ms.menuOrder (builtins.attrNames channels);
      default = "Stereo";
      label = "TV channels";
      description = "How many audio channels to output for the TV.";
      order = 9;
    };

    tvVolume = mk {
      kind = "int";
      type = types.int;
      default = 50;
      label = "TV volume";
      description = "Cemu's own TV volume, from 0 to 100.";
      order = 10;
    };

    audioDelay = mk {
      kind = "int";
      type = types.int;
      default = 2;
      label = "Audio delay (ms)";
      description = "Small delay to keep sound in step with the picture.";
      order = 11;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.cemu = {
      title = "Nintendo Wii U (Cemu)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = cemuOptions.${name}; })
      ) menuSettings;
    };

    gaming.home.activation.emulationCemuSettings = ''
      export PATH="${
        lib.makeBinPath [
          pkgs.xmlstarlet
          pkgs.lua5_3
          pkgs.coreutils
        ]
      }:$PATH"
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation/emulation-settings.lua} ${spec}
    '';
  };
}
