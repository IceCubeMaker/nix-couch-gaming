# packages/gopher64/1.2.4.nix
#
# gopher64 v1.2.4, upstream's own Linux build (the release's
# gopher64-linux-x86_64), patched to run on NixOS. Not from source like
# 1.1.36.nix: every 1.2.x release needs rustc >= 1.100 (Cargo.toml
# rust-version), and nixpkgs has 1.98 (this flake's pin) / 1.99 (unstable).
# Once nixpkgs has 1.100, 1.1.36.nix ports over with sdl3-sys/sdl3-ttf-sys
# 0.6 -> 0.7 in its substituteInPlace (its four cargoPatches still apply,
# checked against 1.2.4).
#
# The binary links only libc/libstdc++/libgcc_s/fontconfig; SDL3 is built
# in. SDL and wgpu dlopen() the rest at runtime (Vulkan, X11/Wayland,
# PulseAudio/PipeWire/ALSA, udev for pads), so those go on its RPATH via
# runtimeDependencies -- without libvulkan wgpu finds no adapter and no
# window ever shows (see 1.1.36.nix).
{
  lib,
  stdenv,
  fetchurl,
  patchelf,
  fontconfig,
  vulkan-loader,
  libx11,
  libxext,
  libxcursor,
  libxi,
  libxrandr,
  libxfixes,
  libxscrnsaver,
  libxkbcommon,
  wayland,
  libdecor,
  libpulseaudio,
  pipewire,
  alsa-lib,
  udev,
  dbus,
  libusb1,
  libGL,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "gopher64";
  version = "1.2.4";

  src = fetchurl {
    url = "https://github.com/gopher64/gopher64/releases/download/v${finalAttrs.version}/gopher64-linux-x86_64";
    hash = "sha256-2NNCk21ReOyezPfp15OuEbj65XybmEgdZcw1QpAdmrM=";
  };

  dontUnpack = true;
  dontBuild = true;

  # patchelf by hand, not autoPatchelfHook: that also resolves SDL's
  # .note.dlopen list (steam_api, sndio, jack, GLES 1, ...) and crashed
  # when told to ignore the missing ones.
  nativeBuildInputs = [ patchelf ];
  libPath = lib.makeLibraryPath [
    stdenv.cc.cc.lib
    fontconfig
    vulkan-loader
    libx11
    libxext
    libxcursor
    libxi
    libxrandr
    libxfixes
    libxscrnsaver
    libxkbcommon
    wayland
    libdecor
    libpulseaudio
    pipewire
    alsa-lib
    udev
    dbus
    libusb1
    libGL
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/gopher64
    patchelf --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" \
      --set-rpath "$libPath" $out/bin/gopher64
    runHook postInstall
  '';

  dontPatchELF = true;
  dontStrip = true;

  meta = {
    description = "N64 emulator (upstream's Linux build)";
    homepage = "https://loganmc10.itch.io/gopher64";
    downloadPage = "https://github.com/gopher64/gopher64/releases";
    changelog = "https://github.com/gopher64/gopher64/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.gpl3Only;
    mainProgram = "gopher64";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
