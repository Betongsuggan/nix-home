{
  config,
  lib,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.atuin;
in
{
  options.my.atuin = {
    enable = mkEnableOption "atuin shell history (search with Ctrl+R / Up, synced through the fleet's server)";

    sync = mkOption {
      type = types.bool;
      default = true;
      description = "Sync with the fleet's server (after a one-time `atuin login`).";
    };
  };

  config = mkIf cfg.enable {
    # Replaces the shells' own Ctrl+R and Up-arrow search; the integrations
    # follow the shells that are enabled (bash, fish, nushell)
    programs.atuin = {
      enable = true;
      settings = {
        auto_sync = cfg.sync;
        sync_address = inputs.self.lib.atuin.url;
        sync_frequency = "10m";
        sync.records = true;
        update_check = false;
        search_mode = "fuzzy";
        # Up arrow: this session's history first; Ctrl+R: every host's
        filter_mode_shell_up_key_binding = "session";
        filter_mode = "global";
        style = "compact";
        inline_height = 20;
        # Matches the shells' vi mode; Esc switches to normal mode
        keymap_mode = if config.my.shell.viMode then "vim-insert" else "emacs";
        enter_accept = false;
        # Commands that never belong in a synced history
        secrets_filter = true;
        history_filter = [
          "^export .*(TOKEN|SECRET|PASSWORD|KEY)="
        ];
      };
    };
  };
}
