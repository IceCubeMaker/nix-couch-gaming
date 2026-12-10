# modules/stores/heroic-eos-overlay.nix
# Keeps Epic's EOS overlay installed and enabled for every Heroic game, so
# Epic party/voice chat works (Rocket League, Fall Guys). The overlay itself is
# a ~650 MB Epic download Legendary manages, so it can't come from the store;
# a user service downloads it once into Heroic's tools dir (where Heroic's own
# "Install EOS overlay" puts it) and re-enables it in each game's Wine prefix.
# Prefixes come from Heroic's GamesConfig, so new games and prefixes reset by a
# Proton switch get fixed on the next run. Skipped while any game is running:
# wineserver rewrites user.reg on exit and would drop the change.
# Turned off (with Heroic still on), the same service disables it in each
# prefix instead: on X11 (ChillPuter's openbox) it hung Rocket League on its
# splash screen.
# Options: gaming.heroicEosOverlay  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf mkEnableOption;
  cfg = config.gaming;
  user = config.gaming.user;

  # action: "enable" or "disable"
  sync =
    action:
    pkgs.writeShellScript "heroic-eos-overlay-${action}" ''
      set -u
      PATH=${
        lib.makeBinPath [
          pkgs.legendary-gl
          pkgs.jq
          pkgs.procps
          pkgs.coreutils
          pkgs.gnugrep
        ]
      }
      heroic="$HOME/.config/heroic"
      export LEGENDARY_CONFIG_PATH="$heroic/legendaryConfig/legendary"
      [ -d "$LEGENDARY_CONFIG_PATH" ] || exit 0   # Heroic not set up / no Epic login

      if pgrep -x wineserver >/dev/null; then
        echo "a game is running, trying again later"; exit 0
      fi

      if [ ${action} = enable ] && [ ! -f "$LEGENDARY_CONFIG_PATH/overlay_install.json" ]; then
        legendary -y eos-overlay install --path "$heroic/tools/eos_overlay" || exit 1
      fi

      for f in "$heroic"/GamesConfig/*.json; do
        [ -f "$f" ] || continue
        # Proton keeps the real prefix in <winePrefix>/pfx.
        prefix=$(jq -r 'to_entries[] | select(.value | type == "object")
          | .value | select((.winePrefix // "") != "")
          | if .wineVersion.type == "proton" then .winePrefix + "/pfx" else .winePrefix end' "$f")
        [ -n "$prefix" ] && [ -d "$prefix" ] || continue
        on=no
        legendary eos-overlay info --prefix "$prefix" 2>&1 | grep -q 'Overlay enabled: Yes' && on=yes
        if [ ${action} = enable ] && [ $on = no ]; then
          legendary eos-overlay enable --prefix "$prefix"
        elif [ ${action} = disable ] && [ $on = yes ]; then
          legendary -y eos-overlay disable --prefix "$prefix"
        fi
      done
    '';
in
{
  options.gaming.heroicEosOverlay =
    mkEnableOption "Epic's EOS overlay in every Heroic game (needed for Epic party and voice chat)"
    // {
      default = cfg.heroic;
    };

  config = mkIf cfg.heroic {
    home-manager.users."${user}" = {
      systemd.user.services.heroic-eos-overlay = {
        Unit.Description = "Keep Epic's EOS overlay ${
          if cfg.heroicEosOverlay then "installed and enabled" else "disabled"
        } in Heroic games";
        Service = {
          Type = "oneshot";
          ExecStart = "${sync (if cfg.heroicEosOverlay then "enable" else "disable")}";
          Nice = 10;
          IOSchedulingClass = "idle";
        };
      };
      systemd.user.timers.heroic-eos-overlay = {
        Unit.Description = "Keep Heroic's EOS overlay setting applied";
        Timer = {
          OnStartupSec = "2min";
          OnUnitActiveSec = "30min";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
  };
}
