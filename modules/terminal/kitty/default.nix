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
  c = config.lib.stylix.colors.withHashtag;
  # Run by the pager Neovim (`-S`, before the plugin starts; it also loads the
  # user's own Neovim config):
  # - Neovim 0.12 marks shell prompts from OSC 133 sequences in terminal
  #   buffers, and its extmark can land past the end of the buffer the plugin
  #   is still filling: an error flashed before every scrollback. Prompt
  #   marks aren't needed here (kitty finds the last output itself)
  # - the user's config turns line numbers, sign column and wrapping back on
  #   after the plugin has turned them off, so every full-width line of the
  #   captured screen wrapped onto a blank-looking second row. The plugin's
  #   global config (index 1) has an after_ready callback, which runs last
  # - the mode is spelled out in a winbar (normal: what this is and how to
  #   start selecting; visual: coloured, how to copy), and the selection is
  #   drawn reversed instead of the plugin's faint "darken"
  pagerInit = pkgs.writeText "kitty-scrollback-init.lua" ''
    vim.api.nvim_clear_autocmds({ group = "nvim.terminal", event = "TermRequest" })
    vim.opt.runtimepath:append("${ksb}")

    vim.api.nvim_set_hl(0, "KsbModeNormal", { fg = "${c.base05}", bg = "${c.base02}" })
    vim.api.nvim_set_hl(0, "KsbModeVisual", { fg = "${c.base00}", bg = "${c.base0E}", bold = true })

    local function is_pager()
      return vim.bo.filetype == "kitty-scrollback"
    end

    local function full_width()
      local wo = vim.wo
      wo.number, wo.relativenumber, wo.wrap = false, false, false
      wo.signcolumn, wo.foldcolumn, wo.statuscolumn = "no", "0", ""
    end

    local function winbar()
      if vim.api.nvim_get_mode().mode:match("^[vV\22]") then
        vim.wo.winbar = "%#KsbModeVisual#  VISUAL   y copy to clipboard   Esc cancel %="
      else
        vim.wo.winbar = "%#KsbModeNormal#  SCROLLBACK   v / V / Ctrl+V select   / search   q back to the shell %="
      end
    end

    require("kitty-scrollback").setup({
      {
        visual_selection_highlight_mode = "reverse",
        callbacks = {
          after_ready = function()
            full_width()
            winbar()
          end,
        },
      },
    })

    vim.api.nvim_create_autocmd("ModeChanged", {
      callback = function()
        if is_pager() then
          winbar()
        end
      end,
    })
    vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
      callback = function()
        if is_pager() then
          full_width()
        end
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
          # A floating window asks for its own size: with the last size
          # remembered (a tile, usually the whole screen) Hyprland maximized
          # every float and ignored its size rule
          remember_window_size = "no";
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
