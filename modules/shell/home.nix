{
  config,
  lib,
  ...
}:
with lib;

{
  imports = [
    ./bash
    ./fish
    ./nushell
  ];

  options.my.shell = {
    enable = mkEnableOption "Enable shell configuration";

    backend = mkOption {
      description = "Shell backend to use";
      type = types.enum [
        "bash"
        "fish"
        "nushell"
      ];
      default = "bash";
    };

    aliases = mkOption {
      description = "Shell aliases shared across all shells (hosts add their own; the defaults below are mkDefault per alias)";
      type = types.attrsOf types.str;
      default = { };
    };

    editor = mkOption {
      description = "Default editor";
      type = types.str;
      default = "nvim";
    };

    viMode = mkOption {
      description = "Enable vi mode in shells";
      type = types.bool;
      default = true;
    };

    extraPaths = mkOption {
      description = "Extra paths to add to PATH";
      type = types.listOf types.str;
      default = [ "${config.home.homeDirectory}/.cargo/bin" ];
    };

    # The interactive shell the terminals start (read-only); null means the
    # account's login shell, which stays bash on every host
    command = mkOption {
      type = types.nullOr types.str;
      internal = true;
      readOnly = true;
      description = "Interactive shell terminals start instead of the login shell, or null";
    };

    bash = {
      # Always on with the module: bash stays the login shell (it sources the
      # Home Manager session variables) and the script shell, whatever
      # `backend` the terminals run
      enable = mkOption {
        description = "Enable bash shell";
        type = types.bool;
        default = config.my.shell.enable;
      };

      extraInit = mkOption {
        description = "Extra bash initialization";
        type = types.lines;
        default = "";
      };
    };

    fish = {
      enable = mkOption {
        description = "Enable fish shell";
        type = types.bool;
        default = config.my.shell.enable && config.my.shell.backend == "fish";
      };

      enableNixIndex = mkOption {
        description = "Enable nix-index integration for fish";
        type = types.bool;
        default = true;
      };

      extraInit = mkOption {
        description = "Extra fish initialization";
        type = types.lines;
        default = "";
      };
    };

    nushell = {
      enable = mkOption {
        description = "Enable nushell";
        type = types.bool;
        default = config.my.shell.enable && config.my.shell.backend == "nushell";
      };

      showBanner = mkOption {
        description = "Show nushell banner";
        type = types.bool;
        default = false;
      };

      extraConfig = mkOption {
        description = "Extra nushell configuration";
        type = types.lines;
        default = "";
      };
    };
  };

  config = mkIf config.my.shell.enable {
    my.shell.aliases = mapAttrs (_: mkDefault) {
      ll = "ls -la --color=auto";
      ls = "ls --color=auto";
      gw = "./gradlew --no-daemon";
    };

    home.sessionPath = config.my.shell.extraPaths;

    my.shell.command =
      {
        bash = null;
        fish = getExe config.programs.fish.package;
        nushell = getExe config.programs.nushell.package;
      }
      .${config.my.shell.backend};

    # `z <part of a path>` jumps to the best match of the visited folders
    # (`zi` picks with fzf); in every enabled shell
    programs.zoxide.enable = true;
  };
}
