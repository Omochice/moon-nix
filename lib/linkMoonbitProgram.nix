# Link a set of `.core`s (a package and its dependency closure, dependencies
# first) into the final wasm-gc artifact, via `moonc link-core`. The companion to
# [buildMoonbitPackage]; the standard-library cores those packages reach are pulled
# from the toolchain bundle automatically.
#
#   moon-nix.linkMoonbitProgram {
#     pname = "a_b";
#     main  = "a/b";                                   # `-main` entry FQN
#     cores = [ { core = depDrv; name = "dep_stem"; }  # deps first …
#               { core = ownDrv; name = "a_b"; } ];    # … own core last
#     stdlibImports = [ "moonbitlang/core/hashmap" ];  # stdlib packages `cores` import
#     stdlibSource = coreTree;                         # optional, avoids IFD on the toolchain
#     toolchain = toolchain;
#   }
#   # → $out/a_b.wasm
{
  lib,
  stdenv,
  stdlibOf,
}:
{
  pname,
  main,
  # ordered (dependencies first): [ { core = <drv>; name = "<stem>"; } ]
  cores ? [ ],
  # source-location mapping (optional): [ { pkg = "a/b"; src = <path>; } ]
  pkgSources ? [ ],
  target ? "wasm-gc",
  stdlibImports ? [ ],
  toolchain,
  stdlibSource ? "${toolchain}/lib/core",
}:
let
  bundle = "${toolchain}/lib/core/_build/${target}/release/bundle";
  stdlibArgs = map (
    path: "${bundle}/${lib.removePrefix "moonbitlang/core/" path}/${builtins.baseNameOf path}.core"
  ) ((stdlibOf stdlibSource).linkOrder target stdlibImports);
  coreArgs = map (c: "${c.core}/${c.name}.core") cores;
  pkgSrcArgs = lib.concatMap (p: [
    "-pkg-sources"
    "${p.pkg}:${p.src}"
  ]) pkgSources;
  # wasm-gc links straight to the final `.wasm`; native `link-core` instead emits
  # an intermediate `.c` that `makeMoonbitExecutable` then compiles + links.
  ext = if target == "native" then "c" else "wasm";
in
stdenv.mkDerivation {
  name = pname;
  dontUnpack = true;
  nativeBuildInputs = [ toolchain ];
  phases = [ "buildPhase" ];
  buildPhase = ''
    runHook preBuild
    mkdir -p $out
    moonc link-core ${lib.escapeShellArgs (stdlibArgs ++ coreArgs)} \
      -main ${main} -o $out/${pname}.${ext} \
      ${lib.escapeShellArgs pkgSrcArgs} \
      -pkg-sources moonbitlang/core:${toolchain}/lib/core \
      -target ${target}
    runHook postBuild
  '';
}
