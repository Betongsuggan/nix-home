{
  config,
  lib,
  ...
}:
with lib;

let
  cfg = config.my.shell;
in
{
  config = mkIf cfg.nushell.enable {
    programs.nushell = {
      enable = true;

      # Assigned one by one to $env.config, so the integrations' own
      # settings (carapace's completer, hooks) are kept
      settings = {
        show_banner = cfg.nushell.showBanner;
        edit_mode = if cfg.viMode then "vi" else "emacs";
        buffer_editor = cfg.editor;
        cursor_shape = {
          vi_insert = "line";
          vi_normal = "block";
        };
        history = {
          file_format = "sqlite";
          max_size = 100000;
          isolation = false;
        };
        completions = {
          algorithm = "fuzzy";
          case_sensitive = false;
        };
        # Prompt marks (OSC 133): foot's Ctrl+Shift+G pipes the last output
        shell_integration.osc133 = true;
      };

      extraConfig = cfg.nushell.extraConfig;

      environmentVariables = {
        EDITOR = cfg.editor;
        DIRENV_LOG_FORMAT = "";
      };

      # The shared aliases are written for POSIX ls; nushell's own ls
      # returns a table and has no --color
      shellAliases = removeAttrs cfg.aliases [ "ls" ] // {
        ll = "ls -la";
      };
    };

    # Completions for external commands (git, nix, docker, ...), from the
    # tools' own specs, inside nushell's completion menu
    programs.carapace = {
      enable = true;
      enableBashIntegration = false;
      enableFishIntegration = false;
      enableNushellIntegration = true;
    };
  };
}
