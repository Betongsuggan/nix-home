# atuin's sync server: end-to-end encrypted shell history shared by the
# fleet's shells (clients in home.nix). Loopback only; the host puts a
# my.reverse-proxy vhost in front, tailnet only.
{
  config,
  lib,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.atuin.server;
in
{
  options.my.atuin.server = {
    enable = mkEnableOption "the atuin sync server";

    domain = mkOption {
      type = types.str;
      default = inputs.self.lib.atuin.domain;
      defaultText = literalExpression "lib.atuin.domain";
      description = "Public name the server is reached under.";
    };

    port = mkOption {
      type = types.port;
      default = 8887;
      description = "Loopback port the server listens on.";
    };

    openRegistration = mkOption {
      type = types.bool;
      default = false;
      description = "Allow `atuin register`; on only until the fleet's accounts exist.";
    };
  };

  config = mkIf cfg.enable {
    # History is encrypted on the clients; the server stores opaque records
    # in the shared PostgreSQL (database `atuin`, peer auth over the socket)
    services.atuin = {
      enable = true;
      host = "127.0.0.1";
      inherit (cfg) port openRegistration;
      database.createLocally = true;
    };
  };
}
