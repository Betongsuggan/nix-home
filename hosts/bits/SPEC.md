# Bits

Work laptop for Birger Rydback at Bits: a **Framework Laptop 13 Pro** (Intel Core Ultra X9, Panther Lake, Arc B390 integrated graphics on the `xe` driver, 32 GB RAM) running NixOS with the Hyprland Wayland compositor (scrolling layout mimicking niri), configured for software development and daily office use. It replaced an AMD laptop (Rembrandt + RX 6500M) under the same host name and identity; that machine's history is in git before the Framework move.

## Key Features

- Hyprland compositor using the built-in scrolling layout configured to mimic niri's scrollable tiling (see `modules/window-manager/SPEC.md` for the niri-equivalent keybinds), with Vicinae launcher (wifi and bluetooth extensions; monitors through monitormenu)
- Development tooling: toolchains (Go, Node, Python, Kotlin) and cloud tools (LocalStack, AWS CLI/CDK, Terraform) come from each repository's own dev shell (`flake.nix` + `.envrc` with `use flake`, cached by nix-direnv; `~/Development/cloud` has one), not from the system: `my.development` keeps only gh, Claude Code and opencode (`infra.enable = false`, no language flags). The editor keeps its Go and TypeScript language servers (`my.editor.languages`); Kotlin is gone from the editor. Plus direnv, git and the SSH agent
- Firefox browser (home-manager managed, `my.firefox.enable`) with Slack
- Alacritty terminal with Bash shell and Starship prompt
- Disk: disko (`disko.nix`) on the internal NVMe: 1 GiB ESP, then one LUKS2 container (discard on; unlocked by TPM2 + PIN, the passphrase is the recovery key) holding LVM with a 34 GiB swap LV (hibernation target, RAM + 2 GiB) and the ext4 root. zswap (zstd, 20 % of RAM) is the compressed cache in front of the swap LV; the laptop profile's zram is off here, so pages aren't compressed twice
- Fingerprint reader (Framework's Goodix sensor, libfprint's built-in driver: `driver = "generic"`; confirm the USB id on the machine): fingerprint or password at the same prompt for login, sudo and polkit; hyprlock reads it natively
- `my.profiles.laptop` (implies workstation): touchpad, backlight, TLP power management, battery notifications, audio, bluetooth, printing, firmware updates
- Battery monitoring and power management (TLP and thermald for Intel, `cpuVendor`/`gpuVendor = "intel"`, see `modules/power-management/SPEC.md`); fan curve from `fw-fanctrl`
- Tuned for a light login: nothing autostarts, Docker (rootless and rootful), CUPS, sshd and fwupd start on demand, and Hyprland drops blur/shadows on battery. Idle draw to be measured on the Framework (`powertop`); on the old laptop the display dominated everything else
- Docker for containerized development — rootless only at boot; the rootful daemon is socket-activated (see `modules/docker/SPEC.md`)
- Offline media for travel: `media` (mpv + yt-dlp) for DRM-free sources. **Waydroid is currently disabled** (see below); when it was on it provided Netflix's Android app for offline downloads — SD only, with Disney+/HBO Max hard-blocked (see `modules/waydroid/SPEC.md`)
- Bluetooth and printer support; the laptop profile drops `cups-browsed` so `cupsd` stays socket-activated instead of running from boot
- Taildrop (`my.taildrop`, on by default for the admin user): Mod+Shift+S sends the clipboard to any tailnet device, phones included; received files land in `~/Downloads/taildrop` and received clipboards go straight to the clipboard. The admin user is the host's tailscale operator
- Project tracker CLI (`my.deck`, Nextcloud user `birger`): `deck` reads and updates the Nextcloud Deck boards on controller; the app password comes from the vault (`common.yaml` → `/run/secrets/deck-token-birgerrydback`). Claude Code uses it through `.claude/skills/deck`. See `modules/deck/SPEC.md`
- SMB network share browsing in Thunar (GVFS + Avahi/mDNS discovery)
- Not on this machine for now (dropped for lightness, each one block to bring back): gaming (Steam, Battle.net), the Moonlight client, 3D printing/CAD (FreeCAD, PrusaSlicer, OpenSCAD), emulation, Syncthing, LocalSend
- Colemak keyboard layout
- Theming with the kanagawa scheme (`my.theming.scheme`: stylix apps, the editor's kanagawa.nvim, waybar/Hyprland colors) and Banana cursor
- Editor: nvim (`modules/editor`) with Nix, Go, Kotlin and TypeScript support
- sops-nix integration: SSH keys delivered from the external `nix-vault` flake input; OpenSSH and pcscd auto-enabled by `my.sops`
- SSH client config generated from the registry (`modules/ssh`): `ssh controller` / `ssh desktop` connect as `betongsuggan` with the `bits` key, without YubiKey touch; the GitHub hosts are declared in the user file
- `betongsuggan@controller`'s SSH key is authorized on `birgerrydback` so the controller host can SSH back into bits (`sshFrom` on this account in `lib/default.nix`); the same registry entries generate the `Host controller` / `Host desktop` client blocks
- Firewall with ports open for the dev server (8080) and 3010. No LocalSend (dropped 2026-10-31; Taildrop covers file sharing)
- `/etc/hosts` maps `bits.execute-api.localhost.localstack.cloud` to localhost for LocalStack API Gateway development

## Notes

- Hardware: Intel Core Ultra X9 (Panther Lake) with microcode updates; graphics on the `xe` kernel driver (`my.graphics.intel.generation = "xe"`, early KMS loads `xe`), VA-API through iHD
- Framework's NixOS module: `nixos-hardware.nixosModules.framework-intel-core-ultra-series3` (Framework's NixOS guide asks for it). It adds the community EC kernel module (`cros_ec`, `framework-laptop-kmod`) and `framework-tool`/`ectool` (charge limit, LEDs, firmware versions), the ambient light sensor (`hardware.sensor.iio`), `nvme.noacpi=1`, the Ethernet expansion card autosuspend rule and `acpilight`. Its GPU defaults (i915 in the initrd, both VA-API drivers, intel-ocl) are overridden with `hardware.intelgpu = { driver = "xe"; vaapiDriver = "intel-media-driver"; }`; it still adds `intel-compute-runtime` (OpenCL, ~386 MiB) unconditionally. Its speaker EQ (`hardware.framework.laptop13.audioEnhancement`) stays off: it is tuned for the classic chassis, not the Pro. Checked 2026-12-01 against Framework's own page for this model (`FrameworkComputer/linux-docs`, `framework13/FW-13-Pro-NixOS-all-Intel-Core-Ultra-Series-3.md`), which asks for exactly this module, a non-LTS kernel and `fwupdmgr`; nothing else
- Framework utilities: `framework_tool` comes from nixos-unstable through `overlays/framework-tool.nix` (0.6.6; the release channel has 0.6.3, upstream is at 0.6.7 and new boards are only known to newer versions). Added on top of the module: `fw-fanctrl` (`hardware.fw-fanctrl`, community fan curve daemon, default strategy; `fw-fanctrl use <strategy>` switches) and `framework-tool-tui` (terminal dashboard: battery, charge limit, fans, LEDs). fw-fanctrl 1.0.4 reaches the EC through `fw-ectool` (a 2024 build): if that can't talk to this board the service fails and the firmware keeps its own curve. `framework-laptop-kmod` is unchanged upstream since 2024-09 and builds against 7.3.6
- Kernel: `linuxPackages_latest` (7.3.6 on 2026-12-01): Panther Lake support and Xe3 fixes keep landing, so this host tracks the newest kernel rather than an LTS
- Boot: lanzaboote 1.2 Secure Boot (`my.secure-boot`), signed UKIs on the 1 GiB ESP, 10 generations; keys in `/var/lib/sbctl`; loader timeout 0 from the laptop profile (hold a key during boot for the menu). Not used: lanzaboote's Measured Boot (`systemd-pcrlock`, since 1.1). It would bind the TPM unlock to more than PCR 7, but it caps the generations at 4; worth a look once the machine has settled
- Hibernate: `boot.resumeDevice = /dev/vg/swap` (set by disko); works with lanzaboote as long as kernel lockdown stays off (NixOS default). `suspend-then-hibernate` on lid close is not configured yet
- **Waydroid is off.** It was only used for offline Netflix downloads. On the previous laptop it crashed Hyprland (Android surfaces crossing from the discrete GPU to the iGPU); this machine has one GPU, so that reason is gone, but nothing has been tested. Waydroid pulls in `psi=1` on the kernel command line, so toggling it needs a reboot
- Lean boot/shutdown/rebuild (2026-10-31, card 148). Baseline: 39.7 s cold boot (firmware 13.7, loader 1.8, kernel 0.8, initrd 18.2 incl. typing the LUKS passphrase and the Argon2 KDF, userspace 5.2); shutdown ~5 s with outliers of 11 s and 92 s (a session scope with nvim hung until the 90 s default stop timeout, user services restart-looping meanwhile); evaluation ~35 s cold. Now: stop timeout 10 s for the system and user managers (`DefaultTimeoutStopSec`), loader timeout 0, NixOS manual and the Home Manager options manpage off (~7 s less evaluation; `man` for tools stays). Login stays getty + fingerprint (no autologin: work laptop)
- Firmware updates via fwupd (deferred to on-demand start); Framework says to use `fwupdmgr`, not a GUI updater
- Timezone: Europe/Stockholm
- **Closure**: re-measure after the first switch on the Framework (`nix path-info -S /run/current-system`; `nix path-info -rs /run/current-system | sort -k2 -n | tail` lists the big ones). The old laptop was at 25.63 GiB on 2026-10-31 with gaming, Moonlight and CAD still on.
- The vicinae file indexer is off declaratively (`programs.launcher.vicinae.fileIndex.enable`, default false → `autoIndexing: false` in the store-linked settings.json); nothing to toggle in the UI.


## Swap day (old laptop → Framework)

The walkthrough is `docs/bits-framework-swap.md`. In short: the install is driven from the old laptop with nixos-anywhere (the installer cannot fetch `nix-vault`), which formats the disk through `disko.nix`, copies the system and drops in the old machine's identity: SSH host keys (so the sops secrets and the registry entry stay valid), `/var/lib/tailscale` (same node, 100.64.0.1), the account files (`/etc/passwd`, `shadow`, `group`, `subuid`, `subgid` and `/var/lib/nixos`: `users.mutableUsers` is on and no password is declared, so without them nobody could log in), Wi-Fi and Bluetooth state, and freshly generated Secure Boot keys in `/var/lib/sbctl` (lanzaboote refuses to install unsigned files, so the keys must exist before the first install). It is a clean install: nothing from the old home directory is copied; the guide lists what that leaves behind.

Three things the first version of the runbook got wrong, kept here so they are not reintroduced:

- Secure Boot keys were created after `nixos-install`; lanzaboote's install step fails without them.
- Setup Mode on a Framework is reached by deleting the PK, KEK and DB entries by hand ("Erase all Secure Boot Settings" is buggy there), and the keys are enrolled with `--firmware-builtin` next to `--microsoft`, or Framework's firmware updates stop being accepted.
- `disko.nix` reads the LUKS passphrase from `/tmp/luks-passphrase` while formatting (`passwordFile`), since nixos-anywhere runs it without a terminal.
