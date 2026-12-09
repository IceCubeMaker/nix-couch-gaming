# gaming/modules/emulation/default.nix
# Console emulation: platforms, per-emulator settings, mods and RetroAchievements.
# Not listed here (imported by another module or by one setup): azahar.nix,
# cemu-graphicpacks.nix, cemu.nix, dolphin.nix, duckstation.nix, gopher64-controllers.nix,
# gopher64-settings.nix,
# gopher64-version.nix,
# mods.nix, pcsx2.nix, platforms.nix, ppsspp.nix, retroachievements.nix, retroarch.nix,
# rpcs3.nix, ryujinx.nix.
{ ... }:

{
  imports = [
    ./emulation.nix
  ];
}
