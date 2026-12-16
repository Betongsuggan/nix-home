# What this host lets the rest of the fleet do, by name, served as an MCP
# server: the declared actions are its tools. The fleet's admin identities
# reach it through an SSH account that can run nothing else, and `fleet` is
# the MCP client for every host's server. See SPEC.md
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

let
  cfg = config.my.fleet-actions;
  selfLib = inputs.self.lib;
  host = config.my.common.host;

  python =
    name: file:
    pkgs.writers.writePython3Bin name {
      libraries = [ pkgs.python3Packages.mcp ];
      # Line length and wrapping style are not checked here
      flakeIgnore = [
        "E501"
        "W503"
      ];
    } (builtins.readFile file);

  # actions-mcp ACTIONS.json NAME: an MCP server (stdio) for a declaration
  server = python "actions-mcp" ./server.py;

  # What the `fleet` account's keys are confined to: this host's server,
  # whatever command the caller asked for
  serve = pkgs.writeShellScript "fleet-mcp" ''
    export PATH="/run/current-system/sw/bin:$PATH"
    exec ${getExe server} ${pkgs.writeText "fleet-actions.json" (builtins.toJSON cfg.actions)} ${escapeShellArg host}
  '';

  # The other hosts that run fleet sshd, as servers of the client
  others = filterAttrs (name: h: name != host && (h.ssh.host or null) != null) selfLib.hosts;
  ssh = [
    "${pkgs.openssh}/bin/ssh"
    "-T"
    "-o"
    "BatchMode=yes"
    "-o"
    "ConnectTimeout=5"
  ];
  servers = mapAttrs (
    name: h:
    let
      relay = h.wol.relay or null;
      address = selfLib.tailnet.fqdn name;
    in
    {
      inherit address;
      command = ssh ++ [ "fleet@${address}" ];
      # How this host wakes it: the relay sits on the target's LAN
      wake =
        if relay == null || (h.wol.macs or [ ]) == [ ] then
          null
        else if relay == host then
          [ "/run/current-system/sw/bin/wake-${name}" ]
        else
          ssh
          ++ [
            (selfLib.tailnet.fqdn relay)
            "wake-${name}"
          ];
    }
  ) others;

  client = python "fleet" ./client.py;

  # fleet-gateway: every server the client knows as one MCP server over HTTP
  gateway = python "fleet-gateway" ./gateway.py;
in
{
  options.my.fleet-actions = {
    actions = mkOption {
      type = types.attrsOf selfLib.actionType;
      default = { };
      description = ''
        What the fleet may ask this host to do, named `like_this`: the tools
        of this host's MCP server. Each is a fixed command; a caller chooses
        the tool and the values of its parameters and nothing else. Commands
        run as the `fleet` system user
      '';
    };

    server = mkOption {
      type = types.package;
      readOnly = true;
      default = server;
      description = "`actions-mcp ACTIONS.json NAME`: the MCP server for a set of actions, also used by modules/ai for a user's own";
    };

    client = mkOption {
      type = types.package;
      readOnly = true;
      default = client;
      description = "The `fleet` command: the MCP client for the fleet's servers";
    };

    gateway = {
      enable = mkEnableOption ''
        an MCP gateway on this host: the fleet's tools as one MCP server
        over HTTP on loopback, for clients that cannot start `ssh` themselves
        (the voice assistant)'';

      port = mkOption {
        type = types.port;
        default = 8765;
        description = "Loopback port; the server is at `/mcp`.";
      };

      user = mkOption {
        type = types.str;
        default = head (
          attrNames (
            filterAttrs (user: u: u ? ssh && (selfLib.accounts.${user}.admin or false)) (
              selfLib.hosts.${host}.users or { }
            )
          )
        );
        defaultText = literalExpression "the host's admin account with an SSH identity in the registry";
        description = ''
          The account the gateway runs as: one whose SSH identity the other
          hosts' `fleet` accounts accept (an admin identity of this host).
        '';
      };
    };
  };

  config = mkMerge [
    # The client where a user has the AI box (modules/ai), which is what
    # calls it; the servers are reached, they do not call
    (mkIf (selfLib.anyHomeUser config (user: user.my.ai.enable) || cfg.gateway.enable) {
      environment.systemPackages = [ client ];
      environment.etc."fleet/servers.json".text = builtins.toJSON servers;
    })

    # Every host with fleet sshd (registry `ssh.host`) serves, with no tools
    # when it declares no action. The fleet's admin identities on the other hosts may log in as
    # `fleet` and reach nothing but the server: no shell, no pty, no
    # forwarding
    (mkIf (config.services.openssh.enable && (selfLib.hosts.${host}.ssh.host or null) != null) {
      users.users.fleet = {
        isSystemUser = true;
        group = "fleet";
        shell = pkgs.bash;
        openssh.authorizedKeys.keys = map (key: "restrict,command=\"${serve}\" ${key}") (
          selfLib.sshPeerKeys (filter (peer: peer.host != host) selfLib.fleetPeers)
        );
      };
      users.groups.fleet = { };
    })

    # Loopback only and without a login: whoever can reach the port can call
    # every tool that does not ask for a confirmation
    (mkIf cfg.gateway.enable {
      systemd.services.fleet-gateway = {
        description = "MCP gateway for the fleet's action servers";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = [
          client
          pkgs.openssh
        ];
        serviceConfig = {
          ExecStart = "${getExe gateway} --port ${toString cfg.gateway.port}";
          User = cfg.gateway.user;
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
    })
  ];
}
