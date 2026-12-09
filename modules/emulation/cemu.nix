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
  ms = import ./menu-setting.nix { inherit lib; };

  # Nested under the Wii U platform itself (Emulation/Nintendo/Wii U),
  # not a bare "Emulation/Cemu" -- that put these settings as a
  # top-level sibling of every *bundle* (Emulation/Sony, .../Nintendo,
  # ...) instead of a child of the one platform they're actually for,
  # so they could sort anywhere relative to the platform's own
  # name (and, worse, a bundle-less user with the setup's defaults
  # could still land in a blank "Emulation/Cemu" screen through the
  # tree). Subcategory is taken over wholesale by the helper.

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

  # Menu settings: picture/perf taste. vsync (no fixed comment) -> menu.
  # upsample/downscale filters -> menu. tvVolume -> menu (player preference).
  menuValues = {
    vsync = builtins.attrNames vsyncModes;
    upsampleFilter = builtins.attrNames upsample;
    downscaleFilter = builtins.attrNames downscale;
    tvVolume = [
      "0"
      "25"
      "50"
      "75"
      "100"
    ];
  };
  # helper uses option values; tvVolume is int option, give explicit list
  menuSettings = {
    vsync = v: [ (x "//Graphic/VSync" (pick vsyncModes v)) ];
    upscaleFilter = v: [ (x "//Graphic/UpscaleFilter" (pick upsample v)) ];
    downscaleFilter = v: [ (x "//Graphic/DownscaleFilter" (pick downscale v)) ];
    tvVolume = v: [ (x "//Audio/TVVolume" (toString v)) ];
  };

  specLines = [
    (x "//Graphic/api" (pick graphicApis ce.graphicApi))
    (x "//Graphic/FullscreenScaling" (if ce.fullscreenScaling == "Stretch" then "1" else "0"))
    (x "//Graphic/AsyncCompile" (b ce.asyncCompile))
    (x "//Graphic/GX2DrawdoneSync" (b ce.gx2DrawdoneSync))
    (x "//Audio/api" (pick audioApis ce.audioApi))
    (x "//Audio/TVDevice" "default")
    (x "//Audio/TVChannels" (pick channels ce.tvChannels))
    (x "//Audio/AudioDelay" (toString ce.audioDelay))
  ];
  spec = pkgs.writeText "cemu-settings.spec" (
    lib.concatStringsSep "\n" (
      specLines
      ++ lib.concatLists (
        lib.mapAttrsToList (
          name: lines:
          ms.lines (
            let
              optPath = options.gaming.emulation.cemu.settings.${name};
              base = {
                id = "cemu.${name}";
                current = ce.${name};
              };
            in
            base
            // {
              values = menuValues.${name} or (ms.valuesOfOption optPath);
              lines = lines;
            }
          )
        ) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.cemu.settings = {
    graphicApi = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames graphicApis);
      choices = builtins.attrNames graphicApis;
      default = "Vulkan";
      label = "Graphics API";
      description = "Which graphics API to draw with. Vulkan is the usual pick; OpenGL is the fallback if it stutters.";
      order = 1;
    };

    vsync = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames vsyncModes);
      choices = builtins.attrNames vsyncModes;
      default = "Off";
      label = "VSync";
      description = "Stops screen tearing, but can add input delay or stutter if the game can't hold the refresh rate. Off is the best choice for a variable-rate screen.";
      order = 2;
    };

    upscaleFilter = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames upsample);
      choices = builtins.attrNames upsample;
      default = "Bicubic";
      label = "Upscale filter";
      description = "How the picture is scaled up to the window. Bicubic is a safe, good-looking default.";
      order = 3;
    };

    downscaleFilter = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames downscale);
      choices = builtins.attrNames downscale;
      default = "Bicubic";
      label = "Downscale filter";
      description = "How the picture is scaled down to the window. Bicubic is a safe, good-looking default.";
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
      description = "In full screen, either keep the game's own aspect ratio with black bars, or stretch the picture to fill the screen.";
      order = 5;
    };

    asyncCompile = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Async shader compile";
      description = "Prepare shaders in the background so they hitch less while you play.";
      order = 6;
    };

    gx2DrawdoneSync = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Sync after drawing";
      description = "Wait for the GPU after each draw. Fixes rare glitches but can slow the game down.";
      order = 7;
    };

    audioApi = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames audioApis);
      choices = builtins.attrNames audioApis;
      default = "Cubeb";
      label = "Audio API";
      description = "How Cemu plays sound. Cubeb is the normal pick; XAudio2 can help on some Windows audio setups.";
      order = 8;
    };

    tvChannels = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames channels);
      choices = builtins.attrNames channels;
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
        name: _:
        ms.entry (
          let
            optPath = options.gaming.emulation.cemu.settings.${name};
          in
          {
            id = "cemu.${name}";
            option = optPath;
            current = ce.${name};
            values = menuValues.${name} or (ms.valuesOfOption optPath);
          }
        )
      ) menuSettings;
    };
    home-manager.users."${user}".home.activation.emulationCemuSettings = ''
      export PATH="${
        lib.makeBinPath [
          pkgs.xmlstarlet
          pkgs.lua5_3
          pkgs.coreutils
        ]
      }:$PATH"
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation-settings.lua} ${spec}
    '';
  };
}
