# modules/controllers/udev.nix
#
# Device permissions for game controllers -- the half that decides whether a
# pad is visible to a game at all, as opposed to gaming/controllers/controllers.nix's
# drivers, pairing and navigation.
#
# The problem this exists for: a Bluetooth pad arrives as a *virtual* device
# (hid_nintendo and friends create it under /devices/virtual/misc/uhid), and
# a virtual device belongs to no seat. systemd-logind only grants the logged
# in user an ACL on devices tagged "uaccess" that belong to their seat, so
# the pad's /dev/input/eventNN keeps the bare root-only permissions it is
# created with:
#
#   crw-------  root input   event23   <- Bluetooth Pro Controller
#   crw-rw----+ root input   event2    <- a USB keyboard, ACL and all
#
# Every emulator here goes through SDL2, and SDL2 reads evdev -- eventNN, not
# the legacy /dev/input/jsN. So a pad in this state is not "misconfigured" in
# the emulator; it is invisible to it. Ryujinx's controller list simply comes
# up empty, which is indistinguishable from "this program cannot see my
# controller" from the outside.
#
# nixpkgs' game-devices-udev-rules covers a long list of pads, but for the
# Switch Pro Controller only its hidraw and USB nodes -- not the Bluetooth
# input node, which is the one that matters here. Hence the generic rule
# below, which grants the input group access to anything udev has already
# classified as a joystick. That is narrower than it sounds: ID_INPUT_JOYSTICK
# is set by udev's own input_id builtin from the device's capability bits, so
# it covers pads and not keyboards or mice.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.gaming.controllers;
in
{
  config = lib.mkIf cfg.enable {
    # Device rules for the pads that need hidraw or USB access (8BitDo,
    # DualSense, Xbox adapters, the Nintendo family...), plus one rule that
    # must run before 73-seat-late.rules -- hence its own numbered file rather
    # than living in 99-local with the rest.
    services.udev.packages = [
      pkgs.game-devices-udev-rules

      # The Bigben "Wireless Controller for PS4" receiver (146b:0d06) is a
      # second pad that enumerates ahead of the 8BitDo. Games bind player 1 to
      # it and the real pad lands on XInput slot 1 -- in Rocket League that
      # shows up as "ControllerId=1", so every button press tries to add a
      # split-screen player. Clearing the joypad flag drops it from udev-aware
      # SDL; mode 0000 also keeps the evdev-scanning path (umu sets
      # SDL_JOYSTICK_DISABLE_UDEV=1) from opening it. The uaccess tag has to go
      # before 73-seat-late applies the ACL, so this is 72-zz.
      (pkgs.writeTextDir "lib/udev/rules.d/72-zz-hide-bigben-pad.rules" ''
        ACTION!="remove", SUBSYSTEM=="input", ATTRS{idVendor}=="146b", ATTRS{idProduct}=="0d06", ENV{ID_INPUT_JOYSTICK}="", TAG-="uaccess", MODE="0000", GROUP="root"
      '')
    ];

    # The same Bigben receiver is also a USB sound card nobody uses. Its mic
    # was the default source, so the Stream-mic loopback (apps/media/
    # stream-audio.nix) kept it open, and with priority.driver 2100 it clocked
    # the whole PipeWire graph instead of the onboard card -- game audio
    # stuttered. Disable the card outright.
    services.pipewire.wireplumber.extraConfig."51-disable-bigben-audio" = {
      "monitor.alsa.rules" = [
        {
          matches = [
            { "device.name" = "~alsa_card.usb-Bigben_Interactive_Wireless_Controller_for_PS4.*"; }
          ];
          actions.update-props."device.disabled" = true;
        }
      ];
    };

    # Order matters: the joystick flag is cleared before the rule that acts
    # on it. Both land in 99-local.rules, after the defaults that set it.
    services.udev.extraRules = ''
      # The Corsair K65 PLUS receiver publishes a joystick interface it never
      # sends anything on, so SDL2 offers "Corsair K65 PLUS Wireless Receiver"
      # as gamepad 0 -- above the real pad, and it is what an emulator's input
      # screen lands on first. Dropping the flag takes a keyboard out of every
      # controller list without affecting the keyboard itself. Matching by
      # vendor means this is inert on a machine without one.
      ACTION!="remove", SUBSYSTEM=="input", ATTRS{idVendor}=="1b1c", ATTRS{idProduct}=="2b07", ENV{ID_INPUT_JOYSTICK}=""

      # The 8BitDo Ultimate 2 (and similar) expose a secondary USB interface
      # that the kernel registers as a keyboard and mouse. Clear the keyboard
      # flag so it is not offered as a system keyboard to SDL/evdev consumers;
      # the gamepad interface (interface 0) keeps its joystick flag unaffected.
      ACTION!="remove", SUBSYSTEM=="input", ATTRS{idVendor}=="2dc8", ENV{ID_INPUT_KEYBOARD}=="1", ENV{ID_INPUT_KEYBOARD}="", ENV{ID_INPUT_KEY}=""

      # Anything udev calls a joystick is readable by the input group, seat or
      # no seat. uaccess stays on for the devices that can use it; the mode and
      # group are what actually rescue a Bluetooth pad.
      ACTION!="remove", SUBSYSTEM=="input", ENV{ID_INPUT_JOYSTICK}=="1", MODE="0660", GROUP="input", TAG+="uaccess"
    '';
  };
}
