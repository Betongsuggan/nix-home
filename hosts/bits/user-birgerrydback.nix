{
  config,
  pkgs,
  inputs,
  ...
}:

{
  home.stateVersion = "24.05";

  # Toolchains and cloud tools come from each repo's dev shell (`use flake`
  # in .envrc, cached by nix-direnv); globally only gh and the AI tools.
  # The editor keeps its Go and TypeScript language servers, which would
  # otherwise follow the (now off) toolchain flags
  my.development = {
    enable = true;
    infra.enable = false;
  };
  my.editor.languages = {
    go = true;
    typescript = true;
  };
  my.direnv.enable = true;
  # Firefox handles DRM streaming here; skip the second (Widevine) Chromium build
  my.chromium.widevine = false;
  my.firefox.enable = true;
  my.media.enable = true;
  # Steam-focused: Proton-GE in Steam's compat list, MangoHud only for games
  # launched with `mangohud`, no store launchers/Wine prefix managers, no
  # emulators. Raise the platform profile per game with `gamemoderun
  # %command%` (my.power-management.platformProfiles.gaming in system.nix).
  my.games = {
    enable = true;
    protonGE.enable = true;
    tools.enable = false;
    mangohud.sessionWide = false;
    # Frame generation for the games listed in lsfg.profiles (none yet)
    lsfg.enable = true;
  };
  # Battle.net, the Moonlight client and 3D printing/CAD stay off on this
  # machine for now; each is one block to bring back (see git history of
  # this file before the Framework move)
  my.file-manager.networkShares.enable = true;

  my.notifications = {
    enable = true;
    backend = "swaync";
    osd.enable = true;
  };
  my.network-monitor.enable = true;
  # Mod+Shift+R records a voice note into Nextcloud Notes and the Deck Inbox
  my.voice-notes.enable = true;
  # PrusaSlicer for the CORE One, OpenSCAD and FreeCAD for modelling
  my.printing-3d = {
    enable = true;
    cad.enable = true;
  };
  my.terminal.backend = "kitty";
  # Swipe in from the right edge of the screen: notification panel
  my.window-manager.hyprland.touchscreen.enable = true;
  my.shell.backend = "nushell";

  my.controls = {
    enable = true;
    brightness.backend = "brightnessctl";
    # Ambient light sensor (hardware.sensor.iio, nixos-hardware) drives the
    # panel and the keyboard backlight; brightness keys teach it
    brightness.auto = {
      enable = true;
      backlight = "intel_backlight";
      keyboard = "chromeos::kbd_backlight";
    };
  };

  my.theming.scheme = "kanagawa";
  my.window-manager = {
    composeKey = "ralt";
    # 2880x1920 panel at an integer 2: 1440x960 logical, crisp in XWayland
    # apps too (no fractional rescaling). Mode stays the highest one
    monitors.eDP-1.scale = 2;
    # No autostart: Chromium and Slack are both Electron apps that cost ~1-1.5 W
    # idle and were the top CPU consumers at every login. Launch them from the
    # Vicinae launcher when they're actually wanted.
  };

  my.sops.enable = true;

  # Project tracker: `deck` talks to Nextcloud Deck on controller as the
  # `birger` Nextcloud account (app password from the vault). See modules/deck/SPEC.md
  my.deck.enable = true;

  # `household`: add a person to the home (lib/household.json; modules/household)
  my.household.enable = true;

  # The Claude Code sessions as part of the desktop: Mod+I inbox, window
  # titles and border colours per state, `agents new` (modules/agents)
  my.agents = {
    enable = true;
    projects = {
      nix-home = {
        path = "${config.home.homeDirectory}/nix-home";
        deckBoard = "nix-home";
      };
      # Tracked outside Deck
      cloud.path = "${config.home.homeDirectory}/Development/cloud";
      web.path = "${config.home.homeDirectory}/Development/web";
    };
  };

  # One door to a model (modules/ai): the home AI server for the laptop's own
  # tooling, Claude for whatever comes out of a work checkout
  my.ai = {
    enable = true;
    workPaths = [ "${config.home.homeDirectory}/Development" ];
    # New journal errors become cards on the nix-home board
    journalReview = {
      enable = true;
      board = "nix-home";
      stack = "To do";
    };
    # The Framework speaker tuning (my.audio.speakerTuning, system side)
    actions.speaker_voicing = {
      description = "Change how the laptop speakers sound (the speaker tuning's voicing), or turn the tuning off";
      command = [
        "speaker-tuning"
        "{voicing}"
      ];
      parameters.voicing.enum = [
        "balanced"
        "detailed"
        "warm"
        "off"
      ];
    };
  };

  #sops-secrets = {
  #  enable = true;
  #  secretsFile = "${inputs.nix-vault}/secrets/bits.yaml";
  #};

  #secrets = {
  #  enable = true;
  #  keyProviders = [
  #    {
  #      name = "tavily_key_provider";
  #      path = "$HOME/.config/tavily/key_provider.sh";
  #      envVarName = "TAVILY_API_KEY";
  #    }
  #    {
  #      name = "localstack_key_provider";
  #      path = "$HOME/.config/localstack/key_provider.sh";
  #      envVarName = "LOCALSTACK_AUTH_TOKEN";
  #    }
  #  ];
  #};

  # Work project shortcuts
  my.shell.aliases = {
    cloud = "cd ~/Development/cloud";
    dashboard = "cd ~/Development/web/apps/dashboard";
    nocode = "cd ~/Development/web/apps/nocode";
    demo = "cd ~/Development/web/apps/nocode-demo";
  };

  # GitHub identities; fleet Host blocks come from the ssh module
  programs.ssh.settings = {
    "github.com-betongsuggan" = {
      HostName = "github.com";
      User = "git";
      IdentityFile = "${config.home.homeDirectory}/.ssh/id_rsa";
    };
    "github.com" = {
      HostName = "github.com";
      User = "git";
      IdentityFile = "${config.home.homeDirectory}/.ssh/bits";
    };
  };

}
