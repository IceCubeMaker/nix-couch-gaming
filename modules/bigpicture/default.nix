# modules/bigpicture/default.nix
# Steam-side ROM launching: tiles in Steam, per-platform emulator dispatch,
# artwork and Decky plugins. No separate TUI or frontend — Steam is the launcher.
{ ... }:

{
  imports = [
    ./emulator-launch.nix
    ./steam-art-fit.nix
    ./steam-shortcuts.nix
    ./decky.nix
  ];
}
