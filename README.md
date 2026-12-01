# Capital & Markets

[![CI](https://github.com/Buttars/capital-markets/actions/workflows/ci.yml/badge.svg)](https://github.com/Buttars/capital-markets/actions/workflows/ci.yml)

A Factorio 2.1 mod (base game and Space Age) that replaces research with an economy: sell goods for credits and buy knowledge, recipes and resources. See [`docs/`](docs/) for the design doc, implementation spec and handoff brief.

## Development

Requires Nix with flakes. `direnv allow` (or `nix develop --no-pure-eval`) enters the devenv shell.

| Command | What it does |
| --- | --- |
| `link-mod` | Symlinks `mod/` into `~/.factorio/mods` (override with `FACTORIO_MODS`) |
| `smoke-test [--no-space-age]` | Runs the mod and any test mods in `tests/` on headless Factorio |
| `nix fmt` | Formats Lua, Nix and shell files |
| `nix build` | Builds `result/capital-markets_<version>.zip` |
| `nix flake check` | Runs lint and both headless variants in the Nix sandbox |

CI runs the same headless test through the minimal `ci` shell: `nix develop .#ci --command cm-headless [--no-space-age] .`

## Tests

Test mods live in `tests/<name>/` and load alongside the mod. They report by logging lines starting with `CM-TEST PASS`, `CM-TEST FAIL`, and a final `CM-TEST DONE`; the run fails on any script error, any `FAIL`, or a missing `DONE`.
