# gaming/packages/element-desktop/package.nix
# Element Desktop for voice chat (gaming.voiceChat), pinned ahead of nixpkgs
# so its bundled Element Call matches what friends on matrix.org run (calls
# stayed silent on 1.12.30, Nov 2026). Desktop builds from the element-web
# monorepo tag; the bundled web app comes from the official release tarball,
# because building it from source (webpack) gets OOM-killed under a capped
# nix-daemon. Falls back to nixpkgs once nixpkgs reaches this version.
{ lib, pkgs }:

let
  elementVersion = "1.12.36";
  elementPin = {
    version = elementVersion;
    src = pkgs.fetchFromGitHub {
      owner = "element-hq";
      repo = "element-web";
      tag = "v${elementVersion}";
      hash = "sha256-SnZjhi7gXH+e8uI2DIKjLw7qwJN3vVailJSMU3hqxck=";
    };
    pnpmDeps = pkgs.fetchPnpmDeps {
      pname = "element";
      version = elementVersion;
      src = elementPin.src;
      pnpm = pkgs.pnpm_11;
      fetcherVersion = 4;
      hash = "sha256-+vDpUucpvUcg8GeCwSccEQFIX1TVfwXBU/L/O+6Y5wA=";
    };
  };
  # config.json matches nixpkgs' element-web-unwrapped (no guest accounts).
  element-web-prebuilt = pkgs.stdenvNoCC.mkDerivation {
    pname = "element-web";
    version = elementVersion;
    src = pkgs.fetchurl {
      url = "https://github.com/element-hq/element-web/releases/download/v${elementVersion}/element-v${elementVersion}.tar.gz";
      hash = "sha256-UFpRO115V93snWpEO2g+wL8s9VC5KX9O//syvedwvkg=";
    };
    nativeBuildInputs = [ pkgs.jq ];
    installPhase = ''
      cp -R . $out
      jq '. * {disable_guests: true}' config.sample.json > $out/config.json
    '';
  };
  element-desktop =
    if lib.versionOlder pkgs.element-desktop.version elementVersion then
      (pkgs.element-desktop.override {
        element-web = element-web-prebuilt;
      }).overrideAttrs
        (_: elementPin)
    else
      pkgs.element-desktop;
in
element-desktop
