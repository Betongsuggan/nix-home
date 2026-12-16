# The home voice assistant's hub: Home Assistant with its Assist pipeline,
# speech-to-text (Whisper) and text-to-speech (Piper) as Wyoming services
# next to it. Room nodes (ESPHome voice satellites) talk to Home Assistant;
# the browser and the phone app reach it through the reverse proxy.
# See SPEC.md
{
  config,
  lib,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.voice-assistant;
  selfLib = inputs.self.lib;

  languageType = types.submodule {
    options = {
      sttModel = mkOption {
        type = types.str;
        description = "Whisper model for this language: a faster-whisper name (`base`) or a Hugging Face repository in CTranslate2 format";
      };
      voice = mkOption {
        type = types.str;
        description = "Piper voice (https://rhasspy.github.io/piper-samples), downloaded on first start";
      };
      sttPort = mkOption {
        type = types.port;
        description = "Loopback port of this language's speech-to-text (Wyoming)";
      };
      ttsPort = mkOption {
        type = types.port;
        description = "Loopback port of this language's text-to-speech (Wyoming)";
      };
    };
  };
in
{
  options.my.voice-assistant = {
    enable = mkEnableOption "the home voice assistant's hub (Home Assistant, Whisper, Piper)";

    domain = mkOption {
      type = types.str;
      default = "assistant.${selfLib.domain}";
      defaultText = literalExpression ''"assistant.''${lib.domain}"'';
      description = ''
        FQDN of Home Assistant. Needs a public A record (HTTP-01 certificate)
        and a MagicDNS override to the host's tailnet IP; it only answers
        tailnet sources.
      '';
    };

    port = mkOption {
      type = types.port;
      default = 8123;
      description = "Loopback port of Home Assistant.";
    };

    languages = mkOption {
      type = types.attrsOf languageType;
      # Measured on controller (Intel N250, 2026-12-16): the base models
      # transcribe a short request in about 2 s, the small ones in 9 s
      default = {
        sv = {
          # Swedish fine-tune by the National Library of Sweden: gets a
          # sentence right where stock `base` does not
          sttModel = "KBLab/kb-whisper-base";
          voice = "sv_SE-nst-medium";
          sttPort = 10300;
          ttsPort = 10200;
        };
        en = {
          sttModel = "base";
          voice = "en_GB-alba-medium";
          sttPort = 10301;
          ttsPort = 10201;
        };
      };
      description = ''
        The languages the assistant listens and answers in, by Whisper
        language code. Each gets its own speech-to-text and text-to-speech
        service; an Assist pipeline in Home Assistant picks one pair.
      '';
    };

    backupPaths = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      default = [ config.services.home-assistant.configDir ];
      description = "What a backup of this host has to include.";
    };
  };

  config = mkIf cfg.enable {
    services.home-assistant = {
      enable = true;
      extraComponents = [
        # The onboarding and the usual frontend, history and app support
        "default_config"
        "met"
        "isal"
        # Voice: pipelines, the speech services below, room nodes
        "assist_pipeline"
        "wyoming"
        "esphome"
        # The language model (Ollama on the AI server) and the fleet's tools
        "ollama"
        "mcp"
        # Music and what the house already has
        "music_assistant"
        "radio_browser"
        "hue"
        "shelly"
      ];
      config = {
        default_config = { };
        homeassistant = {
          name = "Home";
          unit_system = "metric";
          time_zone = config.time.timeZone;
          country = "SE";
          external_url = "https://${cfg.domain}";
          internal_url = "https://${cfg.domain}";
        };
        http = {
          server_host = [ "127.0.0.1" ];
          server_port = cfg.port;
          use_x_forwarded_for = true;
          trusted_proxies = [ "127.0.0.1" ];
        };
        # Automations and scripts made in the UI live in the state directory
        "automation ui" = "!include automations.yaml";
        "script ui" = "!include scripts.yaml";
        "scene ui" = "!include scenes.yaml";
      };
    };

    # Home Assistant refuses to start when an included file is missing
    systemd.tmpfiles.rules =
      map (file: "f ${config.services.home-assistant.configDir}/${file} 0644 hass hass -")
        [
          "automations.yaml"
          "scripts.yaml"
          "scenes.yaml"
        ];

    services.wyoming.faster-whisper.servers = mapAttrs (language: l: {
      enable = true;
      inherit language;
      model = l.sttModel;
      device = "cpu";
      # Greedy decoding: half the time of the default beam on this CPU,
      # same text for short commands
      beamSize = 1;
      uri = "tcp://127.0.0.1:${toString l.sttPort}";
    }) cfg.languages;

    services.wyoming.piper.servers = mapAttrs (_: l: {
      enable = true;
      inherit (l) voice;
      uri = "tcp://127.0.0.1:${toString l.ttsPort}";
    }) cfg.languages;

    my.reverse-proxy = {
      domains = [ cfg.domain ];
      vhosts.voice-assistant = {
        inherit (cfg) domain;
        upstream = "http://127.0.0.1:${toString cfg.port}";
        extraConfig = selfLib.tailnet.nginxAllowOnly [ ];
      };
    };
  };
}
