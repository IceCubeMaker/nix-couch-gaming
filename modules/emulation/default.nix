# gaming/modules/emulation/default.nix
# Console emulation: platforms, per-emulator settings, mods and RetroAchievements.
# Only emulation.nix is imported here; it imports the per-emulator files listed
# below, so look there for how they reach the system.
# Not listed here: azahar.nix, cemu.nix, cemu-graphicpacks.nix, dolphin.nix,
# duckstation.nix, gopher64-controllers.nix, gopher64-settings.nix,
# gopher64-version.nix,
# mods.nix, pcsx2.nix, platforms.nix, ppsspp.nix, retroachievements.nix, retroarch.nix,
# rpcs3.nix, ryujinx.nix.
{ ... }:

{
  imports = [
    ./emulation.nix
  ];
}
