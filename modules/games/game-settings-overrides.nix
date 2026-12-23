# gaming/modules/games/game-settings-overrides.nix
# The values the Emulator Settings app (tools/game-settings) saved, applied to
# the setup. A setup imports it with the path of its own JSON file:
#
#   imports = [ (import ./game-settings-overrides.nix ./game-settings.json) ];
#
# From another setup, use lib.nix instead of importing this file by its path:
#   with flakes:    (inputs.gaming.lib.settingsFile ./game-settings.json)
#   without flakes: ((import (gaming + "/lib.nix")).settingsFile ./game-settings.json)
#
# Assumes the config lives in /etc/nixos: a store path is mapped back to
# /etc/nixos/<same relative path> (livePath below), and the default rebuild
# is `nixos-rebuild boot` without --flake.
#
# The file maps full option paths to values, e.g.
#   { "gaming.emulation.dolphin.settings.internalResolution": 4 }
# Each is set with mkOverride 90, one step stronger than a plain
# definition, so a value changed in the app wins over the one written in
# configuration.nix (which stays as the documented starting point). A
# missing file is no overrides. Only gaming.emulation.* is accepted: the app
# edits emulator settings and nothing else.
path:
{ lib, ... }:

let
  exists = builtins.pathExists path;
  raw = if exists then builtins.fromJSON (builtins.readFile path) else { };
  allowed = lib.filterAttrs (k: _: lib.hasPrefix "gaming.emulation." k) raw;
  # A flake evaluates a copy of /etc/nixos in the store; the app must write
  # to the checkout itself, which is what every rebuild here is made from.
  inStore = builtins.match "/nix/store/[^/]+/(.*)" (toString path);
  livePath = if inStore != null then "/etc/nixos/" + builtins.head inStore else toString path;
  defs = lib.mapAttrsToList (
    k: v: lib.setAttrByPath (lib.splitString "." k) (lib.mkOverride 90 v)
  ) allowed;
in
{
  config = lib.mkMerge (
    defs
    ++ [
      {
        # Where the app saves: the same file, so it never has to guess the setup.
        gaming.settingsApp.overridesFile = livePath;
      }
    ]
  );
}
