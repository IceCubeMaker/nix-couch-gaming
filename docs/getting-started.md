# Getting started

This guide takes you from a working NixOS install to playing your first game
on the couch. It assumes you can open a terminal and edit a text file; you
don't need to know the Nix language.

> This guide uses flakes. If your system does not, follow
> [install without flakes](install-without-flakes.md) instead — the options
> below are exactly the same.

> Only play games you own. Emulators need your own game files (ROMs) and, for
> some consoles, files copied from your own console. This repo contains none.

## What you need

- A PC with **NixOS** installed ([download](https://nixos.org/download)).
- Your system configured as a **flake** (a `flake.nix` in `/etc/nixos`). If
  yours isn't yet, the [NixOS manual](https://nixos.org/manual/nixos/stable/#sec-flakes)
  shows how; it is a one-time change.
- A controller. Xbox, PlayStation, Switch Pro and 8BitDo pads all work.
- Optional: an NVIDIA or AMD graphics card for the bigger consoles (Wii U,
  Switch, PS3). Older consoles run on almost anything.

## 1. Add this repo to your system

Open `/etc/nixos/flake.nix` and add two things: the repo as an **input**, and
its module to your system's **modules**.

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    couch-gaming.url = "github:IceCubeMaker/nix-couch-gaming";   # ← add
  };

  outputs = { nixpkgs, couch-gaming, ... }: {                      # ← add couch-gaming
    nixosConfigurations.my-pc = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./configuration.nix
        couch-gaming.nixosModules.default                           # ← add
        ./gaming.nix                                               # ← add (step 2)
      ];
    };
  };
}
```

`my-pc` is the name of your system; keep whatever name yours already has.
`.default` brings home-manager along, so you do not need to set it up first;
if your config already imports home-manager, that is harmless too. Use
`couch-gaming.nixosModules.plain` only if you want the module without it.

## 2. Say what you want

Create `/etc/nixos/gaming.nix` next to `flake.nix`:

```nix
{
  nixpkgs.config.allowUnfree = true;   # Steam is not open source

  gaming.user = "alex";                # ← the account you play on

  # Which consoles you play. Each one gets its emulator, set up.
  gaming.emulation.platforms = {
    snes.enable = true;
    n64.enable = true;
    gc.enable = true;
    switch.enable = true;
  };

  # Every ROM shows up as a tile in Steam. Steam is the only launcher.
  gaming.bigpicture.steamShortcuts.enable = true;
}
```

The full list of consoles and their names is in the
[option reference](../README.md#options-you-will-set).
Want everything at once? Use `gaming.emulation.bundle = "all";`.

## 3. Build it

```sh
sudo nixos-rebuild switch
```

The first time takes a while: Steam and the emulators are downloaded. When it
finishes, log out and back in.

## 4. Add your games

Put your games in the folder for their console inside `~/Games/ROMs/`, for
example:

```
~/Games/ROMs/SNES/Super Mario World.sfc
~/Games/ROMs/GameCube/Wind Waker.rvz
```

The folders are created for you. Which folder belongs to which console is in the
[option reference](../README.md#options-you-will-set).

## 5. Play

Start Steam (or Big Picture). The new games appear in your library as tiles
the next time Steam starts — they are added while Steam is closed, because
Steam overwrites its shortcut list on exit. Pick a game and press play.

## Next steps

- **A real console feel**: boot straight into Big Picture —
  [desktop or console](../README.md#your-desktop-or-a-console).
- **Change emulator settings with the controller** —
  [Emulator Settings app](../README.md#emulator-settings-app).
- **Box art for every tile** — set `gaming.secrets.steamgriddbApiKey` in the
  [option reference](../README.md#options-you-will-set).
- **Something doesn't work** — see
  [units you may need to restart](../modules/README.md#units-you-may-need-to-restart).

## Getting updates

When this repo gets fixes, update and rebuild:

```sh
cd /etc/nixos
sudo nix flake update couch-gaming
sudo nixos-rebuild switch
```
