{
  pkgs,
  toolchain,
  # Reading it from the toolchain needs import-from-derivation.
  # A tree of the same sources that is already available plans without it.
  stdlibSource ? "${toolchain}/lib/core",
}:
import ./lib { inherit pkgs toolchain stdlibSource; }
