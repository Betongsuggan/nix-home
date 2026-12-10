# Direnv

Enables direnv for automatic per-directory environment management with nix-direnv integration for cached Nix shells.

## Usage

```nix
my.direnv.enable = true;
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable direnv for per-directory environment management |

## Notes

- Enables `nix-direnv` for better Nix integration with environment caching.
- Hides environment diffs in shell output (`hide_env_diff = true`).
- Suppresses direnv log output by setting `DIRENV_LOG_FORMAT` to empty.
- **nushell**: Home Manager's direnv integration for nushell is off; this module installs the same `pre_prompt` hook with one change. nushell's `$env` is case-insensitive, and every Nix dev shell exports a lowercase `shell` (the build's bash, without readline) next to the user's `SHELL`. Loaded as is it replaced `SHELL`, so programs started in the directory, Neovim's `:terminal` among them, ran that bash (no vi mode, completion errors, literal `\[ \]` in the prompt), and leaving the directory unset `SHELL`. The hook skips any direnv variable whose name differs only in case from one already set. bash and fish keep such names apart and use Home Manager's hooks unchanged.
