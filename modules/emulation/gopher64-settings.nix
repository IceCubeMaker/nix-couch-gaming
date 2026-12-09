# modules/emulation/gopher64-settings.nix
# Gopher64's video settings, exposed to the Setup Manager and merged into
# ~/.config/gopher64/config.json on every rebuild. Everything else in that
# file (controller assignments, which bigpicture-controller-prep rewrites per
# launch; input profiles; netplay) is left alone.
#
# Gopher64 draws with parallel-RDP, which emulates the N64's own rasteriser
# on the GPU: "upscale" multiplies that internal resolution (1, 2, 4 or 8x
# of 320x240) instead of filtering a finished picture, so edges and textures
# stay accurate at 4K.
#
# Like Ryujinx, the merge only touches a config Gopher64 has written itself
# (first launch); it never creates one.
# Options: gaming.emulation.gopher64.settings.*  — gaming.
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
  gs = cfg.gopher64.settings;

  running = cfg.platforms.n64.enable && cfg.platforms.n64.emulator == "Gopher64";
  # See gaming/emulation/cemu.nix's req for why the bundle is checked too.
  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.n64.enable";
      }
      {
        op = "in";
        path = "gaming.emulation.platforms.n64.emulator";
        values = [ "Gopher64" ];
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
    subcategory = "Emulation/Nintendo/Nintendo 64/Gopher64 Settings";
    requires = req;
  };

  j =
    target: value: "json\t${home}/.config/gopher64/config.json\t${target}\t\t${builtins.toJSON value}";

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: full screen is what keeps Gopher64 working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  gopher64Options = options.gaming.emulation.gopher64.settings;
  menuSettings = {
    upscale = v: [ (j ".video.upscale" v) ];
    ssaa = v: [ (j ".video.ssaa" v) ];
    integerScaling = v: [ (j ".video.integer_scaling" v) ];
    widescreen = v: [ (j ".video.widescreen" v) ];
    vsync = v: [ (j ".video.vsync" v) ];
    crt = v: [ (j ".video.crt" v) ];
  };
  menuSetting = name: {
    id = "gopher64.${name}";
    current = gs.${name};
    values = ms.valuesOfOption gopher64Options.${name};
  };

  spec = pkgs.writeText "gopher64-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (j ".video.fullscreen" gs.fullscreen)
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.gopher64.settings = {
    upscale = mk {
      kind = "int";
      type = types.enum [
        1
        2
        4
        8
      ];
      default = 1;
      label = "Resolution";
      description = "Internal resolution as a multiple of the N64's 320x240: 4x is 1280x960, 8x is 2560x1920 (sharp on a 4K screen). Higher costs more GPU.";
      order = 1;
    };

    ssaa = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Supersampling";
      description = "Render at twice the resolution and scale down, smoothing jagged edges. Doubles the GPU cost again; unnecessary at 8x.";
      order = 2;
    };

    integerScaling = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Integer scaling";
      description = "Only scale the picture by whole numbers, with black borders where it doesn't fill the screen. Mostly useful at 1x.";
      order = 3;
    };

    fullscreen = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Fullscreen";
      description = "Start games fullscreen.";
      order = 4;
    };

    widescreen = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Widescreen hack";
      description = "Stretch the 3D view to 16:9. Works in some games, distorts or crops others; off shows the original 4:3.";
      order = 5;
    };

    vsync = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "VSync";
      description = "Sync frames to the screen's refresh: no tearing.";
      order = 6;
    };

    crt = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "CRT effect";
      description = "Scanlines and a CRT-style picture.";
      order = 7;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.gopher64 = {
      title = "Nintendo 64 (Gopher64)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = gopher64Options.${name}; })
      ) menuSettings;
    };

    home-manager.users."${user}".home.activation.emulationGopher64Settings = ''
      export PATH="${
        lib.makeBinPath [
          pkgs.jq
          pkgs.lua5_3
          pkgs.coreutils
        ]
      }:$PATH"
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation-settings.lua} ${spec}
    '';
  };
}
