# packages/

Nix package expressions and patches for software that is not usable from
nixpkgs as-is. Each subdirectory is one upstream program; the options that pull
them in live in [`../modules`](../modules) (mostly `gaming.emulation.*` and
`gaming.decky`).

| Directory | What it is |
|---|---|
| [`azahar/`](azahar/) | Patches for the Azahar (3DS) emulator: multiplayer CLI, separate-window sizing, device query, Steam overlay rendering. |
| [`decky-loader/`](decky-loader/) | Decky Loader for Steam's Big Picture, adapted from Jovian-NixOS (MIT). |
| [`gopher64/`](gopher64/) | Two gopher64 (N64) builds (`1.1.36`, `1.2.4`) and their patches. |
| [`melonds/`](melonds/) | Patches for melonDS: multi-instance CLI, live instances, no menu bar. |
| [`ryubing/`](ryubing/) | Ryujinx (Switch) patches. |
| [`ryubing-canary/`](ryubing-canary/) | The Ryujinx canary build. |

Some patches modify GPL emulators; each keeps its own upstream license. See the
root [`README.md`](../README.md) for the license note.
