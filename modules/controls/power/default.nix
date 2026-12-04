{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}:
with lib;

let
  # "suspend" or "suspend-then-hibernate" (modules/power-management)
  sleepAction = osConfig.my.power-management.sleepAction;
  cfg = config.my.controls.power;

  # Build dmenu commands with specific prompts
  dmenuLogout = config.my.launcher.dmenu { prompt = "Logout? (y/N)"; };
  dmenuReboot = config.my.launcher.dmenu { prompt = "Reboot? (y/N)"; };
  dmenuShutdown = config.my.launcher.dmenu { prompt = "Shutdown? (y/N)"; };
  dmenuPowerMenu = config.my.launcher.dmenu { prompt = "Power Options"; };

  # Build notification commands using the notifications module
  notifySuspend = optionalString cfg.notifications (
    config.my.notifications.send {
      category = "power";
      icon = "system-suspend";
      summary = "Suspending";
    }
  );

  notifyHibernate = optionalString cfg.notifications (
    config.my.notifications.send {
      category = "power";
      icon = "system-hibernate";
      summary = "Hibernating";
    }
  );

  notifyLogout = optionalString cfg.notifications (
    config.my.notifications.send {
      category = "power";
      icon = "system-log-out";
      summary = "Logging out";
    }
  );

  notifyReboot = optionalString cfg.notifications (
    config.my.notifications.send {
      category = "power";
      icon = "system-reboot";
      summary = "Rebooting";
    }
  );

  notifyShutdown = optionalString cfg.notifications (
    config.my.notifications.send {
      category = "power";
      summary = "Shutting down";
    }
  );

  notifyStatus = optionalString cfg.notifications (
    config.my.notifications.send {
      category = "system";
      summary = "\$uptime_info";
      body = "Load \$load_avg\$battery_detail";
    }
  );

  # Window manager specific commands
  wmCommands = {
    hyprland = {
      logout = "${pkgs.hyprland}/bin/hyprctl dispatch exit";
    };
    i3 = {
      logout = "${pkgs.i3}/bin/i3-msg exit";
    };
    niri = {
      logout = "niri msg action quit --skip-confirmation";
    };
    sway = {
      logout = "${pkgs.sway}/bin/swaymsg exit";
    };
    generic = {
      logout = "${pkgs.systemd}/bin/loginctl terminate-session";
    };
  };

  wm = wmCommands.${config.my.controls.windowManager};

  powerControl = pkgs.writeShellScriptBin "power-control" ''
    #!/usr/bin/env bash

    # Power management control script with window manager integration

    case "$1" in
      suspend)
        # Use systemctl to trigger proper suspend
        ${notifySuspend}
        ${pkgs.systemd}/bin/systemctl ${sleepAction}
        ;;

      hibernate)
        # Use systemctl to trigger proper hibernate
        ${notifyHibernate}
        ${pkgs.systemd}/bin/systemctl hibernate
        ;;

      logout)
        # Confirm logout
        ${optionalString cfg.confirmActions ''
          if [ "$2" != "--confirm" ] && ! ${pkgs.coreutils}/bin/echo -e "y\nn" | ${dmenuLogout} | ${pkgs.gnugrep}/bin/grep -q "^[Yy]"; then
            exit 0
          fi
        ''}
        ${notifyLogout}
        ${pkgs.coreutils}/bin/sleep 1
        ${wm.logout}
        ;;

      reboot)
        # Confirm reboot
        ${optionalString cfg.confirmActions ''
          if [ "$2" != "--confirm" ] && ! ${pkgs.coreutils}/bin/echo -e "y\nn" | ${dmenuReboot} | ${pkgs.gnugrep}/bin/grep -q "^[Yy]"; then
            exit 0
          fi
        ''}
        ${notifyReboot}
        ${pkgs.coreutils}/bin/sleep 1
        ${pkgs.systemd}/bin/systemctl reboot
        ;;

      shutdown)
        # Confirm shutdown
        ${optionalString cfg.confirmActions ''
          if [ "$2" != "--confirm" ] && ! ${pkgs.coreutils}/bin/echo -e "y\nn" | ${dmenuShutdown} | ${pkgs.gnugrep}/bin/grep -q "^[Yy]"; then
            exit 0
          fi
        ''}
        ${notifyShutdown}
        ${pkgs.coreutils}/bin/sleep 1
        ${pkgs.systemd}/bin/systemctl poweroff
        ;;

      lock)
        # Manually trigger lock
        ${pkgs.systemd}/bin/loginctl lock-session
        ;;

      menu)
        # Show power menu using configured launcher
        choice=$(${pkgs.coreutils}/bin/echo -e "🔒 Lock\n💤 Suspend\n🛌 Hibernate\n🚪 Logout\n🔄 Reboot\n⏻ Shutdown" | ${dmenuPowerMenu})

        case "$choice" in
          "🔒 Lock")
            power-control lock
            ;;
          "💤 Suspend")
            power-control suspend
            ;;
          "🛌 Hibernate")
            power-control hibernate
            ;;
          "🚪 Logout")
            power-control logout --confirm
            ;;
          "🔄 Reboot")
            power-control reboot --confirm
            ;;
          "⏻ Shutdown")
            power-control shutdown --confirm
            ;;
        esac
        ;;

      status)
        # Show power status notification
        battery_detail=""
        if ${pkgs.which}/bin/which ${pkgs.upower}/bin/upower >/dev/null 2>&1; then
          battery_info=$(${pkgs.upower}/bin/upower -i $(${pkgs.upower}/bin/upower -e | ${pkgs.gnugrep}/bin/grep 'BAT') 2>/dev/null | ${pkgs.gnugrep}/bin/grep -E "state|percentage" | ${pkgs.gnused}/bin/sed 's/.*: *//' | ${pkgs.coreutils}/bin/tr '\n' ' ')
          if [ -n "$battery_info" ]; then
            battery_detail=" · Battery $battery_info"
          fi
        fi

        uptime_info=$(${pkgs.procps}/bin/uptime -p)
        load_avg=$(${pkgs.procps}/bin/uptime | ${pkgs.gawk}/bin/awk -F'load average:' '{print $2}' | ${pkgs.gnused}/bin/sed 's/^ *//')

        ${notifyStatus}
        ;;

      *)
        ${pkgs.coreutils}/bin/echo "Usage: power-control {suspend|hibernate|logout|reboot|shutdown|lock|menu|status}"
        ${pkgs.coreutils}/bin/echo "  suspend    - Suspend the system"
        ${pkgs.coreutils}/bin/echo "  hibernate  - Hibernate the system"
        ${pkgs.coreutils}/bin/echo "  logout     - Logout from window manager${optionalString cfg.confirmActions " (with confirmation)"}"
        ${pkgs.coreutils}/bin/echo "  reboot     - Reboot the system${optionalString cfg.confirmActions " (with confirmation)"}"
        ${pkgs.coreutils}/bin/echo "  shutdown   - Shutdown the system${optionalString cfg.confirmActions " (with confirmation)"}"
        ${pkgs.coreutils}/bin/echo "  lock       - Lock the screen"
        ${pkgs.coreutils}/bin/echo "  menu       - Show power options menu"
        ${pkgs.coreutils}/bin/echo "  status     - Show power status"
        exit 1
        ;;
    esac
  '';
in
{
  config = mkIf (config.my.controls.enable && cfg.enable) {
    home.packages = [
      powerControl
      pkgs.systemd
      pkgs.upower
    ]
    ++ optionals (config.my.controls.windowManager == "hyprland") [
      pkgs.hyprland
    ]
    ++ optionals (config.my.controls.windowManager == "i3") [
      pkgs.i3
    ]
    ++ optionals (config.my.controls.windowManager == "sway") [
      pkgs.sway
    ];
  };
}
