{ config, lib, ... }:
with lib;

let
  direnv = getExe config.programs.direnv.package;
in
{
  options.my.direnv = {
    enable = mkEnableOption "Enable direnv for per-directory environment management";
  };

  config = mkIf config.my.direnv.enable {
    programs.direnv = {
      enable = true;
      nix-direnv.enable = true; # Better nix integration with caching
      config.global.hide_env_diff = true;
      # Replaced by the hook below
      enableNushellIntegration = false;
    };

    programs.bash.sessionVariables = {
      DIRENV_LOG_FORMAT = ""; # Suppress direnv log output
    };

    # Home Manager's nushell hook, except for one thing: nushell's $env is
    # case-insensitive, and a Nix dev shell exports a lowercase `shell` (the
    # build's bash, no readline) next to the user's SHELL. Loaded as is it
    # replaced SHELL, so Neovim's :terminal started that bash (no vi mode,
    # literal \[ \] in the prompt), and leaving the directory unset SHELL.
    # Variables whose name only differs in case from one already set are
    # skipped; bash keeps them apart, nushell can't.
    programs.nushell.extraConfig = mkIf config.programs.nushell.enable (mkAfter ''
      $env.config.hooks.pre_prompt = (
        $env.config.hooks.pre_prompt? | default [] | append {||
          let changes = (^${direnv} export json | from json --strict | default {})
          let current = ($env | columns)
          let clashing = ($changes | columns | where {|k|
            $k not-in $current and ($k | str downcase) in ($current | each {|c| $c | str downcase })
          })
          $changes
          | reject ...$clashing
          | items {|key, value|
              let value = do (
                {
                  "PATH": {
                    from_string: {|s| $s | split row (char esep) | path expand --no-symlink }
                    to_string: {|v| $v | path expand --no-symlink | str join (char esep) }
                  }
                }
                | merge ($env.ENV_CONVERSIONS? | default {})
                | get ([[value, optional, insensitive]; [$key, true, true] [from_string, true, false]] | into cell-path)
                | if ($in | is-empty) { {|x| $x} } else { $in }
              ) $value
              return [ $key $value ]
            }
          | into record
          | load-env
        }
      )
    '');
  };
}
