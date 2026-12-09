{
  config,
  lib,
  pkgs,
  ...
}:
with lib;

let
  cfg = config.my.terminal;
  foot = config.programs.foot.package;

  # Keyboard selection: foot has no vi mode, so the scrollback (or the last
  # command's output) is piped into a read-only Neovim in a new window, where
  # every motion, search and `y` works; `y` reaches the system clipboard
  # (the editor's unnamedplus) and `q` closes it
  scrollbackPager = pkgs.writeShellApplication {
    name = "foot-scrollback";
    runtimeInputs = [ foot ];
    text = ''
      file="$(mktemp --tmpdir foot-scrollback.XXXXXX)"
      trap 'rm -f "$file"' EXIT
      cat > "$file"
      # footclient waits for the window to close, then the trap cleans up
      footclient --app-id=foot-scrollback --title="''${1:-scrollback}" \
        nvim -R -n "+setlocal nomodified buftype=nofile" "+nnoremap <buffer> q <cmd>qa!<cr>" "+normal G" "$file"
    '';
  };

in
{
  config = mkIf cfg.foot.enable {
    # Colors, font and opacity are applied by stylix from config.my.theming.*
    stylix.targets.foot.enable = cfg.colors.useTheme;
    stylix.fonts.sizes.terminal = cfg.font.size;
    stylix.opacity.terminal = cfg.opacity;

    programs.foot = {
      enable = true;
      settings = mkMerge [
        {
          main = {
            # Highlighting text is the copy: clipboard and primary. See
            # "Clipboard" in SPEC.md.
            selection-target = "both";
            pad = "6x4";
          };
          scrollback.lines = 10000;
          mouse.hide-when-typing = "yes";
          key-bindings = {
            # Alacritty's vi-mode chord opens the scrollback in Neovim
            pipe-scrollback = "[${getExe scrollbackPager} scrollback] Control+Shift+space";
            # Needs prompt marks (OSC 133), which nushell and fish emit
            pipe-command-output = "[${getExe scrollbackPager} output] Control+Shift+g";
          };
        }
        # An explicit family wins over stylix's
        (mkIf (cfg.font.family != null) {
          main.font = mkForce "${cfg.font.family}:size=${toString cfg.font.size}";
        })
        # The interactive shell (my.shell.backend), when it isn't the login shell
        (mkIf (config.my.shell.enable && config.my.shell.command != null) {
          main.shell = config.my.shell.command;
        })
        cfg.foot.extraSettings
      ];
    };

    # footclient talks to one foot server per session, started by its socket
    # on the first window instead of at login (foot's own units; the Home
    # Manager `server` option starts it with the session)
    systemd.user.sockets.foot-server = {
      Unit = {
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };
      Socket.ListenStream = "%t/foot.sock";
      Install.WantedBy = [ "graphical-session.target" ];
    };
    systemd.user.services.foot-server = {
      Unit = {
        Description = "Foot terminal server mode";
        Documentation = "man:foot(1)";
        Requires = [ "foot-server.socket" ];
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };
      Service = {
        ExecStart = "${foot}/bin/foot --server=3";
        UnsetEnvironment = [
          "LISTEN_PID"
          "LISTEN_FDS"
          "LISTEN_FDNAMES"
        ];
        NonBlocking = true;
      };
    };
  };
}
