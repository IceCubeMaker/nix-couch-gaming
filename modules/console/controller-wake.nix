# modules/console/controller-wake.nix
# Wake the PC from sleep with a Bluetooth gamepad (press Home), like a Steam Deck.
# See lua/controllers/bt-controller-wake.lua for what it switches on and why.
# Only Bluetooth: the 8BitDo 2.4G dongles can't signal a USB remote wakeup.
# Hardware-neutral: acts on whatever adapter and paired pads exist.
# Part of console mode (gaming.console.enable).
{
  config,
  lib,
  pkgs,
  ...
}:

{
  # Part of console mode (modules/console/console.nix).
  config = lib.mkIf config.gaming.console.enable {
    systemd.services.bt-controller-wake = {
      description = "Let paired Bluetooth gamepads wake the PC";
      after = [ "bluetooth.service" ];
      wants = [ "bluetooth.service" ];
      wantedBy = [ "bluetooth.target" ];
      path = [
        pkgs.bluez
        pkgs.systemd
        pkgs.coreutils
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
      };
      script = "exec ${pkgs.lua5_4}/bin/lua ${../../lua/controllers/bt-controller-wake.lua}";
    };

    # Again whenever a pad's input device appears (right after a first pairing,
    # when its WakeAllowed is still off) and whenever a Bluetooth adapter is
    # (re)attached (re-enumeration resets its USB wakeup switch).
    services.udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="input", ENV{ID_INPUT_JOYSTICK}=="1", TAG+="systemd", ENV{SYSTEMD_WANTS}+="bt-controller-wake.service"
      ACTION=="add", SUBSYSTEM=="bluetooth", ENV{DEVTYPE}=="host", TAG+="systemd", ENV{SYSTEMD_WANTS}+="bt-controller-wake.service"
    '';
  };
}
