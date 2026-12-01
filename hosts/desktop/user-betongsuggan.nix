{ pkgs, inputs, ... }:
{
  imports = [ ./session.nix ];

  home.stateVersion = "25.05";

  my.games.enable = true;
  my.localsend.enable = true;
  my.printing-3d.enable = true;

  my.emulation-client = {
    enable = true;
    server.address = inputs.self.lib.tailnet.fqdn "controller";
  };

  my.development = {
    enable = true;
    # No work cloud tooling here (LocalStack, AWS CLI/CDK, Terraform)
    infra.enable = false;
    python.enable = true;
    node.enable = true;
    go.enable = true;
  };

  my.notifications.enable = true;
  my.network-monitor.enable = true;

  # Enable PS5 controller support with MangoHud toggle
  my.controller = {
    enable = true;
    type = "ps5";
    mangohudToggle = {
      enable = true;
      buttons = [
        "square"
        "triangle"
      ]; # Press Square or Triangle to toggle
      autoStart = true;
    };
  };

  # Monitors and workspace placement: session.nix
  my.window-manager = {
    autostartApps = {
      chromium = {
        command = "chromium";
        workspace = 1;
      };
    };
  };
  my.secrets = {
    enable = true;
    keyProviders = [
      {
        name = "anthropic_key_provider";
        path = "$HOME/.config/anthropic/key_provider.sh";
        envVarName = "ANTHROPIC_API_KEY";
      }
    ];
  };

  my.sops.enable = true;

  # Project tracker: `deck` talks to Nextcloud Deck on controller as the
  # `birger` Nextcloud account (app password from the vault). See modules/deck/SPEC.md
  my.deck.enable = true;
}
