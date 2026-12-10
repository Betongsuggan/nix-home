# Password Manager

The Bitwarden desktop app, set up so the fingerprint (or the password) unlocks the vault. Through the app it also unlocks the Firefox and Chromium extensions, which those modules already install. Linux browsers have no fingerprint authenticator of their own, so this is the way to get biometric unlock in a browser.

## Usage

On by default for admins (`my.common.admins`) with the desktop profile.

```nix
my.password-manager.enable = true;   # any other user
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | admin with `my.profiles.desktop` | Install `bitwarden-desktop` |

## Behaviour

- Home Manager half: installs `bitwarden-desktop` and starts it with the session, hidden (`my.window-manager.autostartApps.bitwarden.hidden`; on Hyprland Mod+Ctrl+B shows it). The extensions' biometric unlock only works while the app runs, and with no tray, closing the window quits it. After each start it still needs the master password once before system unlock works (Bitwarden keeps that key in memory only). Use **Lock**, not Log out: logging out also drops the system-unlock setting.
- NixOS half: when any user has it on, installs Bitwarden's polkit action `com.bitwarden.Bitwarden.unlock` system-wide (only the policy file, taken from the package). Polkit reads actions only from the system profile, so the app can't register it itself on NixOS.
- NixOS half: also turns on gnome-keyring as the session's Secret Service (`services.gnome.gnome-keyring`). The app keeps the key for system unlock there and hides **Unlock with system authentication** (only PIN is offered) when no Secret Service answers on D-Bus. The `login` PAM service unlocks the keyring when the login password is typed; after a fingerprint login it stays locked until the first use asks for its password (a gcr prompt). gcr's SSH agent, which comes with it on NixOS, stays off: `modules/ssh` runs the ssh-agent.
- The prompt comes from the session's polkit agent (`modules/window-manager`). The polkit-1 PAM service takes the fingerprint or the password (`modules/fingerprint`).

## Setup (once, per user)

1. Open Bitwarden, choose the self-hosted server `https://vault.rydback.net` and log in. The first time the app touches the keyring, gnome-keyring asks for a password for a new "login" keyring: use the login password, so a password login unlocks it. Then go to Settings → Security → **Unlock with system authentication** (it asks polkit once), and Settings → **Allow browser integration**. The app writes the browsers' native-messaging manifests itself, and rewrites them on every start, so they follow app updates.
2. In each browser's Bitwarden extension: Settings → Account security → **Unlock with biometrics**. The desktop app must be running and asks for confirmation the first time.
3. After a restart the vault needs the master password once before system unlock works again (Bitwarden's rule).
