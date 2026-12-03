{
  pkgs,
  toolchain,
  stdlibSource,
}:
let
  inherit (pkgs) lib;
  api = import ../../default.nix { inherit pkgs toolchain; };
  # Sources of another release would say nothing about the toolchain under test.
  availableStdlibApi =
    if lib.hasPrefix "v${(manifest.read "module" "${stdlibSource}").version}+" toolchain.version then
      import ../../default.nix { inherit pkgs toolchain stdlibSource; }
    else
      throw "stdlibSource is not the core of toolchain ${toolchain.version}";
  manifest = import ../../lib/pure/manifest.nix { inherit lib; };
  resolver = import ../../lib/pure/resolve.nix { inherit lib manifest; };
  registry = {
    "test/lib" = {
      "0.1.0" = {
        src = ./fixtures/lib-old;
      };
      "2.0.0" = {
        src = ./fixtures/lib-new;
      };
    };
    "test/bridge"."1.0.0" = {
      src = ./fixtures/bridge;
      deps."test/lib" = "2.0.0";
    };
  };
  project =
    target:
    api.buildProject {
      src = ./fixtures/app;
      mainPackage = "test/app/main";
      inherit registry target;
    };
  cProject = api.buildProject {
    src = ./fixtures/c-stub;
    mainPackage = "test/cstub/main";
    target = "native";
  };
  dotFilesProject = api.buildProject {
    src = ./fixtures/dot-files;
    mainPackage = "test/dotfiles/main";
    target = "native";
  };
  archiveRegistry = {
    "test/lib" = {
      "0.1.0" = {
        url = "file://${./fixtures/registry-download/user/test/lib/0.1.0.zip}";
        checksum = "24b6def2e0d26d96c4d7fcd664d124cfd559a5714ae78b6da070a088e698103d";
      };
      "2.0.0" = {
        url = "file://${./fixtures/registry-download/user/test/lib/2.0.0.zip}";
        checksum = "0a9c9b256cfcf33c3a0e1860ba7474924d68b951b62748a9c8345cc2c67e6e59";
      };
    };
    "test/bridge"."1.0.0" = {
      url = "file://${./fixtures/registry-download/user/test/bridge/1.0.0.zip}";
      checksum = "7b2bf1468c7adcd7be5b42521a1026b9fcb1a6915298acd94cbc49a48feaef84";
      deps."test/lib" = "2.0.0";
    };
  };
  archiveProject = api.buildProject {
    src = ./fixtures/app;
    mainPackage = "test/app/main";
    target = "native";
    registry = ./fixtures/registry;
    registryDownloadUrl = "file://${./fixtures/registry-download}";
  };
  workspaceProject =
    target:
    api.buildProject {
      src = ./fixtures/workspace;
      mainPackage = "work/app/main";
      inherit target registry;
      prebuildInputs = _: [ pkgs.python3 ];
    };
  generatedCProject = api.buildProject {
    src = ./fixtures/generated-c;
    mainPackage = "test/generated/main";
    target = "native";
    prebuildInputs = _: [ pkgs.python3 ];
  };
  virtualProject =
    target: entry:
    api.buildProject {
      src = ./fixtures/virtual;
      mainPackage = "test/virtual/main-${entry}";
      inherit target;
    };
  prebuildRules =
    rules:
    (import ../../lib/pure/prebuild.nix {
      inherit pkgs toolchain;
      stdenv = pkgs.stdenv;
      nativeBuildInputs = [ ];
      prebuildInputs = _: [ ];
    })
      {
        fqn = "test/generated/main";
        stem = "invalid-prebuild";
        directory = ./fixtures/generated-c/main;
        module = {
          source = ./fixtures/generated-c;
          raw = { };
        };
        raw.pre-build = rules;
      };
  parsed = api.parseManifest "module" ''
    // punctuation and comments inside strings stay intact
    name = "test/parser"
    import { "test/lib@1.0.0" }
    options(source: "src", "compile-flags": ["-O2",], rule: [{ "name": "https://example.test/a", "command": "echo \"hi\"" },])
  '';
  resolved = api.resolveDependencies {
    root.deps = {
      "test/lib" = "0.1.0";
      "test/bridge" = "1.0.0";
    };
    inherit registry;
  };
  rejected = expression: !(builtins.tryEval (builtins.deepSeq expression true)).success;
  upgraded = resolver.resolve {
    root.deps = {
      a = "1.0.0";
      b = "1.0.0";
    };
    registry = {
      a."1.0.0".deps.c = "0.1.0";
      b."1.0.0".deps.c = "1.1.0";
      c = {
        "0.1.0" = { };
        "1.1.0" = { };
        "1.9.0" = { };
      };
    };
  };
  checks = {
    parser =
      parsed.name == "test/parser"
      && parsed.source == "src"
      && parsed.deps."test/lib" == "1.0.0"
      &&
        parsed.rule == [
          {
            name = "https://example.test/a";
            command = ''echo "hi"'';
          }
        ];
    cfgImports =
      let
        package = api.parseManifest "package" ''
          import { "test/always" }
          #cfg(any(target="native", target="wasm"))
          import { "test/native" @n }
          #cfg(not(target="js"))
          import { "test/not-js" }
          #cfg(all(target="js", not(target="native")))
          import { "test/js" } for "test"
        '';
      in
      manifest.activeImports "native" package == [
        "test/always"
        {
          path = "test/native";
          alias = "n";
        }
        { path = "test/not-js"; }
      ]
      && manifest.activeImports "js" package == [ "test/always" ]
      && builtins.length package.for-test == 1;
    cfgOutsideImport = rejected (
      api.parseManifest "package" ''
        #cfg(target="native")
        warnings = "-1"
      ''
    );
    conflictingVersions = rejected resolved;
    minimumVersion = upgraded.selected.c == [ "1.1.0" ];
    compatible01 = resolver.satisfies "0.1.0" "1.0.0" && !resolver.satisfies "1.0.0" "2.0.0";
    semver =
      resolver.versionCompare "1.0.0-alpha.2" "1.0.0-alpha.10" < 0
      && resolver.versionCompare "1.0.0-rc.1" "1.0.0" < 0
      && resolver.versionCompare "1.0.0+x" "1.0.0+y" == 0;
    index =
      (resolver.resolve {
        root.deps."test/lib" = "0.1.0";
        registry = ./fixtures/index;
      }).selected."test/lib" == [ "0.1.0" ];
    flakeInputRegistry =
      (resolver.resolve {
        root.deps."test/lib" = "0.1.0";
        registry.outPath = "${./fixtures/index}";
      }).selected."test/lib" == [ "0.1.0" ];
    fetchedSource =
      (builtins.fromJSON (
        builtins.readFile (
          (import ../../lib/pure/fetchSource.nix { inherit pkgs; }) { } {
            name = "test/lib";
            version = "0.1.0";
            entry = {
              url = "file://${./fixtures/lib-old.tar.gz}";
              narHash = "sha256-plDHh7RxcPVArDAR/a8lgh0qKraes91QeEKwJq+C1VY=";
            };
          }
          + "/moon.mod.json"
        )
      )).version == "0.1.0";
    wrongSource = rejected (
      api.buildProject {
        src = ./fixtures/app;
        mainPackage = "test/app/main";
        inherit registry;
        sources."test/lib@2.0.0" = ./fixtures/lib-old;
      }
    );
    undeclaredImport = rejected (
      api.buildProject {
        src = ./fixtures/app;
        mainPackage = "test/app/main";
        registry = registry // {
          "test/bridge"."1.0.0" = {
            src = ./fixtures/bridge;
          };
        };
      }
    );
    versionCycle =
      (resolver.resolve {
        root.deps.a = "1.0.0";
        registry = {
          a."1.0.0".deps.b = "1.0.0";
          b."1.0.0".deps.a = "1.0.0";
        };
      }).selected == {
        a = [ "1.0.0" ];
        b = [ "1.0.0" ];
      };
    traversal = rejected (
      resolver.resolve {
        root.deps."../outside" = "1.0.0";
        registry = ./fixtures/index;
      }
    );
    workspace =
      builtins.length (workspaceProject "wasm-gc").plan.order == 3
      && !(workspaceProject "wasm-gc").plan.resolution.selected ? "work/shared";
    workspaceDotMember =
      builtins.length
        (api.buildProject {
          src = ./fixtures/dot-member;
          mainPackage = "test/dot/main";
        }).plan.order == 1;
    dotFilePaths =
      dotFilesProject.passthru.plan.packages."test/dotfiles@0.1.0|main".stubs == [
        "stub.c"
      ];
    prebuildChain =
      builtins.length (workspaceProject "wasm-gc").actions.prebuild."work/app@0.1.0|main" == 2;
    prebuildCycle = rejected (prebuildRules [
      {
        input = "b.mbt";
        output = "a.mbt";
        command = "cp $input $output";
      }
      {
        input = "a.mbt";
        output = "b.mbt";
        command = "cp $input $output";
      }
    ]);
    prebuildDuplicate = rejected (prebuildRules [
      {
        output = "a.mbt";
        command = "touch $output";
      }
      {
        output = "a.mbt";
        command = "touch $output";
      }
    ]);
    virtualLink =
      builtins.elem "test/virtual@local|impl" (virtualProject "wasm-gc" "override").plan.linkOrder
      && !builtins.elem "test/virtual@local|api" (virtualProject "wasm-gc" "override").plan.linkOrder;
    missingImplementation = rejected (virtualProject "wasm-gc" "missing");
    conflictingOverrides = rejected (virtualProject "wasm-gc" "conflict");
    sharedConsumer =
      (virtualProject "wasm-gc" "default").actions."test/virtual@local|consumer".drvPath
      == (virtualProject "wasm-gc" "override").actions."test/virtual@local|consumer".drvPath;
    nativeMainProgram = (virtualProject "native" "default").meta.mainProgram == "main-default";
    callerMeta =
      let
        built = api.buildProject {
          src = ./fixtures/app;
          mainPackage = "test/app/main";
          target = "native";
          inherit registry;
          meta = {
            mainProgram = "renamed";
            description = "caller";
          };
        };
      in
      built.meta.mainProgram == "renamed" && built.meta.description == "caller";
    cArchives =
      builtins.length (builtins.attrNames cProject.actions.cStubs) == 3
      && builtins.length cProject.actions.cStubs."test/cstub@local|lib".objects == 2;
    pkgtypeMain =
      builtins.length
        (api.buildProject {
          src = ./fixtures/pkgtype;
          mainPackage = "test/pkgtype/main";
        }).passthru.plan.order == 1;
    invalidVersion = rejected (resolver.semver "01.0.0");
    missingVersion = rejected (resolver.resolve { root.deps.x = "1.0.0"; });
    invalidSyntax = rejected (api.parseManifest "package" ''import { "x" as }'');
    cycle = rejected (
      api.buildProject {
        src = ./fixtures/cycle;
        mainPackage = "test/cycle/main";
      }
    );
    missingMain = rejected (
      api.buildProject {
        src = ./fixtures/prebuild;
        mainPackage = "test/prebuild/main";
      }
    );
    graph =
      builtins.length (project "wasm-gc").passthru.plan.order == 3
      && (project "wasm-gc").passthru.plan.packages."test/lib@2.0.0|".fqn == "test/lib"
      && (project "wasm-gc").passthru.plan.packages."test/app@0.1.0|main".files == [ "main.mbt" ];
    jsFiles =
      (project "js").passthru.plan.packages."test/app@0.1.0|main".files == [
        "main.js.mbt"
        "main.mbt"
      ];
  };
  # moon decides what a program links, so its own plan is the reference for the planned set.
  stdlibPlan =
    name: api:
    let
      targets = [
        "wasm-gc"
        "js"
        "native"
      ];
      project =
        target:
        api.buildProject {
          src = ./fixtures/stdlib;
          mainPackage = "test/stdlib/main";
          inherit target;
        };
      planned =
        target:
        pkgs.writeText "planned-${target}" (
          lib.concatMapStrings (path: "${path}\n") (
            lib.sort builtins.lessThan (project target).plan.stdlibOrder
          )
        );
    in
    pkgs.runCommandCC name { nativeBuildInputs = [ toolchain ]; } ''
      export HOME=$TMPDIR MOON_HOME=${toolchain} LC_ALL=C
      cp -r ${./fixtures/stdlib} project
      chmod -R u+w project
      ${lib.concatMapStringsSep "\n" (target: ''
        (cd project && moon build --dry-run --release --target ${target}) \
          | grep ' link-core ' | tr ' ' '\n' | tr -d "'" | grep '/bundle/.*\.core$' \
          | while read -r core; do
              package=''${core#*/bundle/}
              echo "moonbitlang/core/''${package%/*}"
            done | sort > moon-${target}
        test -s moon-${target}
        diff -u ${planned target} moon-${target}
      '') targets}
      ${project "native"}/bin/main > result
      test "$(cat result)" = 1
      cp result $out
    '';
  failures = builtins.attrNames (lib.filterAttrs (_: value: !value) checks);
  evaluation =
    if failures != [ ] then
      throw "pure Nix checks failed: ${lib.concatStringsSep ", " failures}"
    else
      pkgs.writeText "moon-nix-pure-evaluation" (builtins.toJSON checks);
in
{
  inherit
    evaluation
    checks
    archiveRegistry
    archiveProject
    ;
  workspace-prebuild =
    pkgs.runCommand "moon-nix-workspace-prebuild-test" { nativeBuildInputs = [ toolchain ]; }
      ''
        moonrun ${workspaceProject "wasm-gc"}/bin/main.wasm > result
        test "$(cat result)" = 42
        cp result $out
      '';
  generated-c = pkgs.runCommand "moon-nix-generated-c-test" { } ''
    ${generatedCProject}/bin/main > result
    test "$(cat result)" = 42
    cp result $out
  '';
  virtual =
    pkgs.runCommand "moon-nix-virtual-test"
      {
        nativeBuildInputs = [
          toolchain
          pkgs.nodejs
        ];
      }
      ''
        ${lib.concatMapStringsSep "\n"
          (
            target:
            lib.concatMapStringsSep "\n"
              (
                entry:
                let
                  project = virtualProject target entry;
                  expected =
                    if entry == "default" then
                      "11"
                    else if entry == "override" then
                      "12"
                    else if entry == "abort" then
                      "13"
                    else
                      "7";
                  program = "${project}/bin/main-${entry}";
                  command =
                    if target == "native" then
                      program
                    else if target == "js" then
                      "node ${program}.js"
                    else
                      "moonrun ${program}.wasm";
                in
                "${command} > result\ntest \"$(cat result)\" = ${expected}"
              )
              [
                "default"
                "override"
                "abstract"
                "abort"
              ]
          )
          [
            "wasm-gc"
            "js"
            "native"
          ]
        }
        cp result $out
      '';
  c-stub = pkgs.runCommand "moon-nix-c-stub-test" { } ''
    ${cProject}/bin/main > result
    test "$(cat result)" = 43
    cp result $out
  '';
  dot-files = pkgs.runCommand "moon-nix-dot-files-test" { } ''
    ${dotFilesProject}/bin/main > result
    test "$(cat result)" = 42
    cp result $out
  '';
  registry-source = pkgs.runCommand "moon-nix-registry-source-test" { } ''
    ${archiveProject}/bin/main > result
    test "$(cat result)" = 4
    cp result $out
  '';
  wasm = pkgs.runCommand "moon-nix-pure-wasm-test" { nativeBuildInputs = [ toolchain ]; } ''
    moonrun ${project "wasm-gc"}/bin/main.wasm > result
    test "$(cat result)" = 4
    cp result $out
  '';
  js = pkgs.runCommand "moon-nix-pure-js-test" { nativeBuildInputs = [ pkgs.nodejs ]; } ''
    node ${project "js"}/bin/main.js > result
    test "$(cat result)" = 4
    cp result $out
  '';
  stdlib-plan = stdlibPlan "moon-nix-stdlib-plan-test" api;
  available-stdlib-plan = stdlibPlan "moon-nix-available-stdlib-plan-test" availableStdlibApi;
  legacy-link =
    let
      src = pkgs.writeTextDir "main.mbt" ''
        fn main {
          let m : @hashmap.HashMap[Int, Int] = @hashmap.new()
          m.set(1, 2)
          println(m.length())
        }
      '';
      core = api.buildMoonbitPackage {
        pname = "legacy_main";
        pkg = "test/legacy/main";
        files = [ "main.mbt" ];
        isMain = true;
        stdImports = [
          {
            sub = "hashmap";
            last = "hashmap";
            alias = "hashmap";
          }
        ];
        inherit src toolchain;
      };
      program = api.linkMoonbitProgram {
        pname = "legacy_main";
        main = "test/legacy/main";
        cores = [
          {
            inherit core;
            name = "legacy_main";
          }
        ];
        stdlibImports = [ "moonbitlang/core/hashmap" ];
        inherit toolchain;
      };
    in
    pkgs.runCommand "moon-nix-legacy-link-test" { nativeBuildInputs = [ toolchain ]; } ''
      moonrun ${program}/legacy_main.wasm > result
      test "$(cat result)" = 1
      cp result $out
    '';
  # Debug info left in the executable would pull the toolchain and build tree into its closure.
  native-references =
    pkgs.runCommand "moon-nix-native-references-test"
      {
        disallowedReferences = [
          toolchain
          (project "native").actions.runtime
        ];
      }
      ''
        cp ${(project "native").actions.executable}/main $out
      '';
  native = pkgs.runCommand "moon-nix-pure-native-test" { } ''
    ${project "native"}/bin/main > result
    test "$(cat result)" = 4
    cp result $out
  '';
}
