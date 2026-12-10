# gaming/overlay.nix
# Optional: the two Decky plugins built in flake.nix, as plain nixpkgs
# attributes for configurations that do not use flakes:
#
#   nixpkgs.overlays = [ (import (gaming + "/overlay.nix")) ];
#   # then: pkgs.decky-couch-settings, pkgs.decky-voice-chat
#
# The gaming module itself builds these internally (gaming.decky), so the
# overlay is only needed if you want the packages by name.
final: prev: {
  decky-couch-settings = final.callPackage ./tools/decky/couch-settings/package.nix { };
  decky-voice-chat = final.callPackage ./tools/decky/voice-chat/package.nix { };
}
