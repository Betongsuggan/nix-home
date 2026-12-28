# Profiles

Roles a host (or user) can take. Each profile only sets defaults (`mkDefault`), so a host can still switch any single module on or off. The always-on baseline for every host lives in `modules/common`.

## Usage

```nix
# hosts/<host>/system.nix
my.profiles.laptop.enable = true;          # bits, private-laptop
my.profiles.gaming-station.enable = true;  # desktop, island-stationary
```

## NixOS profiles (`nixos.nix`)

| Profile | Implies | Sets |
|---------|---------|------|
| `workstation` | | all firmware, fwupd, `vm.defrag_mode = 1` (see Notes), `my.{audio,bluetooth,graphics,network-manager,printers,wayland-security}`, and the Home Manager `desktop` profile for every user on the host |
| `laptop` | workstation | `my.power-management` (with `hibernateAfter = "2h"`, suspend-then-hibernate, on hosts with a `boot.resumeDevice`; plain suspend elsewhere), libinput touchpad (tap, flat accel, disable-while-typing), video-group backlight access, `my.battery-monitor` for every user, at most 2 parallel Nix builds, lean boot/shutdown/rebuilds (loader timeout 0 over common's 1 s, `DefaultTimeoutStopSec=10s` for the system and user managers, NixOS manual and the Home Manager options manpage off), zstd zram swap (25% of RAM) ahead of any disk swap, and nothing resident that is only occasionally needed: sshd per connection, fwupd only when run (no refresh timer), no cups-browsed, no gvfs GOA/afc/gphoto2 monitors, `gamemoded` not started at login when gamemode is on (D-Bus activated by the first game), sched_ext scheduler `scx_lavd --autopower` (`services.scx`; follows the power profile, compacts onto few cores on battery) |
| `gaming-station` | workstation | `gamer` account (unprivileged; groups for input, audio and gamemode) with getty autologin on tty1, secure boot, zen kernel, gaming kernel params and sysctls (`vm.max_map_count` comes from the games module's nix-gaming `platformOptimizations`), zram, performance governor, sched_ext scheduler `scx_lavd --performance` (`services.scx`), gamemode settings (renice 10, soft realtime, io priority; the daemon itself comes with the games module) plus the mangohud and ryzenadj packages, low-latency audio, DualSense Bluetooth wake, restic target for controller's backups, idle suspend from logind (`IdleAction` = `my.power-management.sleepAction`, plain `suspend` unless the host sets `hibernateAfter`, after 30 min) as the only one: every user's `my.window-manager.idle.suspendAfter = null` and the gamer's `screenOffAfter = null` (a gamepad could not bring the screens back) |

Hardware specifics (GPU vendor, CPU vendor, disks, kernel modules) stay in the host.

## Home Manager (`home.nix`)

- Every user: `my.{general,git,shell,starship,terminal,theming}` enabled; the git identity comes from `lib.accounts`.
- `my.profiles.desktop` (turned on by the NixOS `workstation` profile): `my.{atuin,chromium,communication,file-manager,launcher,window-manager}` enabled (atuin: shell history synced through controller, `modules/atuin`), the browsers' default search engine set to the fleet's SearXNG (`my.{chromium,firefox}.fleetSearch`, tailnet only; a user file can set either back to `false`), plus two desktop apps, imv (images) and zathura (PDF; replaced Okular, whose KDE libraries made it a 1.8 GiB closure against 0.5 GiB). VLC, gedit, gparted and GIMP were dropped on 2026-10-31: mpv (`my.media`) and nvim cover playback and text, and the rest is a `nix run` away; a user who wants one adds it in their user file (wine comes with `my.games`), and the standard XDG folders (`xdg.userDirs`: Desktop, Documents, Downloads, Music, Pictures, Videos, Templates, Public), written to `user-dirs.dirs` and created, so browsers, Slack and file dialogs all save to the same `~/Downloads` etc. The `XDG_*_DIR` session variables are not exported (`setSessionVariables = false`, Home Manager's default from 26.05): apps read `user-dirs.dirs`, and modules take the paths from the `xdg.userDirs` options

## Notes

- Idle suspend on a gaming station: logind suspends once every session reports idle (the window manager sets the hint, `modules/window-manager`) and nothing holds an idle inhibitor: a gamepad in use (`my.controller.keepAwake`), a running stream. SSH sessions count by tty activity, and the restic backup's SFTP sessions never go idle, so a woken backup target stays up for the whole run.

- Anti-fragmentation allocator (`vm.defrag_mode = 1`, workstation): the GPU drivers back graphics buffers with 2 MB blocks of unmovable pages. With the default allocator those pages end up scattered over all of RAM within days, compaction can no longer produce 2 MB blocks, and every buffer allocation compacts in the calling thread (the compositor's included) and wakes kswapd, which evicts memory to zswap without ever freeing a block. On bits (2026-12-18, card 237, 11 days up) that meant kswapd at 15-60 % CPU, ~80k TLB shootdowns/s and Hyprland stalling with 19 GiB free, felt as a stuttering cursor, typing and workspace switches. A one-off `sysctl vm.compact_memory=1` helped for minutes; `vm.watermark_boost_factor = 0` made no measurable difference. defrag_mode only prevents new fragmentation, so its effect shows after a reboot. To see who wakes kswapd: enable `events/vmscan/mm_vmscan_wakeup_kswapd` and `events/compaction/mm_compaction_try_to_compact_pages` in `/sys/kernel/tracing` and read `trace_pipe`.
- Profiles that touch Home Manager only do so when the host has Home Manager users, so they also evaluate on hosts like mail or island-pi.
- sched_ext (`services.scx`, both laptop and gaming-station): the CPU scheduler is a BPF program loaded at runtime instead of the kernel's EEVDF; every NixOS kernel from 6.12 has `CONFIG_SCHED_CLASS_EXT`. LAVD (latency-criticality aware virtual deadline, made for the Steam Deck) boosts threads that wake others often (game render loops, audio, input) and on laptops packs work onto fewer cores when the power profile asks for it. If the scheduler crashes or exits the kernel switches back to EEVDF by itself. Check with `systemctl status scx` and `cat /sys/kernel/sched_ext/root/ops`; turn off per host with `services.scx.enable = false`, or try another one (`scx_bpfland`, `scx_rusty`, ...) with `services.scx.scheduler`.
