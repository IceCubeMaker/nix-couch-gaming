# modules/bigpicture/steam-art-fit.nix
# Steam-sized artwork for the ROM shortcuts (2026-11-05): runs
# lua/bigpicture/steam/bigpicture-steam-art-fit.lua, which turns each game's scraped
# cover/screenshot into 600x900, 920x430 and 1920x620 images beside the
# scrape. The shortcut sync (gaming/bigpicture/steam-shortcuts.nix) copies them into
# Steam's grid folder the next time it runs, i.e. before Steam starts.
#
# The first run makes ~15k images (about 15 min at 4 jobs); after that only
# newly scraped games. Niced, idle IO and a low CPU weight, so it can run
# while a game is being played. Daily, and once shortly after login.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.gaming.bigpicture.steamShortcuts;
  user = config.gaming.user;
  platformData = import ../emulation/platforms.nix { inherit lib pkgs; };
  ecfg = config.gaming.emulation;

  gd = config.gaming.gamesDir;
  romRoot =
    (if lib.hasPrefix "~/" gd then "/home/${user}" + lib.removePrefix "~" gd else gd) + "/ROMs";
  enabled = lib.filterAttrs (
    key: _: ecfg.platforms ? ${key} && ecfg.platforms.${key}.enable
  ) platformData.platforms;
  platformSpec = lib.concatStringsSep "," (
    lib.mapAttrsToList (key: plat: "${key}:${plat.dir}:${plat.label}") enabled
  );
  # same per-platform ROM extensions as the shortcut sync (steam-shortcuts.nix)
  romExtSpec = lib.concatStringsSep " " (
    lib.mapAttrsToList (
      key: plat: "${key}:${lib.concatStringsSep "," (plat.extensions or [ ])}"
    ) (lib.filterAttrs (_: plat: (plat.extensions or [ ]) != [ ]) enabled)
  );

  fitScript = pkgs.writeShellScriptBin "bigpicture-steam-art-fit" ''
    export ROM_ROOT=${lib.escapeShellArg romRoot}
    export BIGPICTURE_PLATFORMS=${lib.escapeShellArg platformSpec}
    export BIGPICTURE_ROM_EXT=${lib.escapeShellArg romExtSpec}
    export MAGICK=${pkgs.imagemagick}/bin/magick
    # bash: the script feeds jobs to `xargs ... sh -c`, and xargs finds sh
    # through PATH; the user unit's PATH has no shell, so every image failed.
    export PATH=${
      lib.makeBinPath [
        pkgs.bash
        pkgs.coreutils
        pkgs.findutils
      ]
    }:$PATH
    exec ${pkgs.lua5_3}/bin/lua ${../../lua}/bigpicture/steam/bigpicture-steam-art-fit.lua "$@"
  '';
in
{
  # Console mode only (modules/console/console.nix), where Steam itself is the launcher.
  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ fitScript ];

    systemd.user.services.bigpicture-steam-art-fit = {
      description = "Make Steam-sized artwork for the ROM shortcuts";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${fitScript}/bin/bigpicture-steam-art-fit";
        Nice = 19;
        IOSchedulingClass = "idle";
        CPUWeight = 20;
      };
    };

    systemd.user.timers.bigpicture-steam-art-fit = {
      description = "Make Steam-sized artwork for new ROMs";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnStartupSec = "5min";
        OnUnitActiveSec = cfg.artFitInterval;
      };
    };
  };
}
