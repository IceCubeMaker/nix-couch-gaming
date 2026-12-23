# gaming/overlay.nix
# Optional: the four Decky plugins (also the flake's packages and
# overlays.default), as plain nixpkgs attributes for configurations that do
# not use flakes:
#
#   nixpkgs.overlays = [ (import (gaming + "/overlay.nix")) ];
#   # then: pkgs.decky-bluetooth, pkgs.decky-couch-settings,
#   #       pkgs.decky-voice-chat, pkgs.decky-time-left
#
# The gaming module itself builds these internally (gaming.decky), so the
# overlay is only needed if you want the packages by name.
final: prev: {
  decky-bluetooth = final.callPackage ./tools/decky/bluetooth/package.nix { };
  decky-couch-settings = final.callPackage ./tools/decky/couch-settings/package.nix { };
  decky-voice-chat = final.callPackage ./tools/decky/voice-chat/package.nix { };
  decky-time-left = final.callPackage ./tools/decky/time-left/package.nix { };
}
