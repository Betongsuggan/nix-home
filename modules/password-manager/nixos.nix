{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

{
  # Bitwarden's "unlock with system authentication" asks polkit for its
  # action, and polkit only reads actions from the system profile: install
  # the policy (not the app) system-wide
  config = mkIf (inputs.self.lib.anyHomeUser config (u: u.my.password-manager.enable)) {
    # The app only offers that unlock when a Secret Service is running (it
    # keeps the protected key there). gnome-keyring is D-Bus activated, its
    # prompts come from gcr, and the login PAM service unlocks it when the
    # login password is typed (a fingerprint login leaves it locked until
    # the first use asks for the password)
    services.gnome.gnome-keyring.enable = true;
    # Only the Secret Service: it would also turn on gcr's SSH agent, next
    # to the ssh-agent that modules/ssh runs and points SSH_AUTH_SOCK at
    services.gnome.gcr-ssh-agent.enable = false;

    environment.systemPackages = [
      (pkgs.runCommand "bitwarden-polkit-policy" { } ''
        install -Dm444 -t $out/share/polkit-1/actions \
          ${pkgs.bitwarden-desktop}/share/polkit-1/actions/com.bitwarden.Bitwarden.policy
      '')
    ];
  };
}
