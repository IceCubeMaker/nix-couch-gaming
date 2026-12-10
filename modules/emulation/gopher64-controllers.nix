# modules/emulation/gopher64-controllers.nix
# Keeps Gopher64's saved controller_assignment in sync with whichever
# recognized gamepad is actually connected -- see
# scripts/emulation/gopher64-controller-sync.py for why this is needed (Gopher64
# matches a controller to a port by exact /dev/hidrawN path, which a Bluetooth
# reconnect changes every time).
# Only wired in when Gopher64 is actually the selected N64 emulator; not a
# user-facing option itself, since there's nothing to choose -- it's plumbing
# for gaming.controllers, gated the same way that module's pieces are.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  n64 = config.gaming.emulation.platforms.n64;
  enabled = config.gaming.controllers.enable && n64.enable && (n64.emulator or "") == "Gopher64";

  syncScript = pkgs.writeShellScriptBin "gopher64-controller-sync" ''
    exec ${pkgs.python3}/bin/python3 ${../../scripts/emulation/gopher64-controller-sync.py}
  '';
in
{
  config = lib.mkIf enabled {
    services.udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="hidraw", TAG+="systemd", ENV{SYSTEMD_WANTS}="gopher64-controller-sync.service"
    '';

    systemd.services.gopher64-controller-sync = {
      description = "Sync Gopher64's controller assignment to the connected gamepad";
      serviceConfig = {
        Type = "oneshot";
        User = config.gaming.user;
        ExecStart = "${syncScript}/bin/gopher64-controller-sync";
      };
    };
  };
}
