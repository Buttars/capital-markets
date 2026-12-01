{
  description = "Capital & Markets, a Factorio 2.0 mod";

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

      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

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
        in
        {
          _module.args.pkgs = import inputs.nixpkgs {
            inherit system;
            config.allowUnfreePredicate = pkg: lib.getName pkg == "factorio-headless";
          };

          treefmt.programs = {
            nixfmt.enable = true;
            stylua.enable = true;
          };

          # Factorio requires the zip and its top-level folder to be named <name>_<version>.
          packages.default = pkgs.runCommand release { nativeBuildInputs = [ pkgs.zip ]; } ''
            cp -r ${./mod} ${release}
            mkdir $out
            zip -r $out/${release}.zip ${release}
          '';

          devenv.shells.default = {
            containers = lib.mkForce { };

            packages = [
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
              description = "Load the mod on headless Factorio and run 600 ticks (--no-space-age for base only)";
              exec = ''
                set -euo pipefail
                dir="$(mktemp -d)"
                mkdir -p "$dir/mods"
                ln -s "$DEVENV_ROOT/mod" "$dir/mods/${info.name}"
                if [ "''${1:-}" = "--no-space-age" ]; then
                  cat > "$dir/mods/mod-list.json" <<'JSON'
                {"mods": [
                  {"name": "base", "enabled": true},
                  {"name": "${info.name}", "enabled": true},
                  {"name": "space-age", "enabled": false},
                  {"name": "quality", "enabled": false},
                  {"name": "elevated-rails", "enabled": false}
                ]}
                JSON
                fi
                printf '[path]\nread-data=%s\nwrite-data=%s\n' "${factorio}/share/factorio/data" "$dir" > "$dir/config.ini"
                run() { factorio --config "$dir/config.ini" --mod-directory "$dir/mods" "$@"; }
                run --check-unused-prototype-data --create "$dir/smoke.zip"
                run --benchmark "$dir/smoke.zip" --benchmark-ticks 600
                echo "Logs: $dir/factorio-current.log"
              '';
            };

            enterShell = ''
              echo "Capital & Markets dev shell: link-mod, smoke-test, treefmt"
            '';
          };
        };
    };
}
