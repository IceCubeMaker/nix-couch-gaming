# modules/stores/heroic-download-limit.nix
# Caps how fast Heroic (and the legendary/gogdl/nile downloaders it starts)
# may download, so installing a game doesn't flood the home connection and
# make the internet unusable for everything else.
#
# How: the `heroic` command runs as group "heroicnet" (via sg). nftables marks
# every connection opened by that group; on each physical network interface
# the incoming traffic of marked connections is redirected to an ifb device
# and shaped there by CAKE. Everything else is untouched.
# Options: gaming.heroicDownloadLimit  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf mkOption types;
  gcfg = config.gaming;
  user = config.gaming.user;
  mbit = gcfg.heroicDownloadLimit;
  group = "heroicnet";
  mark = "0x1000";

  nftRules = pkgs.writeText "heroic-download-limit.nft" ''
    table inet heroic_download_limit {
      chain output {
        type filter hook output priority mangle; policy accept;
        meta skgid ${group} ct mark set ct mark or ${mark}
      }
    }
  '';

  shaper = pkgs.writeShellScript "heroic-download-limit-dev" ''
    set -u
    PATH=${lib.makeBinPath [ pkgs.iproute2 ]}
    # ifb names are capped at 15 chars: "hl-" + up to 12.
    action=$1 dev=$2 ifb="hl-''${2:0:12}"
    tc qdisc del dev "$dev" ingress 2>/dev/null
    ip link del "$ifb" 2>/dev/null
    [ "$action" = stop ] && exit 0
    set -e
    ip link add "$ifb" type ifb
    ip link set "$ifb" up
    tc qdisc add dev "$ifb" root cake bandwidth ${toString mbit}mbit besteffort ingress
    tc qdisc add dev "$dev" handle ffff: ingress
    tc filter add dev "$dev" parent ffff: protocol all prio 1 matchall \
      action ctinfo cpmark ${mark} continue
    tc filter add dev "$dev" parent ffff: protocol all prio 2 handle ${mark}/${mark} fw \
      action mirred egress redirect dev "$ifb"
  '';

  # Run Heroic under the marked group; children (downloaders, games) inherit it.
  heroicWrapper = lib.hiPrio (
    pkgs.writeShellScriptBin "heroic" ''
      if [ "$(id -gn)" = ${group} ]; then exec ${pkgs.heroic}/bin/heroic "$@"; fi
      exec /run/wrappers/bin/sg ${group} -c "exec ${pkgs.heroic}/bin/heroic $(printf '%q ' "$@")"
    ''
  );
in
{
  options.gaming.heroicDownloadLimit = mkOption {
    type = types.ints.unsigned;
    default = 50;
    description = "Heroic's maximum download speed in Mbit/s, so game installs leave room for everyone else on the network. 0 means no limit.";
  };

  config = mkIf (gcfg.heroic && mbit > 0) {
    users.groups.${group} = { };
    users.users.${user}.extraGroups = [ group ];
    environment.systemPackages = [ heroicWrapper ];

    boot.kernelModules = [
      "ifb"
      "sch_cake"
      "act_ctinfo"
      "act_mirred"
      "cls_fw"
    ];

    systemd.services.heroic-download-limit = {
      description = "Mark Heroic's connections for download shaping";
      wantedBy = [ "multi-user.target" ];
      before = [ "network-pre.target" ];
      wants = [ "network-pre.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.nftables}/bin/nft -f ${nftRules}";
        ExecStop = "${pkgs.nftables}/bin/nft delete table inet heroic_download_limit";
        # Interfaces that already exist when this (re)starts, e.g. after a switch.
        ExecStartPost = pkgs.writeShellScript "heroic-download-limit-existing" ''
          for d in /sys/class/net/*; do
            [ -e "$d/device" ] && ${pkgs.systemd}/bin/systemctl --no-block start "heroic-download-limit@''${d##*/}.service"
          done
          exit 0
        '';
      };
    };

    # One shaper per physical interface, started by udev when it appears.
    systemd.services."heroic-download-limit@" = {
      description = "Shape Heroic downloads on %i";
      bindsTo = [ "sys-subsystem-net-devices-%i.device" ];
      after = [
        "sys-subsystem-net-devices-%i.device"
        "heroic-download-limit.service"
      ];
      requires = [ "heroic-download-limit.service" ];
      partOf = [ "heroic-download-limit.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${shaper} start %i";
        ExecStop = "${shaper} stop %i";
      };
    };

    services.udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="net", DEVPATH!="*/virtual/*", TAG+="systemd", ENV{SYSTEMD_WANTS}+="heroic-download-limit@%k.service"
    '';
  };
}
