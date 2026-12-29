# The home's devices and what they do together, on top of the Home Assistant
# that modules/voice-assistant runs: which device families it can talk to,
# and (as this grows) rooms, scenes and automations declared here instead of
# clicked. See SPEC.md
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.home-automation;
  operator = inputs.self.lib.operator;
  host = config.my.common.host;

  # ha-provision DECLARATION.json: sets up through Home Assistant's API what
  # its interface would otherwise be clicked for
  provision = pkgs.writers.writePython3Bin "ha-provision" {
    libraries = [ pkgs.python3Packages.aiohttp ];
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./provision.py);

  # custom_sentences/<language>/<name>.yaml (JSON is YAML)
  sentences = pkgs.linkFarm "ha-custom-sentences" (
    concatLists (
      mapAttrsToList (
        language: files:
        mapAttrsToList (name: content: {
          name = "${language}/${name}.yaml";
          path = pkgs.writeText "${name}.yaml" (builtins.toJSON ({ inherit language; } // content));
        }) files
      ) cfg.sentences
    )
  );

  declaration = pkgs.writeText "ha-provision.json" (
    builtins.toJSON {
      url = "http://127.0.0.1:${toString config.my.voice-assistant.port}";
      owner = {
        inherit (cfg.provision.owner) name username language;
        # Handed to the unit as a credential
        password_file = "/run/credentials/ha-provision.service/owner-password";
      };
      storage = "${config.services.home-assistant.configDir}/.storage";
      create_entries = cfg.provision.createEntries;
      inherit (cfg.provision) entries agents assistants;
      removed_entries = cfg.provision.removedEntries;
      inherit (cfg.provision) selects;
      secrets = mapAttrs (name: _: "/run/credentials/ha-provision.service/${name}") cfg.provision.secrets;
      expose_new = cfg.provision.exposeNew;
      exposed = cfg.provision.exposed;
      never_exposed = cfg.provision.neverExposed;
      inherit (cfg.provision) aliases;
    }
  );
in
{
  options.my.home-automation = {
    enable = mkEnableOption "the home's devices and automations in Home Assistant (needs my.voice-assistant on the same host)";

    provision = {
      enable = mkEnableOption ''
        setting up Home Assistant from this declaration on every start:
        `ha-provision` logs in as the owner (and creates that account on an
        empty instance) and applies what is declared here through the API'';

      owner = {
        name = mkOption {
          type = types.str;
          default = operator.displayName;
          defaultText = literalExpression "lib.operator.displayName";
          description = "The owner's display name.";
        };
        username = mkOption {
          type = types.str;
          default = operator.login;
          defaultText = literalExpression "lib.operator.login";
          description = "The owner's local login name; the same as at the identity provider, so that a login through it lands on this account.";
        };
        passwordFile = mkOption {
          type = types.str;
          default = config.sops.secrets."home-assistant-owner-password".path;
          defaultText = literalExpression ''config.sops.secrets."home-assistant-owner-password".path'';
          description = "File with the owner's local password. By default from the vault: `services/home-assistant/owner-password` in the host's secrets file.";
        };
        language = mkOption {
          type = types.str;
          default = "sv";
          description = "Interface language given to a newly created owner.";
        };
      };

      entries = mkOption {
        type = types.listOf (
          types.submodule {
            options = {
              domain = mkOption {
                type = types.str;
                description = "The integration, as in `integrations`.";
              };
              match = mkOption {
                type = types.attrsOf (types.either types.str types.int);
                description = "What tells this entry from others of the integration: fields of its stored data (host and port, a URL). An entry that has them exists already.";
              };
              steps = mkOption {
                type = types.either (types.listOf types.attrs) (types.attrsOf types.attrs);
                description = "The answers to the integration's setup dialogue: a list, one attrset per page in order, or an attrset by page name for a dialogue whose pages vary (Shelly first lists discovered devices, when there are any). A value `{ secret = \"name\"; }` is read from `secrets.<name>`.";
              };
              optional = mkOption {
                type = types.bool;
                default = false;
                description = "For a device that is often switched off: not being able to set it up is reported, without the run counting as failed.";
              };
            };
          }
        );
        default = [ ];
        description = ''
          Integrations set up in Home Assistant (config entries) that
          `ha-provision` creates when they are missing, by answering the
          integration's own setup dialogue. Existing entries are never
          changed or removed.
        '';
      };

      agents = mkOption {
        type = types.listOf types.attrs;
        default = [ ];
        description = ''
          Conversation agents of a language model server: `{ name; entry =
          { domain; match; }; tools = [ names as the interface shows them ];
          settings = { model; prompt; … }; }`. Created when missing and kept
          equal to this. `modules/voice-assistant` declares its own.
        '';
      };

      assistants = mkOption {
        type = types.listOf types.attrs;
        default = [ ];
        description = ''
          Voice assistants (pipelines): `{ name; preferred; stt; tts; agent;
          settings; }`, with `stt`/`tts` naming an entry by `{ domain; match;
          }` and `agent` an agent by `{ name; entry; }` (null: Home
          Assistant's own). Matched by name, created when missing and kept
          equal to this. `modules/voice-assistant` declares its own.
        '';
      };

      selects = mkOption {
        type = types.attrsOf types.str;
        default = { };
        example = {
          "select.kitchen_assistant" = "Svenska";
        };
        description = "Dropdown choices of devices (`select` entities: a room node's assistant, its wake word), kept at the declared option.";
      };

      dryRun = mkOption {
        type = types.bool;
        default = false;
        description = "Only report what would change (`journalctl -u ha-provision`); change nothing. For the first run of a new part of the declaration against a setup made by hand.";
      };

      removedEntries = mkOption {
        type = types.listOf types.attrs;
        default = [ ];
        example = [
          {
            domain = "ollama";
            match.url = "http://127.0.0.1:11434";
          }
        ];
        description = ''
          Entries (`{ domain; match; }`) that are deleted when they exist:
          how an entry is replaced, for example by one with a new address.
          Done last, and only when everything before went through, so the
          old one stays if its replacement could not be set up.
        '';
      };

      createEntries = mkOption {
        type = types.bool;
        default = true;
        description = "Create missing entries. Off: they are only reported (`journalctl -u ha-provision`), to check a declaration against entries made by hand before it may add anything.";
      };

      secrets = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Files with secrets that `entries` steps refer to by name.";
      };

      exposeNew = mkOption {
        type = types.bool;
        default = false;
        description = "Whether Home Assistant hands new lights, switches, players and the like to the assistant by itself. Off: only what is exposed deliberately.";
      };

      exposed = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [
          "calendar.*"
          "script.play_music"
        ];
        description = "Entities (ids or globs) the assistant may see and use. They are exposed whenever they exist; what is not listed is left as it is.";
      };

      neverExposed = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Entities (ids or globs) hidden from the assistant on every start, whatever was clicked. Wins over `exposed`.";
      };

      aliases = mkOption {
        type = types.attrsOf (types.listOf types.str);
        default = { };
        example = {
          "media_player.kitchen" = [ "köket" ];
        };
        description = "Names people say for an entity, added to the ones it has.";
      };
    };

    location = mkOption {
      type = types.nullOr (
        types.submodule {
          options = {
            latitude = mkOption { type = types.float; };
            longitude = mkOption { type = types.float; };
          };
        }
      );
      default = null;
      example = {
        latitude = 59.33;
        longitude = 18.07;
      };
      description = "Where the home is, as precisely as the weather forecast and the sun's times need (a town is enough; this is in the repository). Sets Home Assistant's location and the SMHI forecast.";
    };

    priceArea = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "SE3";
      description = "Nord Pool price area; with it the hourly electricity price is in Home Assistant.";
    };

    plugs = mkOption {
      type = types.attrsOf types.str;
      default = mapAttrs (_: plug: plug.address) (
        filterAttrs (_: plug: plug.owner != host) inputs.self.lib.plugs
      );
      defaultText = literalExpression "the registry's Shelly plugs, without the one this host is powered through";
      description = "Shelly plugs in Home Assistant (switch and power), by name → address. The plug of the host Home Assistant runs on is left out: something that can switch it can cut its own power.";
    };

    # The printers' server (Prusa Connect Local, modules/printing-3d) through
    # Prusa's own integration: state, progress, file, temperatures
    printer = {
      url = mkOption {
        type = types.nullOr types.str;
        default =
          let
            connect = config.my.printing-3d.connect;
          in
          if connect.enable then "http://127.0.0.1:${toString connect.port}" else null;
        defaultText = literalExpression "Prusa Connect Local on this host (my.printing-3d.connect), on loopback";
        description = "Address of the Prusa Connect Local server.";
      };

      tokenFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "File with an API credential of the server (`pcl_…`, made in its Settings → API credentials, scope operate). With it the server and its printers are declared in Home Assistant.";
      };
    };

    automations = mkOption {
      type = types.attrsOf types.attrs;
      default = { };
      example = literalExpression ''
        {
          print_finished = {
            alias = "Say when a print is done";
            triggers = [ { trigger = "state"; entity_id = "sensor.printer"; to = "finished"; } ];
            actions = [ (config.my.home-automation.announce "The print is done") ];
          };
        }
      '';
      description = ''
        The home's automations, by id: Home Assistant automations written as
        Nix attrsets (`triggers`, `conditions`, `actions`, as in its YAML).
        They run in Home Assistant with no language model involved. The
        automations of a particular home belong in its host's files.
      '';
    };

    sentences = mkOption {
      type = types.attrsOf (types.attrsOf types.attrs);
      default = { };
      example = literalExpression ''
        {
          sv.timers = {
            intents.HassStartTimer.data = [ { sentences = [ "ställ [en] timer på <timer_duration>" ]; } ];
          };
        }
      '';
      description = ''
        More ways of saying what Home Assistant understands by itself:
        language → file name → the content of a custom sentences file
        (`intents`, `lists`, `expansion_rules`; the language's own rules such
        as `<timer_duration>` can be used). They are preferred over the
        built-in sentences and need no language model.
      '';
    };

    announce = mkOption {
      type = types.functionTo types.attrs;
      readOnly = true;
      default = message: {
        action = "script.announce";
        data = { inherit message; };
      };
      description = "`announce \"text or template\"`: the action that says something in the home, for use in `automations`.";
    };

    integrations = mkOption {
      type = types.listOf types.str;
      default = [
        # Lamps, rooms and scenes of the Hue bridge (local API)
        "hue"
        # Shelly plugs: switch and power
        "shelly"
        # The TV (webOS, local pairing); the 3D printer comes through Prusa
        # Connect Local, a custom component (customComponents below)
        "webostv"
        # The robot vacuum over its local protocol (device token)
        "xiaomi_miio"
        # Phones: presence and notifications
        "mobile_app"
        # Weather, the hourly electricity price, the Nextcloud calendar
        "smhi"
        "nordpool"
        "caldav"
        # Zigbee sensors arrive over MQTT (Zigbee2MQTT)
        "mqtt"
        "wake_on_lan"
      ];
      description = ''
        Home Assistant integrations built in for the home's devices
        (`services.home-assistant.extraComponents`). Listing one makes it
        available; the device itself is then added in Home Assistant's
        interface, where its pairing secret is kept.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.my.voice-assistant.enable;
        message = "my.home-automation builds on the Home Assistant of my.voice-assistant, which is off on this host";
      }
    ];

    # The declared sentences as Home Assistant's custom_sentences directory.
    # They are read when a language is first used, so a change restarts it
    systemd.tmpfiles.rules = [
      "L+ ${config.services.home-assistant.configDir}/custom_sentences - - - - ${sentences}"
    ];
    systemd.services.home-assistant.restartTriggers = [ sentences ];

    sops.secrets."home-assistant-owner-password" = mkIf cfg.provision.enable {
      key = "services/home-assistant/owner-password";
    };

    # After every start of Home Assistant, and when the declaration changes
    systemd.services.ha-provision = mkIf cfg.provision.enable {
      description = "Set up Home Assistant from its declaration";
      # With Home Assistant, and by itself when a rebuild adds or changes
      # it while Home Assistant keeps running
      wantedBy = [
        "home-assistant.service"
        "multi-user.target"
      ];
      after = [ "home-assistant.service" ];
      partOf = [ "home-assistant.service" ];
      restartTriggers = [ declaration ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${getExe provision} ${declaration}${optionalString cfg.provision.dryRun " --dry-run"}";
        LoadCredential = [
          "owner-password:${cfg.provision.owner.passwordFile}"
        ]
        ++ mapAttrsToList (name: file: "${name}:${file}") cfg.provision.secrets;
        # As Home Assistant's own user: which entries exist is only told
        # by its state files, which nobody else may read
        User = "hass";
      };
    };

    # The devices and services that need no pairing: declared here, set up
    # by ha-provision
    my.home-automation.provision.entries =
      optional (cfg.location != null) {
        domain = "smhi";
        match = { };
        steps = [ { location = cfg.location; } ];
      }
      ++ optional (cfg.priceArea != null) {
        domain = "nordpool";
        match = { };
        steps = [
          {
            areas = [ cfg.priceArea ];
            currency = "SEK";
          }
        ];
      }
      ++ mapAttrsToList (_: address: rec {
        domain = "shelly";
        match.host = address;
        # By page: with Bluetooth on the host the dialogue first lists the
        # devices it has discovered, and "manual" is the way past that list
        steps = {
          user.device = "manual";
          user_manual = {
            host = address;
            port = 80;
          };
        };
        # A plug may be unplugged
        optional = true;
      }) cfg.plugs
      ++ optional (cfg.printer.url != null && cfg.printer.tokenFile != null) {
        domain = "prusa_connect";
        match.url = cfg.printer.url;
        # Its dialogue: where the server runs (a menu), its address, how to
        # sign in (a menu), the token
        steps = {
          user.next_step_id = "external";
          external.url = cfg.printer.url;
          auth.next_step_id = "token";
          token.token.secret = "prusa-connect-token";
        };
      };

    # The printer's PrusaLink entry, replaced by the server's (2026-12-29)
    my.home-automation.provision.removedEntries = optional (cfg.printer.tokenFile != null) {
      domain = "prusalink";
      match.host = "http://${inputs.self.lib.devices.prusa-core-one.address}";
    };

    my.home-automation.provision.secrets = mkIf (cfg.printer.tokenFile != null) {
      prusa-connect-token = cfg.printer.tokenFile;
    };

    services.home-assistant.config = {
      automation = mapAttrsToList (
        id: automation:
        {
          inherit id;
          alias = id;
          mode = "single";
        }
        // automation
      ) cfg.automations;

      # How the home says something: aloud on every room node, and as a
      # notice in Home Assistant, so that it is not lost when nobody hears it
      script.announce = {
        alias = "Announce";
        description = "Say a message in the home";
        icon = "mdi:bullhorn";
        mode = "queued";
        fields.message = {
          name = "Message";
          description = "What to say";
          required = true;
          selector.text = { };
        };
        sequence =
          optional (config.my.voice-assistant.satellites != [ ]) {
            action = "assist_satellite.announce";
            target.entity_id = config.my.voice-assistant.satellites;
            data.message = "{{ message }}";
            continue_on_error = true;
          }
          ++ [
            {
              action = "persistent_notification.create";
              data = {
                title = "Hemmet";
                message = "{{ message }}";
              };
            }
          ];
      };
    };

    services.home-assistant.config.homeassistant = mkIf (cfg.location != null) {
      inherit (cfg.location) latitude longitude;
    };

    services.home-assistant = {
      # caldav needs urllib3-future, whose test suite fails in nixpkgs 26.05
      # (one gzip test); built without its tests, for Home Assistant's
      # Python packages only
      package = pkgs.home-assistant.override {
        packageOverrides = _: previous: {
          urllib3-future = previous.urllib3-future.overridePythonAttrs (_: {
            doCheck = false;
          });
        };
      };
      extraComponents = cfg.integrations;
      # Lamps that follow the day: colour temperature and brightness by the
      # sun, per room
      customComponents = [
        pkgs.home-assistant-custom-components.adaptive_lighting
      ]
      # The printers through their server (Prusa's integration, not in nixpkgs)
      ++ optional (cfg.printer.url != null) (pkgs.callPackage ./prusa-connect-integration.nix { });
    };
  };
}
