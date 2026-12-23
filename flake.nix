# gaming/flake.nix
# Packs the gaming modules as a flake: nixosModules for a system or with
# home-manager already imported, plus an example living-room system.
{
  description = "A play-ready NixOS gaming setup: Steam, every emulator as Steam tiles, controllers, Big Picture console mode, Remote Play together";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
    }:
    {
      # One import does everything: the gaming module plus home-manager's
      # NixOS module (importing it twice is harmless, so this also works in
      # configs that already use home-manager).
      nixosModules.default = {
        imports = [
          home-manager.nixosModules.home-manager
          ./default.nix
        ];
      };
      # Backwards-compatible alias; `.default` now already includes it.
      nixosModules.withHomeManager = self.nixosModules.default;
      # Plain module for configs that manage home-manager themselves (or want
      # the home-manager-free path from modules/home.nix).
      nixosModules.plain = import ./default.nix;

      # Where the Emulator Settings app saves; import it with a path in your config:
      #   imports = [ (inputs.gaming.lib.settingsFile ./game-settings.json) ];
      # The same helper is available without flakes in ./lib.nix.
      lib = import ./lib.nix;

      # The Decky plugins (gaming.decky adds them by itself).
      packages.x86_64-linux.decky-couch-settings =
        nixpkgs.legacyPackages.x86_64-linux.callPackage ./tools/decky/couch-settings/package.nix
          { };

      packages.x86_64-linux.decky-voice-chat =
        nixpkgs.legacyPackages.x86_64-linux.callPackage ./tools/decky/voice-chat/package.nix
          { };

      packages.x86_64-linux.decky-bluetooth =
        nixpkgs.legacyPackages.x86_64-linux.callPackage ./tools/decky/bluetooth/package.nix
          { };

      packages.x86_64-linux.decky-time-left =
        nixpkgs.legacyPackages.x86_64-linux.callPackage ./tools/decky/time-left/package.nix
          { };

      # `nix flake check` evaluates the example console.
      nixosConfigurations.example = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          self.nixosModules.withHomeManager
          ./examples/living-room.nix
          {
            boot.loader.grub.device = "nodev";
            fileSystems."/" = {
              device = "/dev/disk/by-label/nixos";
              fsType = "ext4";
            };
            system.stateVersion = "26.05";
            nixpkgs.config.allowUnfree = true;
          }
        ];
      };
    };
}
