# modules/presets.nix
# One switch for a ready couch console, so a new install is two lines:
#
#   gaming.user = "alex";
#   gaming.couchMode = true;
#
# Everything it turns on stays individually overridable; turn couchMode off and
# set the pieces yourself if you want a different mix.
{ config, lib, ... }:

let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.gaming;
in
{
  options.gaming.couchMode = mkEnableOption ''
    a ready couch console: Steam, every emulator as Steam tiles, controllers,
    Big Picture at login, and the Emulator Settings tile when the setup
    imports a settings file (lib.settingsFile) and sets
    gaming.settingsApp.guiCommand
  '';

  config = mkIf cfg.couchMode {
    gaming.steam = lib.mkDefault true;
    gaming.bigpicture.steamShortcuts.enable = lib.mkDefault true;
    gaming.controllers.enable = lib.mkDefault true;
    # The app needs to know where to save (lib.settingsFile) and a window
    # program (guiCommand, not packaged here), so it only comes on by itself
    # in a setup that has both.
    gaming.settingsApp.enable = lib.mkDefault (
      cfg.settingsApp.overridesFile != "" && cfg.settingsApp.guiCommand != null
    );
    gaming.console.enable = lib.mkDefault true;
    gaming.playTogether.enable = lib.mkDefault true;
    gaming.emulation.bundle = lib.mkDefault "all";
  };
}
