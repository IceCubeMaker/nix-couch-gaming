# modules/emulation/retroachievements.nix
# Sign every installed emulator into RetroAchievements using the account in
# secrets. The emulators share no config, so each one is patched in place by
# scripts/emulation/emulation-retroachievements.py -- never owned as a store symlink,
# because every one of them rewrites its own config on exit.
#
# Which clients to configure is decided by emulation.nix (the file that knows
# what is installed) and handed in as gaming.emulation.retroachievements.clients.
# Options: gaming.emulation.retroachievements.*  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption mkEnableOption types;
  cfg = config.gaming.emulation.retroachievements;
  secrets = config.gaming.secrets;
  user = config.gaming.user;

  script = pkgs.writeTextFile {
    name = "emulation-retroachievements.py";
    text = builtins.readFile ../../scripts/emulation/emulation-retroachievements.py;
  };
in
{
  options.gaming.emulation.retroachievements = {
    enable = mkEnableOption "RetroAchievements login in every installed emulator" // {
      default = true;
      description = "Log installed emulators into RetroAchievements with the account in secrets. Emulators that store only a login token get one derived from the password at rebuild time; leave the secrets empty to turn this off.";
    };

    passwordFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "/run/secrets/retroachievements-password";
      description = "Path to a file holding the RetroAchievements password (first line), read at activation time. Use it instead of gaming.secrets.retroachievementsPassword, which ends up in the world-readable Nix store. The file must be readable by the activating user; takes precedence over the plain option.";
    };

    clients = mkOption {
      type = types.listOf types.str;
      default = [ ];
      internal = true;
      description = "RetroAchievements-capable clients to configure, computed by emulation.nix from the selected emulators.";
    };
  };

  config = lib.mkIf (cfg.enable && secrets.retroachievementsUsername != "") {
    gaming.home.activation.emulationRetroachievements = lib.mkIf (cfg.clients != [ ]) ''
      export RA_USERNAME=${lib.escapeShellArg secrets.retroachievementsUsername}
      ${
        if cfg.passwordFile != null then
          "export RA_PASSWORD_FILE=${lib.escapeShellArg cfg.passwordFile}"
        else
          "export RA_PASSWORD=${lib.escapeShellArg secrets.retroachievementsPassword}"
      }
      export RA_CLIENTS=${lib.escapeShellArg (lib.concatStringsSep " " cfg.clients)}
      export RA_CURL=${pkgs.curl}/bin/curl
      export RA_OPENSSL=${pkgs.openssl}/bin/openssl
      ${pkgs.python3}/bin/python3 ${script}
    '';
  };
}
