# packages/gopher64/1.1.36.nix
#
# gopher64 v1.1.36 -- not yet in nixpkgs (which has 1.1.20 as of this nixpkgs
# pin). Bumped specifically for the netplay rewrite landed in 1.1.24: netplay
# moved from a self-hosted dedicated Go server to GGRS + WebRTC
# (matchbox_socket), with NAT traversal/matchmaking handled by gopher64's own
# cloud signaling server -- no self-hosting or port-forwarding needed. See
# modules/emulation/gopher64-version.nix for the option that picks this over
# the nixpkgs-provided 1.1.20.
#
# This is nixpkgs' own pkgs/by-name/go/gopher64/package.nix recipe (same
# build strategy: link against nixpkgs' sdl3/sdl3-ttf via pkg-config instead
# of letting SDL3 build itself from source) ported to 1.1.36. Two real
# upstream changes needed accounting for, not just line-number drift:
#   - Cargo.toml now splits sdl3-sys/sdl3-ttf-sys into two target-conditional
#     dependency blocks (non-android vs android) instead of one, so nixpkgs'
#     use-sdl3-via-pkg-config.patch (a positional Cargo.toml/Cargo.lock diff)
#     no longer applies -- redone here as a `substituteInPlace` on the
#     non-android block only, which is immune to that kind of drift. The
#     build.rs half of that patch (dropping the two DEP_SDL3*_OUT_DIR
#     .include()s that only matter when SDL3 builds from source) still
#     applies fine with fuzz, kept as its own small patch file
#     (use-sdl3-via-pkg-config-1.1.36.patch).
#   - Cargo.toml gained a direct (unconditional) build-dependency on
#     `sdl3-src`, used by build.rs purely for bindgen header access on the
#     Android target (`if os == "android" { ... sdl3_src::SOURCE_DIR ... }`,
#     never reached on Linux) -- left as-is, since removing it would break
#     compilation, not just static-vs-dynamic linking.
#   - reqwest/tokio-tungstenite's TLS features now pull in openssl-sys
#     building OpenSSL from source, which needs `perl` on PATH; nixpkgs'
#     1.1.20 recipe doesn't need it. Added to nativeBuildInputs below.
# no-homebrew.patch (nixpkgs' fifth patch) is dropped: it only touches macOS
# `cargo bundle` metadata, which this Linux build never reaches.
#
# To bump again: update version/src hash, retry the build with
# lib.fakeHash as cargoHash and copy the real one from the mismatch error,
# and re-check whether the substituteInPlace strings below still match
# Cargo.toml (upstream could reshuffle the sdl3-sys feature lists again).
{
  lib,
  clangStdenv,
  fetchFromGitHub,
  fetchgit,
  linkFarm,
  llvmPackages,
  runCommand,
  rustPlatform,
  gn,
  ninja,
  perl,
  pkg-config,
  python3,
  fontconfig,
  sdl3,
  sdl3-ttf,
  vulkan-loader,
  zstd,
  versionCheckHook,
}:
let
  stdenv = clangStdenv;
in
rustPlatform.buildRustPackage.override { inherit stdenv; } (finalAttrs: {
  pname = "gopher64";
  version = "1.1.36";

  __structuredAttrs = true;

  src = fetchFromGitHub {
    owner = "gopher64";
    repo = "gopher64";
    tag = "v${finalAttrs.version}";
    fetchSubmodules = true;
    hash = "sha256-OgQrinAYwBt+35HYQFPbfeyEexlf3GoDyWULdxPltOU=";
  };

  cargoPatches = [
    ./use-sdl3-via-pkg-config-1.1.36.patch
    ./no-lto.patch
    ./no-git-describe.patch
    ./volk-linking-order.patch
  ];

  cargoHash = "sha256-dCuowoqPL/noW02P16pRuEGTp8jeX0NJEHOT/e9EOhE=";

  postPatch = ''
    substituteInPlace .cargo/config.toml \
      --replace-fail 'rustflags = ["-C", "link-arg=-fuse-ld=lld"]' ""

    substituteInPlace Cargo.toml \
      --replace-fail \
        'sdl3-sys = { version = "0.6", features = ["build-from-source-static"] }' \
        'sdl3-sys = { version = "0.6" }' \
      --replace-fail \
        'sdl3-ttf-sys = { version = "0.6", features = ["build-static-vendored", "no-sdlttf-harfbuzz", "no-sdlttf-plutosvg"] }' \
        'sdl3-ttf-sys = { version = "0.6" }'
  '';

  env = {
    SKIA_SOURCE_DIR =
      let
        repo = fetchFromGitHub {
          owner = "rust-skia";
          repo = "skia";
          tag = "m142-0.89.1";
          hash = "sha256-J7mBQ124/dODxX6MsuMW1NHizCMATAqdSzwxpP2afgk=";
        };
        externals = linkFarm "skia-externals" (
          lib.mapAttrsToList (name: value: {
            inherit name;
            path = fetchgit value;
          }) (lib.importJSON ./skia-externals.json)
        );
      in
      runCommand "source" { } ''
        cp -R ${repo} $out
        chmod -R +w $out
        ln -s ${externals} $out/third_party/externals
      '';

    SKIA_GN_COMMAND = lib.getExe gn;
    SKIA_NINJA_COMMAND = lib.getExe ninja;
    ZSTD_SYS_USE_PKG_CONFIG = true;
    LIBCLANG_PATH = "${lib.getLib llvmPackages.libclang}/lib";
    GIT_DESCRIBE = finalAttrs.version;
  };

  nativeBuildInputs = [
    pkg-config
    python3
    perl # openssl-sys builds OpenSSL from source; needs perl's Configure
  ];

  buildInputs = [
    fontconfig
    sdl3
    sdl3-ttf
    zstd
    # 1.1.36 switched Slint's renderer from Skia to wgpu (see the
    # "renderer-femtovg-wgpu" feature in Cargo.toml), which needs the Vulkan
    # *loader* (libvulkan.so.1) at runtime -- without it wgpu finds zero GPU
    # adapters and the whole GUI silently never shows a window (no crash, no
    # error unless RUST_LOG=debug). Just listing vulkan-loader here isn't
    # enough on its own: wgpu/ash dlopen()s libvulkan.so.1 at runtime rather
    # than linking it normally, so it never shows up as a NEEDED entry (see
    # `ldd`) and nothing in the build actually pulls its lib dir onto the
    # binary's RPATH -- hence the explicit patchelf in postFixup below.
    # (Once libvulkan.so.1 itself loads, its own ICD search already finds
    # Mesa's json files under /run/opengl-driver system-wide, no further
    # patching needed there -- confirmed with `vulkaninfo`.)
    vulkan-loader
  ];

  postFixup = ''
    patchelf --add-rpath ${lib.makeLibraryPath [ vulkan-loader ]} $out/bin/gopher64
  '';

  doCheck = false;
  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];

  meta = {
    description = "N64 emulator (netplay rewrite: GGRS + WebRTC cloud traversal, no self-hosted server needed)";
    homepage = "https://loganmc10.itch.io/gopher64";
    downloadPage = "https://github.com/gopher64/gopher64/releases";
    changelog = "https://github.com/gopher64/gopher64/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.gpl3Only;
    mainProgram = "gopher64";
    platforms = [ "x86_64-linux" ];
  };
})
