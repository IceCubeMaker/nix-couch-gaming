# Installing without flakes

The NixOS module itself does not care about flakes — every module in
[`../modules`](../modules) is plain Nix. Only the way you point at this
repository changes; none of the `gaming.*` options do.

## 1. Pin the source and import the module

In `/etc/nixos/configuration.nix`:

```nix
let
  couch-gaming = builtins.fetchGit {
    url = "https://github.com/IceCubeMaker/nix-couch-gaming.git";
    rev = "0000000000000000000000000000000000000000"; # ← replace with a commit sha
  };
in
{
  imports = [ (couch-gaming + "/default.nix") ];

  nixpkgs.config.allowUnfree = true;   # Steam
  gaming.user = "alex";                # the account that plays
  gaming.emulation.bundle = "all";
}
```

Then `sudo nixos-rebuild switch`. Importing the directory itself
(`imports = [ couch-gaming ]`) works too: Nix reads `default.nix` from it.

`builtins.fetchGit` fetches at evaluation time and needs network access. For a
pure, hashed source use `builtins.fetchTarball` with an archive URL and a
`sha256`; put an empty hash in first and Nix will print the right one.

## 2. The flake outputs, without flakes

| Flake | Without flakes |
|---|---|
| `inputs.gaming.nixosModules.default` | `couch-gaming + "/default.nix"` |
| `inputs.gaming.lib.settingsFile` | `(import (couch-gaming + "/lib.nix")).settingsFile` |
| `inputs.gaming.nixosModules.default` (includes home-manager) | add `<home-manager/nixos>` if you want it; otherwise the module now works without it |
| `pkgs.decky-bluetooth`, `pkgs.decky-couch-settings`, `pkgs.decky-voice-chat`, `pkgs.decky-time-left` (the flake's `packages` / `overlays.default`) | add `(import (couch-gaming + "/overlay.nix"))` to `nixpkgs.overlays` |

Putting it together:

```nix
let
  couch-gaming = builtins.fetchGit {
    url = "https://github.com/IceCubeMaker/nix-couch-gaming.git";
    rev = "<commit sha>";
  };
in
{
  imports = [
    <home-manager/nixos>                        # only if you use home-manager
    (couch-gaming + "/default.nix")
    ((import (couch-gaming + "/lib.nix")).settingsFile ./game-settings.json)
  ];

  nixpkgs.overlays = [ (import (couch-gaming + "/overlay.nix")) ];
  nixpkgs.config.allowUnfree = true;
  gaming.user = "alex";
}
```

`settingsFile` tells the Emulator Settings app which JSON file to write; a
missing file simply means no overrides. The app writes to and rebuilds the
configuration in `/etc/nixos` (see the README's "Emulator Settings app"
section), so keep the file there. The overlay only adds the four Decky
plugins as `pkgs` attributes — `gaming.decky` builds them itself, so most
configurations do not need it.

## 3. Using a nix-channel instead

```sh
sudo nix-channel --add https://github.com/IceCubeMaker/nix-couch-gaming/archive/<commit>.tar.gz couch-gaming
sudo nix-channel --update
```

Then `imports = [ <couch-gaming> ]`, with the helpers at
`<couch-gaming>/lib.nix` and `<couch-gaming>/overlay.nix`.

## Next

Copy the option block from
[`examples/living-room.nix`](../examples/living-room.nix) and see the
[option reference](../README.md#options-you-will-set) for everything else.
