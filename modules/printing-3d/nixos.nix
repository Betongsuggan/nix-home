# Prusa Connect Local: the home's printers on a server of our own instead of
# each printer's PrusaLink. Its web app behind the host's my.reverse-proxy
# (loopback here), sign-in at the identity provider (my.sso), and a socket of
# its own on the LAN that the printers dial over plain HTTP.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.printing-3d.connect;
  selfLib = inputs.self.lib;
  stateDir = "/var/lib/prusa-connect";
  principalDir = "/var/lib/prusa-connect-principal";

  # The whole configuration but the administrator's subject, which is a
  # Kanidm UUID known only at run time. JSON is YAML, so the start writes
  # this with the subject added as config.yaml in the state directory: the
  # server keeps its writable files (config.d/) beside its configuration.
  settings = recursiveUpdate {
    persistence.type = "sqlite";
    core = {
      api = {
        addr = "127.0.0.1:${toString cfg.port}";
        allowed_origins = [ "https://${cfg.domain}" ];
      };
      # The printers' own socket: only the paths a printer dials, plain HTTP
      # (the printer takes TLS only with one CA it is given on a USB stick)
      connectors.xbuddy = {
        type = "xbuddy";
        enabled = true;
        config.listener.addr = "${cfg.printerListener.address}:${toString cfg.printerListener.port}";
      };
      # The address the add-printer page writes into prusa_printer_settings.ini
      frontend.printer_address = "http://${cfg.printerListener.address}:${toString cfg.printerListener.port}";
      # The printers and Home Assistant are given the address; announcing it
      # on every interface (tailnet included) buys nothing
      discovery.enabled = false;
      # Nix owns the version, and nothing is fetched from Prusa
      marketplace.enabled = false;
      upgrade.enabled = false;
      diagnostics.send_url = "";
      trusted_proxies = [ "127.0.0.1" ];
      auth = {
        issuer = selfLib.sso.issuerFor cfg.sso.clientId;
        client_id = cfg.sso.clientId;
        redirect_uri = "https://${cfg.domain}/api/v1/auth/callback";
        provider_name = "Kanidm";
      };
    };
    resources.storage.local = {
      type = "filesystem";
      enabled = true;
      # Every upload lands here
      required = true;
      config.root = "${stateDir}/storage";
    };
  } cfg.settings;

  settingsFile = (pkgs.formats.json { }).generate "prusa-connect.json" settings;

  # The administrator is whoever signs in with this subject: the person's
  # UUID at Kanidm, which a Kanidm made again would change. Looked up once
  # as idm_admin over Kanidm's API (its CLI only logs in at a prompt) and
  # kept, since only the first start of an empty server reads it.
  lookupPrincipal = pkgs.writeShellApplication {
    name = "prusa-connect-principal";
    runtimeInputs = with pkgs; [
      curl
      jq
    ];
    text = ''
      out=${principalDir}/subject
      [ -s "$out" ] && exit 0
      kanidm=https://${config.my.sso.domain}:${toString config.my.sso.port}
      # Straight to Kanidm on loopback, with the name its certificate carries
      curl=(curl -sSf --resolve "${config.my.sso.domain}:${toString config.my.sso.port}:127.0.0.1")

      # Kanidm's login: name, then mechanism, then password, one session. The
      # session is the signed auth-session-id cookie the first step sets; the
      # body's bare sessionid is refused by the later steps.
      jar=$(mktemp)
      trap 'rm -f "$jar"' EXIT
      step() {
        "''${curl[@]}" -b "$jar" -c "$jar" -H 'Content-Type: application/json' -d @- "$kanidm/v1/auth"
      }
      jq -n '{step: {init2: {username: "idm_admin", issue: "token", privileged: false}}}' | step >/dev/null
      jq -n '{step: {begin: "password"}}' | step >/dev/null
      token=$(jq -n --rawfile p ${config.my.sso.idmAdminPasswordFile} \
        '{step: {cred: {password: ($p | rtrimstr("\n"))}}}' \
        | step | jq -er '.state.success')

      subject=$("''${curl[@]}" -H "Authorization: Bearer $token" \
        "$kanidm/v1/person/${cfg.admin}" | jq -er '.attrs.uuid[0]')
      printf '%s\n' "$subject" > "$out.new"
      mv "$out.new" "$out"
      echo "administrator of Prusa Connect: ${cfg.admin} ($subject)"
    '';
  };

  # The add-printer file for the printer's USB stick (SPEC.md, "Adding the
  # printer"): `nix build .#nixosConfigurations.controller.config.my.printing-3d.connect.printerSettings`
  printerSettings = pkgs.writeTextDir "prusa_printer_settings.ini" ''
    [service::connect]
    hostname = ${cfg.printerListener.address}
    port = ${toString cfg.printerListener.port}
    tls = false
  '';
in
{
  options.my.printing-3d.connect = {
    enable = mkEnableOption "Prusa Connect Local, the printers' own server (public beta)";

    package = mkOption {
      type = types.package;
      default = pkgs.callPackage ./prusa-connect.nix { };
      defaultText = literalExpression "pkgs.callPackage ./prusa-connect.nix { }";
      description = "The server (upstream's release binary).";
    };

    domain = mkOption {
      type = types.str;
      default = selfLib.printing.domain;
      defaultText = literalExpression "lib.printing.domain";
      description = "Name the web app is served under; the host puts a my.reverse-proxy vhost there.";
    };

    port = mkOption {
      type = types.port;
      default = 8771;
      description = "Loopback port of the web app and the API (the vhost's and Home Assistant's upstream).";
    };

    printerListener = {
      address = mkOption {
        type = types.str;
        description = "LAN address of this host that the printers dial; written into their `prusa_printer_settings.ini`.";
      };
      port = mkOption {
        type = types.port;
        default = 8772;
        description = "Port of the printers' socket, plain HTTP, serving only the paths a printer dials.";
      };
      interface = mkOption {
        type = types.str;
        description = "Interface the port is opened on (the LAN's).";
      };
    };

    admin = mkOption {
      type = types.str;
      default = selfLib.operator.login;
      defaultText = literalExpression "lib.operator.login";
      description = "The Kanidm person who administers the server; the first start makes them admin.";
    };

    sso.clientId = mkOption {
      type = types.str;
      default = "prusa-connect";
      description = "Kanidm OAuth2 client (public, PKCE).";
    };

    settings = mkOption {
      type = types.attrsOf types.anything;
      default = { };
      description = "Extra configuration, merged over this module's (upstream's config.yaml keys; an unknown key stops the server).";
    };

    printerSettings = mkOption {
      type = types.package;
      readOnly = true;
      default = printerSettings;
      description = "Directory with the `prusa_printer_settings.ini` that adds a printer to this server.";
    };

    backupPaths = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      default = optional cfg.enable stateDir;
      description = "What to back up: the accounts' grants, the printers' tokens, the uploaded files and the history.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.my.sso.enable;
        message = "my.printing-3d.connect signs in at the identity provider on this host (my.sso), which is off";
      }
    ];

    # Login for everyone in sso_users; the administrator is named by subject
    my.sso.clients.${cfg.sso.clientId} = {
      displayName = "Printers";
      redirectUrls = [ "https://${cfg.domain}/api/v1/auth/callback" ];
      landing = "https://${cfg.domain}/";
      public = true;
    };

    systemd.services.prusa-connect-principal = {
      description = "Look up the administrator of Prusa Connect at Kanidm";
      after = [ "kanidm.service" ];
      requires = [ "kanidm.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = getExe lookupPrincipal;
        StateDirectory = baseNameOf principalDir;
        # Kanidm may still be starting
        Restart = "on-failure";
        RestartSec = "10s";
      };
    };

    systemd.services.prusa-connect = {
      description = "Prusa Connect Local, the printers' server";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      # It reads the issuer's discovery document at start, and refuses to
      # start without it: after Kanidm (which provisions the client when it
      # starts) and the vhost in front of it
      after = [
        "network-online.target"
        "prusa-connect-principal.service"
        "kanidm.service"
        "nginx.service"
      ];
      requires = [ "prusa-connect-principal.service" ];
      restartTriggers = [ settingsFile ];
      path = [ pkgs.jq ];
      preStart = ''
        jq --arg subject "$(cat "$CREDENTIALS_DIRECTORY/subject")" '.core.principal = $subject' \
          ${settingsFile} > config.yaml
      '';
      serviceConfig = {
        # Upstream's unit (release asset prusa-connect.service). A fixed
        # user, not DynamicUser: the state stays a plain directory for the
        # backup and a restore
        User = "prusa-connect";
        Group = "prusa-connect";
        StateDirectory = "prusa-connect";
        StateDirectoryMode = "0750";
        WorkingDirectory = stateDir;
        UMask = "0077";
        LoadCredential = "subject:${principalDir}/subject";
        ExecStart = "${getExe cfg.package} core -config ${stateDir}/config.yaml";
        Restart = "on-failure";
        RestartSec = "15s";
        TimeoutStopSec = "30s";
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        RestrictSUIDSGID = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        RemoveIPC = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
          "AF_NETLINK"
        ];
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged @resources"
        ];
      };
      startLimitIntervalSec = 300;
      startLimitBurst = 5;
    };

    users.users.prusa-connect = {
      isSystemUser = true;
      group = "prusa-connect";
    };
    users.groups.prusa-connect = { };

    networking.firewall.interfaces.${cfg.printerListener.interface}.allowedTCPPorts = [
      cfg.printerListener.port
    ];
  };
}
