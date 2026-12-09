# modules/emulation/gopher64-version.nix
# Picks which gopher64 build the N64 platform's "Gopher64" emulator choice
# resolves to. nixpkgs (as pinned by this flake) only has 1.1.20, so newer
# ones are packaged from source in packages/gopher64/. 1.2.4 is the default:
# multiplayer goes through Steam Remote Play now, so gopher64's own netplay
# no longer decides the version, and 1.2.x brings hardware-measured timings,
# per-game patches for timing-sensitive games and audio stream fixes.
# 1.1.36 (the netplay rewrite: GGRS + WebRTC) and nixpkgs' 1.1.20 stay
# selectable.
# Options: gaming.emulation.gopher64Version
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption types;
  cfg = config.gaming.emulation.gopher64Version;
in
{
  options.gaming.emulation.gopher64Version = mkOption {
    type = types.enum [
      "1.1.20"
      "1.1.36"
      "1.2.4"
    ];
    default = "1.2.4";
    description = "Which gopher64 build to use. 1.2.4 has the most accurate timing and per-game fixes; 1.1.36 is the first with gopher64's cloud-based netplay; 1.1.20 is the version in nixpkgs.";
  };

  config = {
    nixpkgs.overlays = [
      (final: prev: {
        gopher64 =
          if cfg == "1.2.4" then
            final.callPackage ../../packages/gopher64/1.2.4.nix { }
          else if cfg == "1.1.36" then
            final.callPackage ../../packages/gopher64/1.1.36.nix { }
          else
            prev.gopher64;
      })
    ];
  };
}
