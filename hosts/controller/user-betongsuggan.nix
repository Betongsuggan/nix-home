{ pkgs, inputs, ... }:

{
  home.stateVersion = "25.11";

  home.packages = with pkgs; [
    unstable.claude-code
  ];

  my.sops.enable = true;
  # `deck` for this account: the voice assistant's daily YouTube Music check
  # files its card with it (modules/deck/SPEC.md)
  my.deck.enable = true;
  #chromium.enable = true;
  #notifications.enable = true;

  #launcher = {
  #  enable = true;
  #  backend = "vicinae";
  #  vicinae = {
  #    extensions = with pkgs; [
  #      vicinae-wifi-commander
  #      vicinae-bluetooth
  #      vicinae-monitor
  #    ];
  #  };
  #};

  #windowManager = {
  #  enable = true;
  #  backend = "niri";
  #  composeKey = "ralt";
  #};

}
