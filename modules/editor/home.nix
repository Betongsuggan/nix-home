# The editor: the nvim flake input (nixvim), built for this user's languages
# and colors.
{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.editor;
  dev = config.my.development;
  host = osConfig.my.common.host;
  flake = ''(builtins.getFlake "${cfg.flakePath}")'';
  schemes = import ../theming/schemes.nix;
in
{
  options.my.editor = {
    enable = lib.mkEnableOption "the nvim editor" // {
      default = config.my.shell.enable;
      defaultText = lib.literalExpression "config.my.shell.enable";
    };

    # A language brings its language server, formatter, tests and debugger
    languages =
      let
        language =
          name: default: defaultText:
          lib.mkOption {
            type = lib.types.bool;
            inherit default;
            defaultText = lib.literalMD defaultText;
            description = "${name} support in the editor";
          };
        developing =
          name: flag: language name dev.${flag}.enable "whether `my.development.${flag}` is enabled";
      in
      {
        # The admin accounts (lib.accounts) are the ones that edit this repo
        nix =
          language "Nix" (builtins.elem config.home.username osConfig.my.common.admins)
            "whether the user is an admin (`my.common.admins`)";
        go = developing "Go" "go";
        rust = developing "Rust" "rust";
        typescript = developing "TypeScript" "node";
        kotlin = developing "Kotlin" "kotlin";
      };

    flakePath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "${config.home.homeDirectory}/nix-home";
      defaultText = lib.literalExpression ''"''${config.home.homeDirectory}/nix-home"'';
      description = ''
        Checkout of this flake. nixd reads this host's NixOS and Home Manager
        options from it for completion and documentation; null turns that off.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      (pkgs.nvim-config.extend {
        # nixvim's man pages for its own options were half of the editor's
        # evaluation (8 s -> 4 s on bits), on every rebuild
        enableMan = false;
        languages = lib.recursiveUpdate (lib.mapAttrs (_: enable: { inherit enable; }) cfg.languages) {
          nix.nixd.options = lib.optionalAttrs (cfg.languages.nix && cfg.flakePath != null) {
            nixos = "${flake}.nixosConfigurations.${host}.options";
            home-manager = "${flake}.nixosConfigurations.${host}.options.home-manager.users.type.getSubOptions [ ]";
          };
        };
        # The desktop's color scheme, as its Neovim colorscheme plugin
        theme.colorscheme = lib.mkIf config.my.theming.enable schemes.${config.my.theming.scheme}.editor;
        # The terminal float runs the shell the terminals run, not $SHELL (the
        # login bash); `shell` itself stays POSIX for :! and system()
        plugins.snacks.settings.terminal.shell = lib.mkIf (config.my.shell.command != null) config.my.shell.command;
        # Same for a bare :terminal (or :te, :term, ...), rewritten as the
        # command line is accepted; `:terminal cmd` still runs cmd through
        # `shell`. (An abbreviation can't tell Enter from a space: both reach
        # it as Ctrl-].)
        extraConfigLua = lib.mkIf (config.my.shell.command != null) ''
          vim.api.nvim_create_autocmd("CmdlineLeave", {
            pattern = ":",
            desc = "Bare :terminal starts the interactive shell",
            callback = function()
              local word = vim.fn.getcmdline():match("^%s*(te%a*)%s*$")
              if not vim.v.event.abort and word and ("terminal"):sub(1, #word) == word then
                vim.fn.setcmdline("terminal " .. ${builtins.toJSON config.my.shell.command})
              end
            end,
          })
        '';
        # <leader>am names the Claude Code session, which is what the window
        # title, the Mod+I inbox and the notifications show (modules/agents):
        # /rename typed into the running session, or a new one started named.
        # Enter goes separately, so the burst isn't taken for a paste
        extraConfigLuaPost = ''
          vim.keymap.set("n", "<leader>am", function()
            vim.ui.input({ prompt = "Claude session name: " }, function(name)
              name = name and vim.trim(name):gsub("%s+", "-") or ""
              if name == "" then
                return
              end
              local buf = require("claudecode.terminal").get_active_terminal_bufnr()
              local job = buf and vim.b[buf].terminal_job_id
              if job then
                vim.fn.chansend(job, "/rename " .. name)
                vim.defer_fn(function()
                  vim.fn.chansend(job, "\r")
                end, 150)
              else
                vim.cmd("ClaudeCode --name " .. vim.fn.fnameescape(name))
              end
            end)
          end, { desc = "Name the Claude session" })
        '';
      })
    ];
  };
}
