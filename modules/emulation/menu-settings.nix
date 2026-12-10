# gaming/modules/emulation/menu-settings.nix
# Emulator settings the player changes from a menu, without a rebuild.
#
# Each emulator module registers its menu settings in gaming.emulation.menus
# (see menu-setting.nix for how a setting becomes menu-capable). This module
# lists them in /etc/couch-gaming/settings.json and installs `couch-settings`,
# the command menus (the Big Picture plugin) use to read and change them.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption types;
  menus = config.gaming.emulation.menus;

  couch-settings = pkgs.writeShellApplication {
    name = "couch-settings";
    runtimeInputs = [
      pkgs.python3
      pkgs.lua5_3
      pkgs.crudini
      pkgs.jq
      pkgs.yq-go
      pkgs.xmlstarlet
      pkgs.coreutils
    ];
    text = ''
      exec python3 -I ${../../scripts/emulation/couch-settings.py} "$@"
    '';
  };
in
{
  options.gaming.emulation.menus = mkOption {
    internal = true;
    default = { };
    type = types.attrsOf (
      types.submodule {
        options = {
          title = mkOption { type = types.str; };
          spec = mkOption {
            type = types.path;
            description = "The emulator's settings spec (lua/emulation/emulation-settings.lua).";
          };
          applier = mkOption {
            type = types.path;
            default = ../../lua/emulation/emulation-settings.lua;
            description = "The Lua script that writes the spec into the emulator's config.";
          };
          settings = mkOption {
            type = types.listOf types.attrs;
            description = "menu-setting.nix entries.";
          };
        };
      }
    );
    description = "Menu settings per emulator, filled in by the emulator modules.";
  };

  config = lib.mkIf (menus != { }) {
    environment.etc."couch-gaming/settings.json".text = builtins.toJSON (
      lib.mapAttrs (_: m: {
        inherit (m) title settings;
        spec = toString m.spec;
        applier = toString m.applier;
      }) menus
    );
    environment.systemPackages = [ couch-settings ];
  };
}
