# SearXNG: a metasearch engine for the fleet's browsers. It asks the public
# engines on the clients' behalf, so those see this host and no cookies.
# Loopback only; the host puts a my.reverse-proxy vhost in front.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.search;
  secretEnv = "/var/lib/searx-secret/env";
in
{
  options.my.search = {
    enable = mkEnableOption "SearXNG metasearch instance";

    domain = mkOption {
      type = types.str;
      default = inputs.self.lib.search.domain;
      defaultText = literalExpression "lib.search.domain";
      description = "Public name the instance is served under (its `base_url`).";
    };

    port = mkOption {
      type = types.port;
      default = 8890;
      description = "Loopback port SearXNG listens on.";
    };

    settings = mkOption {
      type = types.attrsOf types.anything;
      default = { };
      example = literalExpression ''{ search.default_lang = "sv-SE"; }'';
      description = "Extra SearXNG settings, merged over this module's and upstream's defaults.";
    };
  };

  config = mkIf cfg.enable {
    services.searx = {
      enable = true;
      # The engines are scrapers of sites that keep changing; the release
      # channel's snapshot (months old) had every general engine failing.
      package = pkgs.unstable.searxng;
      environmentFile = secretEnv;
      settings = mkMerge [
        {
          general.instance_name = "Search";
          server = {
            bind_address = "127.0.0.1";
            inherit (cfg) port;
            base_url = "https://${cfg.domain}/";
            secret_key = "$SEARXNG_SECRET";
            # Reachable from the tailnet only, so no bot protection (and no
            # valkey for it)
            limiter = false;
            # Result thumbnails are fetched by this host, not by the browser
            image_proxy = true;
            # Queries in the URL: history, back button and bookmarks work
            method = "GET";
          };
          search = {
            safe_search = 0;
            autocomplete = "duckduckgo";
          };
          ui.static_use_hash = true;
          # 2026-10-25: most of Brave's results link to `http:///go/v1/...`
          # (its redirect links, host missing). Back on after a bump that
          # fixes the engine.
          engines = [
            {
              name = "brave";
              disabled = true;
            }
          ];
        }
        cfg.settings
      ];
    };

    # SearXNG signs image-proxy URLs and preferences with this key. It guards
    # nothing worth a sops entry: generate it once and keep it.
    systemd.services.searx-secret = {
      description = "Generate the SearXNG secret key";
      requiredBy = [ "searx-init.service" ];
      before = [ "searx-init.service" ];
      path = [ pkgs.openssl ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        StateDirectory = "searx-secret";
        StateDirectoryMode = "0700";
        UMask = "0077";
      };
      script = ''
        [ -s ${secretEnv} ] || echo "SEARXNG_SECRET=$(openssl rand -hex 32)" > ${secretEnv}
      '';
    };
  };
}
