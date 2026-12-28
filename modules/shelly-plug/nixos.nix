{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.shelly-plug;
  plugs = inputs.self.lib.plugs;
  self = inputs.self.lib.hosts.${config.my.common.host};
  lan = self.lan or null;
  # The managing host serves time to the plugs (chrony below) so they stop
  # asking time.google.com. Needs the registry to know this host's LAN address.
  ntpServer = if lan != null && lan ? address then lan.address else null;

  # `plug-<name> [status|on|off|toggle]`: the Shelly Gen2+ RPC over plain
  # HTTP. Every tailnet host reaches the plugs directly (the home LAN is a
  # subnet route), so unlike `wake-<host>` there is no relay.
  plugCli =
    name: p:
    pkgs.writeShellApplication {
      name = "plug-${name}";
      runtimeInputs = [ pkgs.curl ];
      text = ''
        rpc() { curl -sSf -m 3 "http://${p.address}/rpc/$1"; echo; }
        case "''${1:-status}" in
          status) rpc 'Switch.GetStatus?id=0' ;;
          on) rpc 'Switch.Set?id=0&on=true' ;;
          off) rpc 'Switch.Set?id=0&on=false' ;;
          toggle) rpc 'Switch.Toggle?id=0' ;;
          *)
            echo "usage: plug-${name} [status|on|off|toggle]" >&2
            exit 64
            ;;
        esac
      '';
    };

  cli = pkgs.symlinkJoin {
    name = "shelly-plug-cli";
    paths = mapAttrsToList plugCli plugs;
  };

  # json_exporter: one module, the plug's Switch.GetStatus document. Booleans
  # become 1/0; `aenergy.total` is Wh since the plug's counter was last reset.
  exporterConfig = (pkgs.formats.yaml { }).generate "shelly-json-exporter.yaml" {
    modules.default.metrics = [
      {
        name = "shelly_switch_on";
        path = "{ .output }";
        help = "1 while the relay is closed";
      }
      {
        name = "shelly_power_watts";
        path = "{ .apower }";
        help = "Active power";
      }
      {
        name = "shelly_voltage_volts";
        path = "{ .voltage }";
        help = "Supply voltage";
      }
      {
        name = "shelly_current_amperes";
        path = "{ .current }";
        help = "Current";
      }
      {
        name = "shelly_energy_watthours_total";
        path = "{ .aenergy.total }";
        valuetype = "counter";
        help = "Energy since the plug's counter was reset";
      }
      {
        name = "shelly_temperature_celsius";
        path = "{ .temperature.tC }";
        help = "Plug temperature";
      }
    ];
  };
  exporterPort = config.services.prometheus.exporters.json.port;

  # Grafana dashboard, built here rather than exported from the UI (no
  # `${DS_…}` placeholders to substitute). Two panels per row.
  panel =
    i:
    {
      title,
      expr,
      type ? "timeseries",
      unit ? null,
      legend ? "{{plug}}",
      # An instant query: one value at the end of the picker's range, for
      # panels whose expression spans `$__range`
      instant ? false,
      extra ? { },
    }:
    {
      id = i + 1;
      inherit title type;
      datasource = {
        type = "prometheus";
        uid = "prometheus";
      };
      gridPos = {
        x = 12 * (mod i 2);
        y = 8 * (i / 2);
        w = 12;
        h = 8;
      };
      fieldConfig.defaults = optionalAttrs (unit != null) { inherit unit; };
      targets = [
        (
          {
            inherit expr;
            legendFormat = legend;
            refId = "A";
          }
          // optionalAttrs instant {
            instant = true;
            range = false;
          }
        )
      ];
    }
    // extra;

  dashboard = pkgs.writeText "shelly.json" (
    builtins.toJSON {
      uid = "shelly";
      title = "Smart plugs";
      editable = false;
      schemaVersion = 39;
      refresh = "30s";
      time = {
        from = "now-24h";
        to = "now";
      };
      panels = imap0 panel [
        {
          title = "Power";
          expr = "shelly_power_watts";
          unit = "watt";
        }
        {
          title = "Relay";
          expr = "shelly_switch_on";
          type = "stat";
          extra = {
            fieldConfig.defaults.mappings = [
              {
                type = "value";
                options = {
                  "0" = {
                    text = "off";
                    color = "red";
                  };
                  "1" = {
                    text = "on";
                    color = "green";
                  };
                };
              }
            ];
            options = {
              colorMode = "background";
              reduceOptions.calcs = [ "lastNotNull" ];
            };
          };
        }
        {
          title = "Energy per day";
          expr = "increase(shelly_energy_watthours_total[1d]) / 1000";
          type = "bargauge";
          unit = "kwatth";
          extra.options.reduceOptions.calcs = [ "lastNotNull" ];
        }
        {
          title = "Total power";
          expr = "sum(shelly_power_watts)";
          type = "stat";
          unit = "watt";
          legend = "all plugs";
          extra.options.reduceOptions.calcs = [ "lastNotNull" ];
        }
        {
          title = "Total energy per day";
          expr = "sum(increase(shelly_energy_watthours_total[1d])) / 1000";
          type = "stat";
          unit = "kwatth";
          legend = "all plugs";
          extra.options.reduceOptions.calcs = [ "lastNotNull" ];
        }
        {
          title = "Energy in the selected period";
          expr = "increase(shelly_energy_watthours_total[$__range]) / 1000";
          type = "bargauge";
          unit = "kwatth";
          instant = true;
          extra.options.reduceOptions.calcs = [ "lastNotNull" ];
        }
        {
          title = "Total energy in the selected period";
          expr = "sum(increase(shelly_energy_watthours_total[$__range])) / 1000";
          type = "stat";
          unit = "kwatth";
          legend = "all plugs";
          instant = true;
          extra.options.reduceOptions.calcs = [ "lastNotNull" ];
        }
        {
          title = "Voltage";
          expr = "shelly_voltage_volts";
          unit = "volt";
        }
        {
          title = "Temperature";
          expr = "shelly_temperature_celsius";
          unit = "celsius";
        }
      ];
    }
  );
in
{
  options.my.shelly-plug = {
    enable = mkOption {
      type = types.bool;
      default = plugs != { } && config.services.tailscale.enable;
      defaultText = literalMD "a tailnet member, when the registry has plugs";
      description = ''
        `plug-<name>` for every plug in the registry (`lib.plugs`): status,
        on, off, toggle over the plug's local HTTP RPC. Reachable from any
        tailnet host because the home LAN is a subnet route.
      '';
    };

    manage = mkOption {
      type = types.bool;
      default = config.my.monitoring.enable;
      defaultText = literalExpression "config.my.monitoring.enable";
      description = ''
        This host asserts the plugs' device settings from the registry
        (name; `restore_last` power-on state for plugs that power a host)
        and, when `my.monitoring` runs here, scrapes them into Grafana.
        One host per fleet.
      '';
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = cli;
      description = "The `plug-*` commands (the fleet dashboard runs them).";
    };

    revive = {
      hosts = mkOption {
        type = types.listOf (types.enum (attrNames (filterAttrs (_: h: h ? plug) inputs.self.lib.hosts)));
        default = [ ];
        example = [ "desktop" ];
        description = ''
          Hosts (powered through a registry plug) that this host power-cycles
          when they hang: the plug measures at least `minWatts` (awake, not
          asleep or off) while SSH on the host's tailnet address has not
          answered for `after` seconds. The host comes back only if its
          firmware powers on when power returns (a BIOS setting, by hand).
        '';
      };
      after = mkOption {
        type = types.ints.positive;
        default = 600;
        description = "Seconds of awake-but-silent before the plug is cycled.";
      };
      minWatts = mkOption {
        type = types.ints.positive;
        default = 30;
        description = "Power from which the host counts as awake (desktop: about 14 W suspended, 56-58 W hung, 70+ W idle).";
      };
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [ cli ];

    # A host that hangs (desktop resuming from suspend, Deck 239: pings
    # answered, every task frozen, for days) is cut and powered again by its
    # plug. Silence alone is not enough (asleep is silent too): it has to
    # draw awake power as well, and this host's own tailnet has to be up
    systemd.services.plug-revive = mkIf (cfg.manage && cfg.revive.hosts != [ ]) {
      description = "Power-cycle hosts that hang";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [
        pkgs.curl
        pkgs.jq
        config.services.tailscale.package
      ];
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        StateDirectory = "plug-revive";
      };
      script = ''
        now=$(date +%s)
        if [ "$(tailscale status --peers=false --json | jq -r .BackendState)" != Running ]; then
          echo "this host's tailnet is not up: judging nobody"
          exit 0
        fi
        banner() {
          timeout 5 bash -c 'exec 3<>"/dev/tcp/$1/22" && IFS= read -r -t 4 line <&3 && [[ $line == SSH-* ]]' _ "$1" 2> /dev/null
        }
        revive() {
          local host=$1 plug=$2 ip=$3 since cycled status on watts
          local s="$STATE_DIRECTORY/$host"
          status=$(curl -sSf -m 5 "http://$plug/rpc/Switch.GetStatus?id=0") \
            || { echo "$host: plug $plug unreachable"; return 0; }
          on=$(jq -r .output <<< "$status")
          watts=$(jq -r '.apower | floor' <<< "$status")
          if [ "$on" != true ] || [ "$watts" -lt ${toString cfg.revive.minWatts} ] || banner "$ip"; then
            if [ -e "$s.since" ]; then echo "$host: fine again ($watts W)"; fi
            rm -f "$s.since"
            return 0
          fi
          if [ ! -e "$s.since" ]; then
            echo "$now" > "$s.since"
            echo "$host: draws $watts W but SSH at $ip does not answer; its plug is cycled if this lasts ${toString cfg.revive.after} s"
          fi
          since=$(cat "$s.since")
          cycled=$(cat "$s.cycled" 2> /dev/null || echo 0)
          if (( now - since >= ${toString cfg.revive.after} && now - cycled >= 3600 )); then
            echo "$host: silent for $(( now - since )) s at $watts W: power-cycling it (plug $plug off, on again after 15 s)"
            # The plug switches itself back on, whatever happens to this host
            if curl -sSf -m 5 "http://$plug/rpc/Switch.Set?id=0&on=false&toggle_after=15" > /dev/null; then
              echo "$now" > "$s.cycled"
            fi
            rm -f "$s.since"
          fi
        }
      ''
      + concatMapStrings (
        host:
        let
          h = inputs.self.lib.hosts.${host};
        in
        "revive ${host} ${plugs.${h.plug}.address} ${h.tailnetIp}\n"
      ) cfg.revive.hosts;
    };
    systemd.timers.plug-revive = mkIf (cfg.manage && cfg.revive.hosts != [ ]) {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnUnitActiveSec = "1min";
      };
    };

    # Time for the plugs: chrony answers the LAN, nothing else changes
    # (chrony replaces timesyncd as this host's own client).
    services.chrony = mkIf (cfg.manage && ntpServer != null) {
      enable = true;
      extraConfig = "allow ${lan.subnet}";
    };
    networking.firewall.interfaces = mkIf (cfg.manage && ntpServer != null) {
      ${lan.interface}.allowedUDPPorts = [ 123 ];
    };

    # Idempotent; what survives the next factory reset. A plug that is away
    # fails the unit, which retries, so the journal says which one.
    # Guards: no cloud, no Bluetooth RPC, no Matter fabric, local time. The
    # one thing left that leaves the LAN is the daily update check.
    systemd.services.shelly-plug-config = mkIf cfg.manage {
      description = "Assert Shelly plug settings from the registry";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.curl ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = "5min";
        DynamicUser = true;
      };
      script = ''
        rc=0
        rpc() {
          local plug=$1 method=$2
          shift 2
          curl -sSf -m 5 -G "http://$plug/rpc/$method" "$@" > /dev/null
        }
      ''
      + concatStrings (
        mapAttrsToList (
          name: p:
          let
            json = c: escapeShellArg "config=${builtins.toJSON c}";
            sysConfig = json (
              {
                device.name = p.description;
              }
              // optionalAttrs (ntpServer != null) { sntp.server = ntpServer; }
            );
            guards = {
              "Cloud.SetConfig" = json { enable = false; };
              "BLE.SetConfig" = json { rpc.enable = false; };
              "Matter.SetConfig" = json { enable = false; };
            };
            switchConfig = json { initial_state = "restore_last"; };
          in
          ''
            rpc ${p.address} Sys.SetConfig --data-urlencode ${sysConfig} \
              || { echo "${name}: Sys.SetConfig failed" >&2; rc=1; }
          ''
          + concatStrings (
            mapAttrsToList (method: c: ''
              rpc ${p.address} ${method} --data-urlencode ${c} \
                || { echo "${name}: ${method} failed" >&2; rc=1; }
            '') guards
          )
          + optionalString (p.owner != null) ''
            rpc ${p.address} Switch.SetConfig --data-urlencode id=0 --data-urlencode ${switchConfig} \
              || { echo "${name}: Switch.SetConfig failed" >&2; rc=1; }
          ''
        ) plugs
      )
      + ''
        exit $rc
      '';
    };

    services.prometheus.exporters.json = mkIf (cfg.manage && config.my.monitoring.enable) {
      enable = true;
      listenAddress = "127.0.0.1";
      configFile = exporterConfig;
    };

    my.monitoring = mkIf (cfg.manage && config.my.monitoring.enable) {
      scrapeConfigs = [
        {
          job_name = "shelly";
          metrics_path = "/probe";
          static_configs = mapAttrsToList (name: p: {
            targets = [ "http://${p.address}/rpc/Switch.GetStatus?id=0" ];
            labels = {
              plug = name;
            }
            // optionalAttrs (p.owner != null) { host = p.owner; };
          }) plugs;
          relabel_configs = [
            {
              source_labels = [ "__address__" ];
              target_label = "__param_target";
            }
            {
              source_labels = [ "plug" ];
              target_label = "instance";
            }
            {
              target_label = "__address__";
              replacement = "127.0.0.1:${toString exporterPort}";
            }
          ];
        }
      ];
      dashboards.shelly = dashboard;
    };
  };
}
