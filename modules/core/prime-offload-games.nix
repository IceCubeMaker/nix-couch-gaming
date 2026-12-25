# modules/core/prime-offload-games.nix
# On a PRIME-offload laptop (gpu-nvidia-prime.nix) the Intel iGPU renders
# everything unless a program is started with the offload variables, so
# Heroic/Epic games, emulators and Minecraft ran on the slow GPU. This overlay
# wraps those packages' binaries (and fixes their .desktop Exec paths) to set
# the same variables `nvidia-offload` does, so every way of starting them --
# app menu, ES-DE, Big Picture, terminal -- gets the dGPU; whatever they launch
# (Wine/Proton games, emulated games) inherits it.
#
# Also exposes for other modules:
#   pkgs.primeOffloadEnv  the variables ({} when there is no PRIME offload)
#   pkgs.primeOffload     pkg -> wrapped pkg (identity without PRIME offload)
# Steam gets the variables via programs.steam.package's extraEnv (gaming.nix).
#
# Light 2D emulators (NES/SNES/GB...) are left on the iGPU on purpose: no
# gain, and keeping the dGPU asleep saves battery.
{ config, lib, ... }:

let
  enabled = config.hardware.nvidia.prime.offload.enable;

  offloadEnv = {
    __NV_PRIME_RENDER_OFFLOAD = "1";
    __NV_PRIME_RENDER_OFFLOAD_PROVIDER = "NVIDIA-G0";
    __GLX_VENDOR_LIBRARY_NAME = "nvidia";
    __VK_LAYER_NV_optimus = "NVIDIA_only";
  };

  wrapped = [
    "heroic"
    "lutris"
    "itch"
    "prismlauncher"
    "osu-lazer-bin"
    "retroarch"
    "dolphin-emu"
    "cemu"
    "ryubing"
    "azahar"
    "pcsx2"
    "rpcs3"
    "ppsspp"
    "vita3k"
    "flycast"
    "mupen64plus"
    "simple64"
    "ares"
    "melonds"
    "widemelon"
  ];
in
{
  nixpkgs.overlays = [
    (
      _final: prev:
      let
        setFlags = lib.concatStringsSep " " (lib.mapAttrsToList (k: v: "--set ${k} ${v}") offloadEnv);
        wrap =
          pkg:
          prev.symlinkJoin {
            # Same name as the original, so lib.getName/getVersion (package-pins)
            # still read it correctly.
            inherit (pkg) name;
            paths = [ pkg ];
            nativeBuildInputs = [ prev.makeWrapper ];
            postBuild = ''
              # A dir that's a symlink into another store path can't be edited:
              # make it a real dir of symlinks first.
              for d in bin share/applications; do
                if [ -L "$out/$d" ]; then
                  t=$(readlink -f "$out/$d"); rm "$out/$d"; mkdir "$out/$d"
                  ln -s "$t"/* "$out/$d/"
                fi
              done
              for f in ${pkg}/bin/*; do
                [ -f "$f" ] && [ -x "$f" ] || continue
                n=$(basename "$f")
                rm "$out/bin/$n"
                makeWrapper "$f" "$out/bin/$n" ${setFlags}
              done
              if [ -d ${pkg}/share/applications ]; then
                for d in ${pkg}/share/applications/*.desktop; do
                  n=$(basename "$d")
                  rm "$out/share/applications/$n"
                  sed "s|${pkg}/bin/|$out/bin/|g" "$d" > "$out/share/applications/$n"
                done
              fi
            '';
            passthru = (pkg.passthru or { }) // {
              unwrapped = pkg;
            };
            meta = pkg.meta or { };
          }
          // lib.optionalAttrs (pkg ? pname) { inherit (pkg) pname; }
          // lib.optionalAttrs (pkg ? version) { inherit (pkg) version; };
        primeOffload = pkg: if enabled then wrap pkg else pkg;
      in
      {
        primeOffloadEnv = if enabled then offloadEnv else { };
        inherit primeOffload;
      }
      // lib.genAttrs wrapped (n: primeOffload prev.${n})
    )
  ];
}
