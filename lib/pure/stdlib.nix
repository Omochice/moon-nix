# The standard library ships prebuilt.
# Only the manifests in its source tree say how its packages depend on each other.
{ lib, manifest }:
source:
let
  root = "moonbitlang/core";
  imports =
    target: package:
    map (x: if builtins.isAttrs x then x.path else x) (
      manifest.activeImports target (
        manifest.read "package" "${source}/${lib.removePrefix "${root}/" package}"
      )
    );
  visit =
    target: seen: package:
    if builtins.elem package seen then
      seen
    else
      lib.foldl' (visit target) seen (imports target package) ++ [ package ];
in
{
  /**
    Standard-library packages a program links, dependencies first.

    # Inputs

    `target`
    : backend the program is built for

    `imports`
    : import paths of the standard-library packages the program's own packages import
  */
  linkOrder =
    target: imports:
    # Every package imports the prelude without declaring it.
    lib.foldl' (visit target) [ ] (imports ++ [ "${root}/prelude" ]);
}
