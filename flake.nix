{
  description = "Capital & Markets, a Factorio 2.1 mod";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    devenv.url = "github:cachix/devenv";
    treefmt-nix.url = "github:numtide/treefmt-nix";
    treefmt-nix.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        inputs.devenv.flakeModule
        inputs.treefmt-nix.flakeModule
      ];

      # Factorio headless is only packaged for x86_64-linux.
      systems = [ "x86_64-linux" ];

      perSystem =
        {
          config,
          pkgs,
          lib,
          system,
          ...
        }:
        let
          info = builtins.fromJSON (builtins.readFile ./mod/info.json);
          release = "${info.name}_${info.version}";
          factorio = pkgs.factorio-headless;

          cm-headless = pkgs.writeShellApplication {
            name = "cm-headless";
            runtimeInputs = [
              factorio
              pkgs.coreutils
              pkgs.gnugrep
              pkgs.jq
            ];
            runtimeEnv.FACTORIO_DATA = "${factorio}/share/factorio/data";
            text = builtins.readFile ./nix/headless-test.sh;
          };

          # Only the mod and test mods, so doc and CI edits don't invalidate cached test results.
          testSource = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./mod
              (lib.fileset.maybeMissing ./tests)
            ];
          };

          headlessCheck =
            name: args:
            pkgs.runCommand name { } ''
              ${lib.getExe cm-headless} ${args} ${testSource}
              touch $out
            '';
        in
        {
          _module.args.pkgs = import inputs.nixpkgs {
            inherit system;
            config.allowUnfreePredicate = pkg: lib.getName pkg == "factorio-headless";
          };

          treefmt.programs = {
            nixfmt.enable = true;
            stylua.enable = true;
            shfmt.enable = true;
          };

          packages = {
            inherit cm-headless;

            # Factorio requires the zip and its top-level folder to be named <name>_<version>.
            default = pkgs.runCommand release { nativeBuildInputs = [ pkgs.zip ]; } ''
              cp -r ${./mod} ${release}
              mkdir $out
              zip -r $out/${release}.zip ${release}
            '';
          };

          checks = {
            lua-syntax = pkgs.runCommand "lua-syntax" { nativeBuildInputs = [ pkgs.lua5_2 ]; } ''
              find ${testSource} -name '*.lua' -print0 | xargs -0 -n1 luac -p
              touch $out
            '';
            headless-space-age = headlessCheck "headless-space-age" "";
            headless-base = headlessCheck "headless-base" "--no-space-age";
          };

          # Minimal shell for CI: no devenv, so it evaluates in pure mode.
          devShells.ci = pkgs.mkShell {
            packages = [
              cm-headless
              factorio
              pkgs.lua5_2
              config.treefmt.build.wrapper
            ];
          };

          devenv.shells.default = {
            containers = lib.mkForce { };

            packages = [
              cm-headless
              factorio
              pkgs.lua5_2
              pkgs.lua-language-server
              config.treefmt.build.wrapper
            ];

            scripts.link-mod = {
              description = "Symlink mod/ into the local Factorio mods directory";
              exec = ''
                mods="''${FACTORIO_MODS:-$HOME/.factorio/mods}"
                mkdir -p "$mods"
                ln -sfn "$DEVENV_ROOT/mod" "$mods/${info.name}"
                echo "Linked $mods/${info.name} -> $DEVENV_ROOT/mod"
              '';
            };

            scripts.smoke-test = {
              description = "Run the headless test (pass --no-space-age for base game only)";
              exec = ''cm-headless "$@" "$DEVENV_ROOT"'';
            };

            enterShell = ''
              echo "Capital & Markets dev shell: link-mod, smoke-test, cm-headless, treefmt"
            '';
          };
        };
    };
}
