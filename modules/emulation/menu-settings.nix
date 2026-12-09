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
      export COUCH_SETTINGS_APPLIER=${../../lua/emulation-settings.lua}
      exec python3 -I ${../../scripts/couch-settings.py} "$@"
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
            description = "The emulator's settings spec (lua/emulation-settings.lua).";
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
      }) menus
    );
    environment.systemPackages = [ couch-settings ];
  };
}
