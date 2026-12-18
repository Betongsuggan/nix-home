{
  config,
  options,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

let
  cfg = config.my.profiles;
in
{
  options.my.profiles = {
    workstation.enable = mkEnableOption "a machine someone sits at: desktop session, audio, bluetooth, printing";
    laptop.enable = mkEnableOption "a portable workstation: touchpad, backlight, battery and power management";
    gaming-station.enable = mkEnableOption "a couch gaming machine with an autologin `gamer` session";

    gaming-station.awakeHours = mkOption {
      type = types.nullOr (
        types.submodule {
          options = {
            from = mkOption {
              type = types.strMatching "[0-2][0-9]:[0-5][0-9]";
              example = "06:30";
              description = "When the host wakes itself (from suspend, by its clock) and stops suspending for idleness.";
            };
            until = mkOption {
              type = types.strMatching "[0-2][0-9]:[0-5][0-9]";
              example = "23:00";
              description = "When the idle suspend applies again. Later than `from`, the same day.";
            };
          };
        }
      );
      default = null;
      description = ''
        Hours of the day the host stays awake for what others ask of it (the
        home's AI services): it wakes at `from` and does not suspend until
        `until`, after which the idle suspend is as always. null: it
        suspends whenever it has been idle.
      '';
    };
  };

  config = mkMerge [
    (mkIf cfg.workstation.enable (
      {
        hardware.enableAllFirmware = mkDefault true;
        services.fwupd.enable = mkDefault true;

        # GPU drivers back buffers with 2 MB blocks of unmovable pages. Left
        # to the default allocator those pages end up scattered over all of
        # RAM within days; compaction can't move them, so every buffer
        # allocation compacts and wakes kswapd in vain (bits 2026-12-18:
        # kswapd at 60 % CPU, ~80k TLB shootdowns/s, the compositor stalling
        # with 19 GiB free). defrag_mode keeps unmovable allocations packed
        # into their own pageblocks; it only prevents fragmentation, so it
        # must be on from boot
        boot.kernel.sysctl."vm.defrag_mode" = mkDefault 1;

        my = {
          audio.enable = mkDefault true;
          bluetooth.enable = mkDefault true;
          graphics.enable = mkDefault true;
          network-manager.enable = mkDefault true;
          printers.enable = mkDefault true;
          wayland-security.enable = mkDefault true;
        };
      }
      // optionalAttrs (options ? home-manager) {
        home-manager.sharedModules = [ { my.profiles.desktop.enable = mkDefault true; } ];
      }
    ))

    (mkIf cfg.laptop.enable (
      {
        my.profiles.workstation.enable = mkDefault true;
        my.power-management.enable = mkDefault true;
        # Sleep ends in hibernate after 2 h on battery where the disk layout
        # has a hibernate target; plain suspend otherwise
        my.power-management.hibernateAfter = mkIf (config.boot.resumeDevice != "") (mkDefault "2h");
        # Roams onto guest networks; a captive portal cannot be reached
        # through the tailnet's DNS without this
        my.network-manager.captivePortal.enable = mkDefault true;

        # Two derivations at a time (each still uses every core): keeps big
        # rebuilds from pegging a laptop's CPU and thermals
        nix.settings.max-jobs = mkDefault 2;

        # Lean boot, shutdown and rebuilds. Straight to the default entry
        # (hold a key during boot for the menu); a hung stop job (once a
        # session scope with nvim: 90 s) holds a shutdown for 10 s at most,
        # system and user manager alike; the option manuals, evaluated on every
        # rebuild (~7 s of ~35 on bits), are off (`man` for tools stays)
        # (above modules/common's mkDefault 1, still below a host's own value)
        boot.loader.timeout = mkOverride 900 0;
        systemd.settings.Manager.DefaultTimeoutStopSec = mkDefault "10s";
        systemd.user.extraConfig = "DefaultTimeoutStopSec=10s";
        documentation.nixos.enable = mkDefault false;

        # No cups-browsed daemon from boot; cupsd stays socket-activated
        my.printers.remoteDiscovery = mkDefault false;

        # sched_ext: LAVD (latency-criticality aware, built for the Steam
        # Deck) instead of EEVDF. --autopower follows the power profile:
        # core compaction and E-cores on battery, spread out when plugged
        # in. If the BPF scheduler exits, the kernel falls back to EEVDF
        services.scx = {
          enable = mkDefault true;
          scheduler = mkDefault "scx_lavd";
          extraArgs = mkDefault [ "--autopower" ];
        };

        # Compressed swap in RAM first; a disk swap partition stays as the
        # lower-priority overflow (and keeps its encrypted-disk IO for real
        # memory pressure only)
        zramSwap = {
          enable = mkDefault true;
          algorithm = mkDefault "zstd";
          memoryPercent = mkDefault 25;
        };

        # Nothing resident that is only occasionally needed:
        # sshd starts per connection; fwupd only when run by hand (no boot
        # start, no twice-daily refresh); gvfs keeps SMB/udisks/MTP but not the
        # GNOME Online Accounts, Apple (afc) and camera (gphoto2) monitors
        services.openssh.startWhenNeeded = mkDefault true;
        systemd.services.fwupd.wantedBy = mkForce [ ];
        systemd.timers.fwupd-refresh.wantedBy = mkForce [ ];
        systemd.user.services =
          genAttrs
            [
              "gvfs-goa-volume-monitor"
              "gvfs-afc-volume-monitor"
              "gvfs-gphoto2-volume-monitor"
            ]
            (_: {
              enable = false;
            })
          // {
            # gamemoded is D-Bus activated by the first game that asks for it
            gamemoded.wantedBy = mkIf config.programs.gamemode.enable (mkForce [ ]);
          };

        services.libinput = {
          enable = true;
          touchpad = {
            tapping = mkDefault true;
            accelProfile = mkDefault "flat";
            accelSpeed = mkDefault "0";
            disableWhileTyping = mkDefault true;
          };
        };

        # Let the video group write the backlight directly
        services.udev.extraRules = ''
          ACTION=="add", SUBSYSTEM=="backlight", RUN+="${pkgs.coreutils}/bin/chgrp video /sys/class/backlight/%k/brightness"
          ACTION=="add", SUBSYSTEM=="backlight", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys/class/backlight/%k/brightness"
        '';

      }
      # Hosts without Home Manager users have no home-manager options at all
      // optionalAttrs (options ? home-manager) {
        home-manager.sharedModules = [
          {
            my.battery-monitor.enable = mkDefault true;
            # The Home Manager options manpage is rebuilt on every evaluation
            manual.manpages.enable = mkDefault false;
          }
        ];
      }
    ))

    (mkIf cfg.gaming-station.enable (
      {
        my.profiles.workstation.enable = mkDefault true;

        # One idle suspend for the host, from logind: 30 minutes after every
        # session is idle (the window manager reports the hint) and nothing
        # holds an idle inhibitor (a gamepad in use, my.controller.keepAwake;
        # a running stream). SSH and the backup's SFTP sessions are never idle,
        # so a woken restic target stays up for the whole run.
        services.logind.settings.Login = {
          IdleAction = mkDefault config.my.power-management.sleepAction;
          IdleActionSec = mkDefault "30min";
        };

        # Awake by day (awakeHours): a sleep inhibitor held from `from` to
        # `until`, which logind's idle suspend respects. Not an idle
        # inhibitor: the idle daemons honour those too, and the screens
        # should still go dark. Started by a timer that wakes the host, at
        # boot and after every resume, and it decides by the clock, so a
        # host started at any hour does the right thing. A suspend asked for
        # by a user during these hours is refused as well (root's is not)
        systemd.services.awake-hours = mkIf (cfg.gaming-station.awakeHours != null) {
          description = "Stay awake from ${cfg.gaming-station.awakeHours.from} to ${cfg.gaming-station.awakeHours.until}";
          wantedBy = [
            "multi-user.target"
            "suspend.target"
            "hibernate.target"
            "suspend-then-hibernate.target"
          ];
          after = [
            "suspend.target"
            "hibernate.target"
            "suspend-then-hibernate.target"
          ];
          path = [
            pkgs.coreutils
            pkgs.systemd
          ];
          script = ''
            now=$(date +%s)
            from=$(date -d "today ${cfg.gaming-station.awakeHours.from}" +%s)
            until=$(date -d "today ${cfg.gaming-station.awakeHours.until}" +%s)
            if [ "$now" -ge "$from" ] && [ "$now" -lt "$until" ]; then
              exec systemd-inhibit --what=sleep --mode=block --who=awake-hours \
                --why="Awake by day for the services others use" sleep $((until - now))
            fi
          '';
          serviceConfig.Restart = "no";
        };
        systemd.timers.awake-hours = mkIf (cfg.gaming-station.awakeHours != null) {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "*-*-* ${cfg.gaming-station.awakeHours.from}:00";
            # From suspend too, by the hardware clock's alarm
            WakeSystem = true;
            AccuracySec = "1s";
          };
        };
        assertions = [
          {
            assertion =
              cfg.gaming-station.awakeHours == null
              || cfg.gaming-station.awakeHours.from < cfg.gaming-station.awakeHours.until;
            message = "my.profiles.gaming-station.awakeHours: `from` must be earlier than `until`, the same day";
          }
        ];

        # Admins can drive the virtual input devices (remappers, streaming)
        users.users =
          genAttrs config.my.common.admins (_: {
            extraGroups = [
              "uinput"
              "input"
            ];
          })
          // {
            # The couch session: an unprivileged `gamer` logged in on tty1 at boot
            # (the account itself comes from lib.accounts)
            gamer.extraGroups = [
              "networkmanager"
              "video"
              "audio"
              "input"
              "uinput"
              "gamemode"
            ];
          };
        my.autologin = {
          enable = true;
          user = "gamer";
          method = "getty";
          tty = "tty1";
        };

        my.secure-boot.enable = mkDefault true;
        my.audio.lowLatency = mkDefault true;
        my.bluetooth.wake = {
          enable = mkDefault true;
          allowedDevices = [
            "D0:BC:C1:41:80:04" # DualSense Wireless Controller
          ];
        };

        # Off-site/on-site copy of controller's backups
        my.restic-target = {
          enable = mkDefault true;
          sources.controller.sshKey = inputs.self.lib.hosts.controller.users.restic.ssh.id_ed25519;
        };

        nixpkgs.config.permittedInsecurePackages = [ "freeimage-3.18.0-unstable-2024-04-18" ];

        boot = {
          # Zen kernel optimized for desktop/gaming performance on Ryzen CPUs
          kernelPackages = mkDefault pkgs.linuxPackages_zen;
          supportedFilesystems = [ "ntfs" ];
          kernelParams = [
            "preempt=full"
            "threadirqs"
            "transparent_hugepage=madvise"
            "mitigations=off"
            "amd_pstate=active" # Modern AMD P-State driver
            "split_lock_detect=off" # Gaming performance
            "tsc=reliable"
            "clocksource=tsc"
            "nowatchdog"
            "nmi_watchdog=0"
          ];
          kernel.sysctl = {
            "vm.swappiness" = 10;
            # vm.max_map_count: nix-gaming's platformOptimizations (games module)
            "vm.vfs_cache_pressure" = 50;
            "vm.dirty_ratio" = 20;
            "vm.dirty_background_ratio" = 5;
          };
        };

        zramSwap = {
          enable = mkDefault true;
          algorithm = mkDefault "zstd";
          memoryPercent = mkDefault 50;
        };

        powerManagement.cpuFreqGovernor = mkDefault "performance";

        # sched_ext: LAVD in performance mode, favouring the game's
        # latency-critical threads (render, audio, input) over background
        # work such as shader compiles; EEVDF again if it exits
        services.scx = {
          enable = mkDefault true;
          scheduler = mkDefault "scx_lavd";
          extraArgs = mkDefault [ "--performance" ];
        };

        # gamemode itself comes with the games module (NixOS half)
        programs.gamemode = {
          settings.general = {
            renice = mkDefault 10;
            softrealtime = mkDefault "auto";
            ioprio = mkDefault 0;
            inhibit_screensaver = mkDefault 1;
          };
        };
        environment.systemPackages = with pkgs; [
          gamemode
          mangohud
          ryzenadj # these are Ryzen machines
        ];
      }
      // optionalAttrs (options ? home-manager) {
        home-manager.sharedModules = [
          (
            { config, ... }:
            {
              # logind's IdleAction above is the only suspend: the compositor
              # does not see gamepad input, so its own would cut a
              # controller-only game or stream short
              my.window-manager.idle.suspendAfter = mkDefault null;
              # The gamer's screens are powered off after ten idle minutes
              # (about 13 W of the graphics card's draw on desktop). A
              # gamepad in use holds an idle inhibitor, so they stay on
              # through a controller-only game, and picking one up turns
              # them back on (my.controller.keepAwake.onUse)
              my.window-manager.idle.screenOffAfter = mkIf (config.home.username == "gamer") (mkDefault 600);
            }
          )
        ];
      }
    ))
  ];
}
