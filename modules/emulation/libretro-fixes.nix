# modules/emulation/libretro-fixes.nix
# Fixes for libretro cores as nixpkgs builds them, applied as an overlay so
# RetroArch, the Big Picture launcher and the core list all get the fixed one.
#
# melonds: the .so asks for an executable stack (PT_GNU_STACK RWE), which
# glibc 2.41+ refuses for a dlopen()ed library ("cannot enable executable
# stack as shared object requires"), so RetroArch failed to load it and every
# DS game quit at once. The core doesn't need it; clear the flag.
# No options.
{ pkgs, ... }:

let
  # Clear PF_X on the PT_GNU_STACK program header of a 64-bit little-endian
  # ELF. (This nixpkgs' patchelf predates --clear-execstack.)
  clearExecstack = pkgs.writeText "clear-execstack.py" ''
    import struct, sys
    for path in sys.argv[1:]:
        with open(path, "r+b") as f:
            h = f.read(64)
            phoff, = struct.unpack_from("<Q", h, 0x20)
            phentsize, phnum = struct.unpack_from("<HH", h, 0x36)
            for i in range(phnum):
                off = phoff + i * phentsize
                f.seek(off)
                ptype, flags = struct.unpack("<II", f.read(8))
                if ptype == 0x6474E551 and flags & 1:  # PT_GNU_STACK, PF_X
                    f.seek(off + 4)
                    f.write(struct.pack("<I", flags & ~1))
  '';
in
{
  nixpkgs.overlays = [
    (final: prev: {
      libretro = prev.libretro // {
        melonds = prev.libretro.melonds.overrideAttrs (old: {
          postFixup = (old.postFixup or "") + ''
            ${final.python3}/bin/python3 -I ${clearExecstack} $out/lib/retroarch/cores/*.so
          '';
        });
      };
    })
  ];
}
