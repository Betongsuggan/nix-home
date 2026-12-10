{
  config,
  lib,
  pkgs,
  ...
}:
with lib;

let
  cfg = config.my.terminal;
  ksb = pkgs.vimPlugins.kitty-scrollback-nvim;
  # Neovim 0.12 marks shell prompts from OSC 133 sequences in terminal
  # buffers (runtime defaults.lua), and its extmark can land past the end of
  # the buffer kitty-scrollback.nvim is still filling: an error flashed
  # before every scrollback. The pager needs no prompt marks (kitty finds
  # the last command's output itself), so it runs without that handler
  # The pager also runs the user's Neovim config, whose number, sign and fold
  # columns made its window narrower than the kitty window: every full-width
  # line of the captured screen wrapped onto a second, blank-looking row.
  # Its terminal buffer gets the full width and no wrapping
  pagerInit = pkgs.writeText "kitty-scrollback-init.lua" ''
    vim.api.nvim_clear_autocmds({ group = "nvim.terminal", event = "TermRequest" })
    vim.api.nvim_create_autocmd({ "TermOpen", "BufWinEnter" }, {
      callback = function()
        if vim.bo.buftype ~= "terminal" then
          return
        end
        local wo = vim.wo
        wo.number, wo.relativenumber, wo.wrap = false, false, false
        wo.signcolumn, wo.foldcolumn, wo.statuscolumn = "no", "0", ""
      end,
    })
  '';
  # Everything after --nvim-args goes to Neovim; the kitten takes its own
  # --config from anywhere in the arguments, so the maps can still add one
  kitten = "kitten ${ksb}/python/kitty_scrollback_nvim.py --nvim-args -S ${pagerInit}";
in
{
  config = mkIf cfg.kitty.enable {
    # Colors, font and opacity are applied by stylix from config.my.theming.*
    stylix.targets.kitty.enable = cfg.colors.useTheme;
    stylix.fonts.sizes.terminal = cfg.font.size;
    stylix.opacity.terminal = cfg.opacity;

    programs.kitty = {
      enable = true;

      settings = mkMerge [
        {
          # Highlighting text is the copy: clipboard and primary. See
          # "Clipboard" in SPEC.md.
          copy_on_select = "clipboard";
          scrollback_lines = 10000;
          window_padding_width = 4;
          confirm_os_window_close = 0;
          enable_audio_bell = false;
          update_check_interval = 0;
          # kitty-scrollback.nvim talks to kitty over its remote-control
          # socket; socket-only keeps escape sequences from other programs
          # out, and the socket lives in the user's runtime dir
          allow_remote_control = "socket-only";
          listen_on = "unix:\${XDG_RUNTIME_DIR}/kitty";
        }
        # The interactive shell (my.shell.backend), when it isn't the login shell
        (mkIf (config.my.shell.enable && config.my.shell.command != null) {
          shell = config.my.shell.command;
        })
        # An explicit family wins over stylix's
        (mkIf (cfg.font.family != null) { font_family = mkForce cfg.font.family; })
        cfg.kitty.extraSettings
      ];

      # Keyboard selection in place: the scrollback (or the last command's
      # output) opens in Neovim as an overlay on this very window; vim
      # motions, visual mode, `y` to the clipboard, `q` back to the shell
      actionAliases.kitty_scrollback_nvim = kitten;
      keybindings = {
        "ctrl+shift+space" = "kitty_scrollback_nvim";
        "ctrl+shift+h" = "kitty_scrollback_nvim";
        "ctrl+shift+g" = "kitty_scrollback_nvim --config ksb_builtin_last_cmd_output";
        # URL hints, on the same chord as foot's
        "ctrl+shift+o" = "open_url_with_hints";
      };
      mouseBindings."ctrl+shift+right press ungrabbed" =
        "combine : mouse_select_command_output : kitty_scrollback_nvim --config ksb_builtin_last_visited_cmd_output";
    };
  };
}
