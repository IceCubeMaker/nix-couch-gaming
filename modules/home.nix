# modules/home.nix
# The player's dotfiles and per-generation setup steps.
#
# Callers declare files and activation snippets under gaming.home.* (internal).
# This module writes them through home-manager when it is imported, and through
# plain NixOS (systemd tmpfiles + a user oneshot service) otherwise. That way
# the gaming setup no longer requires home-manager as a prerequisite.
{
  config,
  options,
  lib,
  pkgs,
  ...
}:

let
  user = config.gaming.user;
  homeDir = "/home/${user}";
  h = config.gaming.home;
  hasHM = builtins.hasAttr "home-manager" options;
  # Importing the module without setting gaming.user (nothing configured yet)
  # must not touch any account: everything below waits for the user.
  userSet = options.gaming.user.isDefined;

  realFiles = lib.filterAttrs (_: v: v.text != null || v.source != null) h.files;

  hmFiles = lib.mapAttrs (
    _: v: if v.text != null then { text = v.text; } else { source = v.source; }
  ) realFiles;

  tmpfiles = lib.mapAttrsToList (
    path: v:
    let
      name = "gaming-home-" + builtins.replaceStrings [ "/" "." ] [ "_" "_" ] path;
      store = if v.text != null then pkgs.writeText name v.text else v.source;
    in
    "L+ ${homeDir}/${path} - ${user} users - ${store}"
  ) realFiles;

  activationScript = lib.concatStringsSep "\n" (lib.attrValues h.activation);
in
{
  options.gaming.home = {
    files = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            text = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
            };
            source = lib.mkOption {
              type = lib.types.nullOr lib.types.path;
              default = null;
            };
          };
        }
      );
      default = { };
      internal = true;
      description = "Files placed in the player's home directory, keyed by path relative to it.";
    };
    activation = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      internal = true;
      description = "Shell snippets run on each generation to merge settings into user config files.";
    };
  };

  config = lib.mkMerge [
    (
      if hasHM then
        {
          home-manager.users = lib.optionalAttrs userSet {
            ${user} = {
              home.stateVersion = lib.mkDefault config.system.stateVersion;
              home.file = hmFiles;
              home.activation = h.activation;
            };
          };
        }
      else
        { }
    )
    (
      if !hasHM then
        {
          systemd.tmpfiles.rules = lib.mkIf userSet tmpfiles;
          systemd.user.services."gaming-home-activation" = lib.mkIf (userSet && h.activation != { }) {
            description = "Gaming setup activation (without home-manager)";
            script = activationScript;
            wantedBy = [ "default.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
            };
          };
        }
      else
        { }
    )
  ];
}
