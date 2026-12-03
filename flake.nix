{
  description = "Nix project and package builders for MoonBit";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    moonbit-overlay = {
      url = "github:moonbit-community/moonbit-overlay/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # A check plans from this tree to prove that a build works without import-from-derivation.
    # Reading the same sources out of the toolchain would need it.
    moonbit-core = {
      url = "https://github.com/moonbit-community/moonbit-overlay/releases/download/v1.0.0-rc1%2B3c0520448%2Bccd306a/moonbit-core.tar.gz";
      flake = false;
    };
  };
  outputs =
    {
      self,
      nixpkgs,
      moonbit-overlay,
      moonbit-core,
    }:
    let
      forEachSystem = nixpkgs.lib.genAttrs [
        "x86_64-linux"
        "aarch64-darwin"
      ];
    in
    {
      lib = {
        mkMoonNix = import ./default.nix;
        mkMoon2Nix = self.lib.mkMoonNix; # Compatibility for existing flakes.
      };
      formatter = forEachSystem (system: nixpkgs.legacyPackages.${system}.nixfmt);
      checks = forEachSystem (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          pure = import ./tests/pure {
            inherit pkgs;
            toolchain = moonbit-overlay.packages.${system}.latest;
            stdlibSource = moonbit-core;
          };
        in
        {
          pure-evaluation = pure.evaluation;
          pure-wasm = pure.wasm;
          pure-js = pure.js;
          pure-native = pure.native;
          native-references = pure.native-references;
          stdlib-plan = pure.stdlib-plan;
          available-stdlib-plan = pure.available-stdlib-plan;
          legacy-link = pure.legacy-link;
          c-stub = pure.c-stub;
          dot-files = pure.dot-files;
          virtual = pure.virtual;
          workspace-prebuild = pure.workspace-prebuild;
          generated-c = pure.generated-c;
          registry-source = pure.registry-source;
          formatting = pkgs.runCommand "moon-nix-formatting" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
            find ${self} -name '*.nix' -print0 | xargs -0 nixfmt --check
            touch $out
          '';
        }
      );
    };
}
