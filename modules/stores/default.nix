# modules/stores/default.nix
# Tweaks for game stores (Heroic / Epic / GOG).
{ ... }:

{
  imports = [
    ./heroic-download-limit.nix
    ./heroic-eos-overlay.nix
  ];
}
