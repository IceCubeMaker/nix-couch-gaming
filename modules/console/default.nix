# modules/console/default.nix
# Console mode (ChillPuter): Big Picture at login and the Steam/controller helpers it needs.
{ ... }:

{
  imports = [
    ./console.nix
    ./steam-window-guard.nix
    ./steam-input-watchdog.nix
    ./steamos-tweaks.nix
    ./controller-wake.nix
  ];
}
