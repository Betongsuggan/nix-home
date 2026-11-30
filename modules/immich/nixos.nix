# Immich: the photo and video library (phone backup, timeline, albums, face
# and semantic search). Wraps `services.immich` with a local PostgreSQL and
# Redis, and contributes its own my.reverse-proxy vhost, since the proxy
# limits (upload size, timeouts) belong to the application.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.immich;
in
{
  options.my.immich = {
    enable = mkEnableOption "Immich (photo and video library)";

    domain = mkOption {
      type = types.str;
      default = "photos.${inputs.self.lib.domain}";
      defaultText = literalExpression ''"photos.''${lib.domain}"'';
      description = ''
        Public FQDN. Needs a public A record (HTTP-01 certificate) and, for a
        tailnet-only instance, a MagicDNS override to the host's tailnet IP.
      '';
    };

    port = mkOption {
      type = types.port;
      default = 2283;
      description = "Loopback port of the Immich server.";
    };

    mediaLocation = mkOption {
      type = types.path;
      default = "/var/lib/immich";
      description = ''
        Where originals, thumbnails and transcodes live. `backupPaths` and
        `backupExcludes` are derived from it.
      '';
    };

    tailnetOnly = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Answer tailnet sources only. Phones then need the tailnet up to
        back up, and share links only work for tailnet members.
      '';
    };

    maxUploadSize = mkOption {
      type = types.str;
      default = "50G";
      description = "nginx `client_max_body_size`: the largest single video the phone may upload.";
    };

    storageTemplate = mkOption {
      type = types.str;
      default = "{{y}}/{{y}}-{{MM}}/{{filename}}";
      description = ''
        Path of each original under `<mediaLocation>/library/<user>/`, in
        Immich's template syntax. A readable tree keeps the files usable
        without Immich. Changing it moves every file on the next
        storage-template job.
      '';
    };

    machineLearning = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Run the machine-learning service (face recognition, semantic search)
        on this host's CPU. Slow on a small CPU during a bulk import, fine
        for the daily trickle.
      '';
    };

    settings = mkOption {
      type = types.attrsOf types.anything;
      default = { };
      example = literalExpression ''{ ffmpeg.transcode = "disabled"; }'';
      description = ''
        Extra Immich settings (its config file), merged over this module's.
        The config file replaces the admin UI's system settings: what is not
        set here stays at Immich's default and cannot be changed in the UI.
      '';
    };

    backupPaths = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      default = [ cfg.mediaLocation ];
      description = "What the host's backup must include. The database is the other half: add `services.immich.database.name` to `services.postgresqlBackup.databases`.";
    };

    backupExcludes = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      default = [
        "${cfg.mediaLocation}/thumbs"
        "${cfg.mediaLocation}/encoded-video"
      ];
      description = "Derived files Immich regenerates (thumbnails, transcodes); leave them out of the backup.";
    };
  };

  config = mkIf cfg.enable {
    services.immich = {
      enable = true;
      # NixOS 26.05 ships Immich 2.7, end of life and marked insecure
      # (CVE-2026-59258, CVE-2026-82272); 3.x is in nixos-unstable. The
      # release's module drives it unchanged (same options, same VectorChord).
      # Immich only migrates forwards: never point this at an older version.
      package = pkgs.unstable.immich;
      host = "127.0.0.1";
      inherit (cfg) port mediaLocation;
      machine-learning.enable = cfg.machineLearning;
      settings = mkMerge [
        {
          server.externalDomain = "https://${cfg.domain}";
          storageTemplate = {
            enabled = true;
            template = cfg.storageTemplate;
          };
          # The host dumps the database with services.postgresqlBackup, like
          # every other one; a second set of dumps inside mediaLocation would
          # only grow the backup
          backup.database.enabled = false;
        }
        cfg.settings
      ];
    };

    my.reverse-proxy = {
      domains = [ cfg.domain ];
      vhosts.immich = {
        inherit (cfg) domain;
        upstream = "http://127.0.0.1:${toString cfg.port}";
        extraConfig = ''
          client_max_body_size ${cfg.maxUploadSize};
          # Large uploads and long-running requests (video, bulk import)
          proxy_request_buffering off;
          proxy_read_timeout 600s;
          proxy_send_timeout 600s;
          send_timeout 600s;
        ''
        + optionalString cfg.tailnetOnly (inputs.self.lib.tailnet.nginxAllowOnly [ ]);
      };
    };

  };
}
