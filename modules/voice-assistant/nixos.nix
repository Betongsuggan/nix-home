# The home voice assistant's hub: Home Assistant with its Assist pipeline,
# speech-to-text (Whisper) and text-to-speech (Piper) as Wyoming services
# next to it. Room nodes (ESPHome voice satellites) talk to Home Assistant;
# the browser and the phone app reach it through the reverse proxy.
# See SPEC.md
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.voice-assistant;
  selfLib = inputs.self.lib;

  # speech-router: a Wyoming speech-to-text service that prefers a remote
  # whisper.cpp server and falls back to the local one
  speechRouter = pkgs.writers.writePython3Bin "speech-router" {
    libraries = with pkgs.python3Packages; [
      wyoming
      # Speaker recognition
      sherpa-onnx
      numpy
    ];
    flakeIgnore = [
      "E501"
      "W503"
      # black's slice spacing (`samples[i : i + frame]`)
      "E203"
    ];
  } (builtins.readFile ./speech-router.py);

  # Who is speaking (speechRouter.speakers): where the voiceprints are, and
  # the webhook over which the router tells Home Assistant
  speakersDir = "/var/lib/speech-router/voices";
  speakerWebhook = "speech-router-speaker";

  # speakers enrol NAME [N] | list | forget NAME: the voiceprints people
  # have enrolled. Enrolling means the next N requests spoken to the
  # assistant are taken as that person's voice
  speakersCommand = pkgs.writeShellApplication {
    name = "speakers";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      dir=${speakersDir}
      if [ "$(id -u)" != 0 ]; then
        echo "speakers: run it with sudo (the voiceprints belong to the speech router)" >&2
        exit 1
      fi
      case "''${1:-list}" in
        enrol)
          name=''${2:?speakers enrol NAME [REQUESTS]}
          case "$name" in
            *[!a-z0-9_-]*) echo "speakers: a name is lower-case letters, digits, - and _" >&2; exit 1 ;;
          esac
          install -d -o speech-router -g speech-router -m 0750 "$dir"
          echo "$name ''${3:-8}" >"$dir/enrol"
          chown speech-router:speech-router "$dir/enrol"
          echo "The next ''${3:-8} requests spoken to the assistant are enrolled as $name's voice."
          echo "Say ordinary sentences of a few seconds each, from where you usually stand."
          ;;
        list)
          for file in "$dir"/*.json; do
            [ -e "$file" ] || { echo "nobody is enrolled"; break; }
            echo "$(basename "$file" .json): $(jq length "$file") voiceprints"
          done
          [ ! -e "$dir/enrol" ] || echo "enrolling: $(cat "$dir/enrol") (name, requests left)"
          ;;
        forget)
          rm -f "$dir/''${2:?speakers forget NAME}.json" "$dir/enrol"
          echo "forgotten: $2"
          ;;
        *)
          echo "usage: speakers enrol NAME [REQUESTS] | list | forget NAME" >&2
          exit 1
          ;;
      esac
    '';
  };

  # With the router in front, the local service moves aside and the router
  # takes the language's port: Home Assistant keeps talking to the same one
  localSttPort = l: if cfg.speechRouter.enable then l.sttPort + 10 else l.sttPort;
  # The same for the voice: with a remote voice for a language, the router
  # takes the language's port and Piper moves aside
  localTtsPort = language: l: if cfg.ttsRouter.remotes ? ${language} then l.ttsPort + 10 else l.ttsPort;

  ttsRouter = pkgs.writers.writePython3Bin "tts-router" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./tts-router.py);

  # This host's place on the home LAN (registry), where the room nodes are
  lan = selfLib.hosts.${config.my.common.host}.lan or null;

  # ytmusic-play-check: asks yt-dlp for the audio of one track, the way Music
  # Assistant's YouTube Music provider does, and files a Deck card when that
  # fails twice. Exits non-zero then, so the unit shows as failed as well
  playCheck =
    let
      check = cfg.music.playCheck;
      deck = "${config.home-manager.users.${check.user}.home.path}/bin/deck";
      title = "YouTube Music cannot play (yt-dlp)";
    in
    pkgs.writeShellApplication {
      name = "ytmusic-play-check";
      runtimeInputs = [
        (pkgs.musicPkgs.python3.withPackages (p: [
          p.yt-dlp
          p.yt-dlp-ejs
          p.bgutil-ytdlp-pot-provider
        ]))
        # yt-dlp solves YouTube's player challenges with it
        pkgs.musicPkgs.deno
        pkgs.coreutils
        pkgs.curl
        pkgs.jq
      ];
      text = ''
        play() {
          python -m yt_dlp --no-warnings --simulate --format bestaudio \
            --extractor-args "youtubepot-bgutilhttp:base_url=http://127.0.0.1:${toString cfg.music.poTokenServer.port}" \
            --print "%(format_id)s %(acodec)s" \
            ${escapeShellArg "https://music.youtube.com/watch?v=${check.track}"} 2>&1
        }

        # Without a network there is nothing to conclude about yt-dlp
        if ! curl -sf -m 10 -o /dev/null https://www.youtube.com/generate_204; then
          echo "YouTube is not reachable; not checked"
          exit 0
        fi

        if output=$(play) || { sleep 120; output=$(play); }; then
          echo "plays: $output"
          exit 0
        fi
        echo "$output"

        if ${deck} board ${escapeShellArg check.board} --json \
          | jq -e --arg title ${escapeShellArg title} \
            'any(.[]; .title != "Done" and any(.cards[]?; .title == $title and (.archived | not)))' >/dev/null; then
          echo "a card is already open"
          exit 1
        fi
        {
          echo "The daily check on $(uname -n) could not get the audio of a YouTube track, twice, with the yt-dlp that Music Assistant uses ($(python -m yt_dlp --version)). YouTube has most likely changed its player again."
          echo
          echo "Fix: \`nix flake update nixpkgs-music\` in nix-home, rebuild this host, then \`systemctl start ytmusic-play-check\`. If the newest yt-dlp still fails, wait for its next release; radio and podcasts are not affected."
          echo
          echo '```'
          tail -n 15 <<<"$output"
          echo '```'
        } | ${deck} add ${escapeShellArg check.board} ${escapeShellArg check.stack} ${escapeShellArg title} -d - -l ${escapeShellArg check.label}
        exit 1
      '';
    };

  # How the declared setup (modules/home-automation) names two of this
  # module's entries
  wyomingEntry = port: {
    domain = "wyoming";
    match = {
      host = "127.0.0.1";
      inherit port;
    };
  };
  ollamaEntry = {
    domain = "ollama";
    match.url = cfg.llmUrl;
  };

  # A room node's entities in Home Assistant. The Voice Preview Edition
  # names itself after the last six digits of its MAC address, and the
  # entity ids follow from that name; a node only needs its MAC here
  nodeEntities =
    node:
    let
      id = "home_assistant_voice_${substring 6 6 (toLower (replaceStrings [ ":" ] [ "" ] node.mac))}";
    in
    {
      satellite = "assist_satellite.${id}_assist_satellite";
      assistant = "select.${id}_assistant";
      wakeWord = "select.${id}_wake_word";
      player = "media_player.${id}_media_player";
    };
  nodePlayers = mapAttrsToList (_: node: (nodeEntities node).player) cfg.nodes;
  # A node that is also a speaker (`speaker`, a name in `music.speakers`):
  # its satellite entity → the player its own requests play on
  nodeSpeakers = mapAttrs' (
    _: node: nameValuePair (nodeEntities node).satellite cfg.music.speakers.${node.speaker}
  ) (filterAttrs (_: node: node ? speaker && cfg.music.speakers ? ${node.speaker}) cfg.nodes);
  # A node whose music plays on a speaker of its own (the Denon in the
  # kitchen) and not on itself: while it listens and answers, that speaker
  # is turned down so the reply on the node is heard, and back up after.
  # The node ducks its own player by itself, so that case is left out. A
  # volume command given in between is kept: the step it made is added to
  # the level from before
  musicDucking = mapAttrs' (
    name: node:
    let
      inherit (nodeEntities node) satellite;
      speaker = cfg.music.speakers.${node.speaker};
      level = "(state_attr(${builtins.toJSON speaker}, 'volume_level') | float(0))";
    in
    nameValuePair "music_duck_${name}" {
      alias = "Musik: sänk ${node.speaker} medan ${name} svarar";
      mode = "single";
      triggers = [
        {
          trigger = "state";
          entity_id = satellite;
          from = "idle";
        }
      ];
      conditions = [
        {
          condition = "state";
          entity_id = speaker;
          state = "playing";
        }
      ];
      actions = [
        {
          variables = {
            before = "{{ ${level} }}";
            ducked = "{{ (${level} * 0.3) | round(2) }}";
          };
        }
        {
          action = "media_player.volume_set";
          target.entity_id = speaker;
          data.volume_level = "{{ ducked }}";
        }
        {
          wait_template = "{{ is_state(${builtins.toJSON satellite}, 'idle') }}";
          timeout.minutes = 2;
          continue_on_timeout = true;
        }
        {
          action = "media_player.volume_set";
          target.entity_id = speaker;
          data.volume_level = "{{ [[before + ${level} - ducked, 1] | min, 0] | max }}";
        }
      ];
    }
  ) (
    filterAttrs (
      _: node:
      node ? speaker
      && cfg.music.speakers ? ${node.speaker}
      && !(hasPrefix (nodeEntities node).player cfg.music.speakers.${node.speaker})
    ) cfg.nodes
  );
  # The speaker of the node that is asking (its satellite is busy with this
  # very request), as a Jinja expression; none when no node is
  askingSpeaker = ''${builtins.toJSON nodeSpeakers}.get(${builtins.toJSON (attrNames nodeSpeakers)} | select("is_state", "processing") | first | default(""))'';

  # "Nästa låt", "pausa", "höj volymen": said in many ways, and a language
  # model is slow and unsure with them, so they are sentences Home Assistant
  # recognises itself. They act on the asking node's speaker if it has
  # music, else on a speaker that has, else on the asking one
  musicControl =
    let
      target = ''
        {%- set here = ${askingSpeaker} -%}
        {%- set active = ${builtins.toJSON (unique (attrValues cfg.music.speakers))} | select("is_state", ["playing", "paused"]) | list -%}
        {{ here if here in active else (active | first | default(here or ${builtins.toJSON cfg.music.defaultSpeaker}, true)) }}'';
      volume = step: {
        action = "media_player.volume_set";
        data.volume_level = "{{ [[(state_attr(player, 'volume_level') | float(0.3)) + ${step}, 1] | min, 0] | max }}";
      };
      commands = {
        next = {
          alias = "Musik: nästa låt";
          sentences = [
            "[(spela|byt till|byta till|hoppa till|ta)] nästa [(låt|låten|spår|spåret|sång|sången)] [tack]"
            "(hoppa över|skippa|byt|byta) [(den här|denna)] [(låt|låten|sång|sången)] [tack]"
            "[play] [the] next [(song|track)] [please]"
            "skip [(this|the)] [(song|track)] [please]"
          ];
          do.action = "media_player.media_next_track";
        };
        previous = {
          alias = "Musik: förra låten";
          sentences = [
            "[(spela|byt till|byta till|gå till|ta)] (förra|föregående) [(låt|låten|spår|spåret|sång|sången)] [tack]"
            "[play] [the] previous [(song|track)] [please]"
          ];
          do.action = "media_player.media_previous_track";
        };
        pause = {
          alias = "Musik: pausa";
          sentences = [
            "pausa [(musiken|låten)] [tack]"
            "pause [the music] [please]"
          ];
          do.action = "media_player.media_pause";
        };
        resume = {
          alias = "Musik: fortsätt";
          sentences = [
            "(fortsätt|fortsätta) [(spela|spela musik|spela musiken|musiken)] [tack]"
            "(resume|continue) [(the music|playing)] [please]"
          ];
          do.action = "media_player.media_play";
        };
        stop = {
          alias = "Musik: stoppa";
          sentences = [
            "(stoppa|stäng av|stänga av) (musiken|låten) [tack]"
            "(sluta|sluta att) spela [(musik|musiken|låten)] [tack]"
            "(stop|turn off) the music [please]"
          ];
          do.action = "media_player.media_stop";
        };
        louder = {
          alias = "Musik: höj volymen";
          sentences = [
            "((höj|höja) [volymen]|högre [volym]|skruva upp [volymen]) [lite] [tack]"
            "(louder|volume up|turn it up|turn up the volume) [please]"
          ];
          do = volume "0.15";
        };
        quieter = {
          alias = "Musik: sänk volymen";
          sentences = [
            "((sänk|sänka) [volymen]|lägre [volym]|skruva ner [volymen]) [lite] [tack]"
            "(quieter|volume down|turn it down|turn down the volume) [please]"
          ];
          do = volume "-0.15";
        };
      };
    in
    mapAttrs' (
      name: command:
      nameValuePair "music_${name}" {
        inherit (command) alias;
        mode = "queued";
        triggers = [
          {
            trigger = "conversation";
            # Asked politely or not
            command = map (
              sentence: "[(kan du|skulle du kunna|can you|could you|please)] ${sentence}"
            ) command.sentences;
          }
        ];
        actions = [
          { variables.player = target; }
          (command.do // { target.entity_id = "{{ player }}"; })
          # Nothing is said: the music changing is the answer
          { set_conversation_response = ""; }
        ];
      }
    ) commands;

  # "Spela lite musik", "spela P3", "spela podden …": the requests to play
  # that say what kind of thing they want, recognised by Home Assistant
  # itself and handed to the same script the model calls. Before, every one
  # went to the language model, so none worked while its host was away or
  # hung (2026-12-28: "spela lite musik" failed after 60 s, desktop hung).
  # Every trigger sentence that matches fires, so each has a prefix of its
  # own and none is a bare "spela {media}" (that would also fire on "spela
  # nästa låt"); a request without a kind ("spela Kent") still goes to the
  # model, which tells a song from a station
  musicPlay =
    let
      polite =
        sentence: "[(kan du|skulle du kunna|jag vill|can you|could you|please|i want to)] ${sentence}";
      play = "(spela|sätt på|sätta på|lyssna på|starta)";
      kinds = {
        mix = optionals (cfg.music.defaultMix != null) [
          "${play} [(lite|någon|en|nån)] musik [tack]"
          "(play|put on) [some] music [please]"
        ];
        radio = [
          "${play} (radio|radion|radiokanalen|radiostationen|kanalen) {media} [tack]"
          "(play|put on) [the] (radio|radio station|station) {media} [please]"
        ];
        podcast = [
          "${play} (podden|podcasten|podcast|poddradion) {media} [tack]"
          "(play|put on) [the] podcast {media} [please]"
        ];
        artist = [
          "${play} [(musik|låtar|något|nåt)] (av|med) {media} [tack]"
          "(play|put on) [(music|songs|something)] by {media} [please]"
        ];
      };
    in
    {
      music_play = {
        alias = "Musik: spela";
        mode = "queued";
        triggers =
          mapAttrsToList (kind: sentences: {
            trigger = "conversation";
            id = kind;
            command = map polite sentences;
          }) (filterAttrs (_: s: s != [ ]) kinds)
          # A station by its name alone ("spela P3"): one trigger each, the
          # name is its id
          ++ map (station: {
            trigger = "conversation";
            id = "station:${station}";
            command = map polite [
              "${play} ${station} [tack]"
              "(play|put on) ${station} [please]"
            ];
          }) cfg.music.radioStations;
        actions = [
          {
            variables = {
              kind = "{{ 'radio' if trigger.id.startswith('station:') else trigger.id }}";
              media = "{{ trigger.id[8:] if trigger.id.startswith('station:') else trigger.slots.media | default('') }}";
            };
          }
          {
            action = "script.play_music";
            data = {
              media = "{{ media }}";
              media_type = "{{ kind }}";
            };
          }
          # The music starts a few seconds later; one word says it was heard
          {
            set_conversation_response = "{{ 'Okay.' if trigger.sentence is match('(?i)(can you |could you |please |i want to )?(play|put on)') else 'Okej.' }}";
          }
        ];
      };
    };

  # ma-provision DECLARATION.json: sets up through Music Assistant's API what
  # its interface would otherwise be clicked for
  musicProvision = pkgs.writers.writePython3Bin "ma-provision" {
    libraries = [ pkgs.python3Packages.aiohttp ];
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./ma-provision.py);

  musicDeclaration = pkgs.writeText "ma-provision.json" (
    builtins.toJSON {
      url = "http://127.0.0.1:${toString cfg.music.port}";
      admin = {
        username = cfg.music.provision.admin;
        password_file = "/run/credentials/ma-provision.service/admin-password";
      };
      secrets = { };
      public_url = "https://${cfg.music.domain}";
      home_assistant =
        if cfg.music.provision.linkHomeAssistant then
          {
            url = "http://127.0.0.1:${toString cfg.port}";
            public_url = "https://${cfg.domain}";
            inherit (config.my.home-automation.provision.owner) username;
            password_file = "/run/credentials/ma-provision.service/home-assistant-owner-password";
          }
        else
          null;
      # The addresses it hands out in links: its name, never the LAN address
      # and port it finds by itself, which are closed from outside this host
      core.webserver = {
        base_url = "https://${cfg.music.domain}";
        external_url = "https://${cfg.music.domain}";
      };
      providers =
        map
          (domain: {
            inherit domain;
            values = { };
          })
          (
            cfg.music.provision.sources
            # The kinds of the declared players (Google Cast, ...): found on
            # the network by themselves once the provider is there
            ++ unique (mapAttrsToList (_: player: player.provider) cfg.music.players)
          )
        # The room nodes as Music Assistant's players: it takes them in
        # from Home Assistant by entity
        ++ optional (cfg.music.provision.linkHomeAssistant && cfg.nodes != { }) {
          domain = "hass_players";
          values.players = nodePlayers;
        };
      provider_settings =
        optionalAttrs (cfg.music.provision.linkHomeAssistant && cfg.nodes != { }) {
          hass_players.players = nodePlayers;
        }
        // cfg.music.provision.providerSettings;
      # ... and hands each back to Home Assistant as a player of its own,
      # which is what the play tool plays on
      player_settings =
        listToAttrs (map (player: nameValuePair player { expose_player_to_ha = true; }) nodePlayers)
        // mapAttrs' (_: player: nameValuePair player.id player.settings) cfg.music.players;
      # Of these kinds, only what is declared stays a player
      only_declared = cfg.music.provision.onlyDeclared;
    }
  );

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
      voiceFiles = mkOption {
        type = types.nullOr types.package;
        default = null;
        description = "A directory with `<voice>.onnx` and `<voice>.onnx.json`, for a voice this version of wyoming-piper does not know by name (its list of voices is built in) and so cannot download itself.";
      };
      sttPort = mkOption {
        type = types.port;
        description = "Loopback port of this language's speech-to-text (Wyoming)";
      };
      ttsPort = mkOption {
        type = types.port;
        description = "Loopback port of this language's text-to-speech (Wyoming)";
      };
      assistant = mkOption {
        type = types.str;
        description = "Name of this language's voice assistant in Home Assistant.";
      };
      wakeWord = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "Hey Jarvis";
        description = "The wake word that calls this language's assistant on a room node, as the node offers it (the Voice Preview Edition: Okay Nabu, Hey Jarvis, Hey Mycroft). A node has two wake word slots: its own language takes the first, the next language with a wake word the second.";
      };
      ttsLanguage = mkOption {
        type = types.str;
        description = "The voice's language as Piper names it (`sv_SE`).";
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
          voice = "sv_SE-alma-medium";
          # Newer than wyoming-piper 2.2.2's list of voices: fetched here
          voiceFiles = pkgs.linkFarm "piper-sv_SE-alma-medium" (
            mapAttrsToList
              (name: hash: {
                inherit name;
                path = pkgs.fetchurl {
                  url = "https://huggingface.co/rhasspy/piper-voices/resolve/main/sv/sv_SE/alma/medium/${name}";
                  inherit hash;
                };
              })
              {
                "sv_SE-alma-medium.onnx" = "sha256-91RV62r+sdueKQXVvX5BFa/NNxDg05m2pAmBdm0y/tw=";
                "sv_SE-alma-medium.onnx.json" = "sha256-aSQ4CJL3aa+pL8ayj/kdVYaQ1/tOPvjL+CHO+tyPOP4=";
              }
          );
          assistant = "Svenska";
          wakeWord = "Hey Jarvis";
          ttsLanguage = "sv_SE";
          sttPort = 10300;
          ttsPort = 10200;
        };
        en = {
          sttModel = "base";
          voice = "en_US-kristin-medium";
          assistant = "English";
          wakeWord = "Hey Mycroft";
          ttsLanguage = "en_US";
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

    music = {
      enable = mkEnableOption ''
        Music Assistant next to Home Assistant: one library over radio,
        podcasts and streaming services, playing to the room nodes'';

      domain = mkOption {
        type = types.str;
        default = "music.${selfLib.domain}";
        defaultText = literalExpression ''"music.''${lib.domain}"'';
        description = "FQDN of Music Assistant's own interface; tailnet sources only. Needs a public A record and a MagicDNS override like `domain`.";
      };

      port = mkOption {
        type = types.port;
        default = 8095;
        description = "Port of Music Assistant's interface and API (its own default).";
      };

      streamPort = mkOption {
        type = types.port;
        default = 8097;
        description = "Port the players fetch their audio from (Music Assistant's default); opened on the LAN side for the room nodes.";
      };

      poTokenServer = {
        enable = mkOption {
          type = types.bool;
          default = elem "ytmusic" cfg.music.providers;
          defaultText = literalExpression ''elem "ytmusic" cfg.music.providers'';
          description = ''
            The token server the YouTube Music provider cannot be set up
            without (bgutil-ytdlp-pot-provider), as a container on loopback.
            Not packaged in nixpkgs; this is the upstream image.
          '';
        };

        image = mkOption {
          type = types.str;
          # The version of the yt-dlp plugin in Music Assistant's Python
          # environment (bgutil-ytdlp-pot-provider 2.0.2); bump them together
          default = "docker.io/brainicism/bgutil-ytdlp-pot-provider:2.0.2@sha256:d7d34108b76e52c7d3b575fe9e797e4bf41c1b2a08f80c5292eff6f851ce8472";
          description = "The container image, pinned by digest.";
        };

        port = mkOption {
          type = types.port;
          default = 4416;
          description = "Loopback port; the provider's default is `http://127.0.0.1:4416`.";
        };
      };

      speakers = mkOption {
        type = types.attrsOf types.str;
        default = { };
        example = {
          "köket" = "media_player.kitchen";
        };
        description = ''
          The speakers music can be asked for on: the name people say (lower
          case) → the media player entity of Music Assistant in Home
          Assistant. The play tool offers exactly these names.
        '';
      };

      defaultSpeaker = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Media player entity used when a request names no speaker.";
      };

      players = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = {
              provider = mkOption {
                type = types.str;
                example = "chromecast";
                description = "The kind of player, as Music Assistant names the provider that finds it. It is built in and set up, and its other players are switched off (`provision.onlyDeclared`).";
              };
              id = mkOption {
                type = types.str;
                example = "8297455f-4b6e-3479-56aa-bbc156d7735d";
                description = "What Music Assistant knows the device by: for Google Cast its Cast UUID (`ssdp_udn` in `http://<address>:8008/setup/eureka_info`). A device that is not Google's own is shown as a player with an id made up on the spot; it is found by this one.";
              };
              settings = mkOption {
                type = types.attrsOf types.anything;
                default = {
                  expose_player_to_ha = true;
                };
                description = "Settings kept on the player. A setting of the device's own kind, on a player that only wraps it, is written `<id>||protocol||<key>`.";
              };
            };
          }
        );
        default = { };
        description = ''
          Speakers that Music Assistant finds on the network by itself
          (Google Cast, ...), by a name of your choosing. Such a provider has
          no list of what it may take in: every device of its kind becomes a
          player. Declaring one here builds the provider in, sets it up, keeps
          the player's settings and switches every other player of that kind
          off. The entity it gets in Home Assistant is known once it has
          appeared; that is what `speakers` names.
        '';
      };

      radioStations = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [
          "P3"
          "Bandit Rock"
        ];
        description = ''
          Radio stations the household asks for by name. They are named in
          the play tool's description, so that the language model asks for
          a radio station and not for a song of that name.
        '';
      };

      provision = {
        enable = mkEnableOption ''
          setting up Music Assistant from this declaration after every
          start: `ma-provision` logs in as its admin (and creates that
          account on an empty instance) and applies the addresses it gives
          out and the sources and plugins that need no interactive login'';

        admin = mkOption {
          type = types.str;
          default = selfLib.operator.login;
          defaultText = literalExpression "lib.operator.login";
          description = "Login name of Music Assistant's admin.";
        };

        adminPasswordFile = mkOption {
          type = types.str;
          default = config.sops.secrets."music-assistant-admin-password".path;
          defaultText = literalExpression ''config.sops.secrets."music-assistant-admin-password".path'';
          description = "File with the admin's password. By default from the vault: `services/music-assistant/admin-password` in the host's secrets file.";
        };

        onlyDeclared = mkOption {
          type = types.listOf types.str;
          default = unique (mapAttrsToList (_: player: player.provider) cfg.music.players);
          defaultText = literalExpression "the providers of `music.players`";
          description = ''
            Providers of which only the declared players (`music.players`,
            the room nodes) stay switched on: any other player of theirs is
            switched off when it is seen. A device that turns up between two
            runs is a player of Music Assistant until the next one; the
            assistant never reaches it, since what it may use is a list of
            its own.
          '';
        };

        providerSettings = mkOption {
          type = types.attrsOf (types.attrsOf types.anything);
          default = { };
          example = literalExpression ''{ heos.ip_address = "192.168.50.231"; }'';
          description = ''
            Settings of providers by domain, kept equal to this after every
            run (`ma-provision`), as the provider names them. E.g. the
            address of a HEOS speaker, for when mDNS does not find it.
          '';
        };

        sources = mkOption {
          type = types.listOf types.str;
          default = [ "radiobrowser" ];
          description = "Music sources and plugins that are set up without any input (radio, podcast search), by provider name; each has to be in `music.providers`. YouTube Music is not one of them: its login is a cookie pasted by hand.";
        };

        linkHomeAssistant = mkOption {
          type = types.bool;
          default = config.my.home-automation.provision.enable;
          defaultText = literalExpression "config.my.home-automation.provision.enable";
          description = ''
            Link the two when they are not: Music Assistant's Home
            Assistant plugin (the room nodes as its players) and Home
            Assistant's Music Assistant integration, each with an access
            token of the other side made for it. Uses the owner account of
            `my.home-automation.provision`.
          '';
        };

        dryRun = mkOption {
          type = types.bool;
          default = false;
          description = "Only report what would change (`journalctl -u ma-provision`).";
        };
      };

      defaultMix = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "My Supermix";
        description = ''
          The playlist that plays, shuffled, when someone asks for music
          without saying which ("play some music"): its name as Music
          Assistant lists it, or its URI. null: no such default.
        '';
      };

      playCheck = {
        enable = mkEnableOption ''
          a daily check that YouTube Music can still be played, with the
          same yt-dlp, solver and token server Music Assistant uses, and a
          Deck card when it cannot: YouTube changes its player every few
          weeks and playback then fails until yt-dlp is updated'';

        user = mkOption {
          type = types.str;
          description = "The account the check runs as; it files the card with that user's `deck` (`my.deck`).";
        };

        board = mkOption {
          type = types.str;
          default = "nix-home";
          description = "Deck board for the card.";
        };

        stack = mkOption {
          type = types.str;
          default = "To do";
          description = "Stack on that board.";
        };

        label = mkOption {
          type = types.str;
          default = "health";
          description = "Label put on the card; it has to exist on the board.";
        };

        track = mkOption {
          type = types.str;
          # The track Music Assistant itself uses for its Premium check
          default = "dQw4w9WgXcQ";
          description = "YouTube video id of the track that is asked for.";
        };
      };

      providers = mkOption {
        type = types.listOf types.str;
        default = [
          "builtin"
          # Home Assistant, and its media players (the room nodes) as players
          "hass"
          "hass_players"
          "radiobrowser"
          "itunes_podcasts"
          "podcastfeed"
          "ytmusic"
          # Metadata and artwork
          "musicbrainz"
          "coverartarchive"
          "theaudiodb"
          "fanarttv"
          "sync_group"
          "universal_group"
          # Music Assistant starts its own player protocol by default and logs
          # an error on every start without it
          "sendspin"
        ];
        description = "Music Assistant providers whose dependencies are installed (`services.music-assistant.providers`); a provider is then added in its interface.";
      };
    };

    nodes = mkOption {
      type = types.attrsOf (types.attrsOf types.str);
      default = selfLib.voiceNodes;
      defaultText = literalExpression "lib.voiceNodes";
      description = ''
        The room nodes (ESPHome voice satellites) on the home LAN, by name,
        each with its DHCP-reserved `address`. Home Assistant connects out
        to a node, but a node fetches what it should say from Home
        Assistant: these addresses are let through to the vhost, and the
        LAN's resolver answers `domain` with this host's LAN address.
      '';
    };

    ttsRouter.remotes = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = {
        sv = "desktop.example.net:10210";
      };
      description = ''
        Per language, a remote text-to-speech service (Wyoming, `host:port`)
        that is preferred over this host's Piper whenever it answers: a
        better voice on a machine that may be asleep
        (`my.ai-server.swedishVoice`). Home Assistant keeps talking to the
        language's `ttsPort` and knows only the Piper voice by name; the
        remote speaks with its own.
      '';
    };

    speechRouter = {
      enable = mkEnableOption ''
        sending speech-to-text to a remote whisper.cpp server whenever it
        answers (a machine with a graphics card that may be asleep), and to
        this host's own Whisper otherwise'';

      remote = mkOption {
        type = types.str;
        example = "http://desktop.example.net:8010/inference";
        description = "Inference URL of the remote `whisper-server` (`my.ai-server.gpuStt`).";
      };

      remotes = mkOption {
        type = types.attrsOf types.str;
        default = { };
        example = {
          sv = "http://desktop.example.net:8011/inference";
        };
        description = "Per language, another inference URL than `remote`: a `whisper-server` with a model of that language's own (`my.ai-server.gpuStt.languages`).";
      };

      wake = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = ''
          Command that wakes the remote's host. Run in the background when a
          request finds it down (at most every two minutes), so the request
          is answered locally and the next one finds it up.
        '';
      };

      speakers = {
        enable = mkEnableOption ''
          working out who is speaking: the router compares each request's
          voice with the voiceprints people have enrolled (`speakers enrol
          <name>`) and tells Home Assistant (`sensor.speaker`). A convenience
          for choosing whose calendar or music, never a proof of identity'';

        model = mkOption {
          type = types.package;
          default = pkgs.fetchurl {
            url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx";
            hash = "sha256-mNr5vPHIq/PbN0/sTCel7afFhwW7PxgNBXsIWnKoi7U=";
          };
          defaultText = literalExpression "3D-Speaker CAM++ (VoxCeleb, 16 kHz) from sherpa-onnx's model releases";
          description = "The speaker-embedding model (ONNX, as sherpa-onnx takes them). About 28 MB; a voiceprint takes a few hundredths of a second on a CPU.";
        };

        threshold = mkOption {
          type = types.float;
          default = 0.6;
          description = "Similarity (0 to 1) from which a voice counts as an enrolled person's; below it the speaker is `unknown`. With synthetic voices the same voice scored 0.70-0.85, another enrolled one up to 0.37 and a stranger up to 0.49 (2026-12-17); to be set from real voices.";
        };
      };
    };

    sso = {
      enable = mkOption {
        type = types.bool;
        default = config.my.sso.enable;
        defaultText = literalExpression "config.my.sso.enable";
        description = ''
          Log in to Home Assistant through the identity provider (`my.sso`),
          with the community `auth_oidc` integration. Accounts are created
          on first login; the local login stays as the way in when this
          breaks.
        '';
      };

      clientId = mkOption {
        type = types.str;
        default = "home-assistant";
        description = "Kanidm OAuth2 client id. A public client (PKCE), so there is no secret.";
      };

      adminGroup = mkOption {
        type = types.str;
        default = "homeassistant_admins";
        description = "Kanidm group whose members are Home Assistant administrators; everyone else who logs in is a regular user.";
      };

      admins = mkOption {
        type = types.listOf types.str;
        default = [ selfLib.operator.login ];
        defaultText = literalExpression "[ lib.operator.login ]";
        description = "Persons put into `adminGroup`.";
      };
    };

    preferredLanguage = mkOption {
      type = types.str;
      default = "sv";
      description = "The language whose assistant is the default one.";
    };

    agent = {
      name = mkOption {
        type = types.str;
        default = "Ollama Conversation";
        description = "Name of the language model's conversation agent in Home Assistant (its own default name).";
      };

      model = mkOption {
        type = types.str;
        default = "gemma4:12b";
        description = "The Ollama model. gemma4:12b calls the play tool reliably and keeps to Swedish, where qwen3.5:9b answered in Norwegian and claimed actions it had not taken (2026-12-16).";
      };

      think = mkOption {
        type = types.bool;
        default = false;
        description = "Whether the model reasons before it answers. Off: left unset, gemma4 thinks by default, which made each step of a request generate 150-600 tokens where 15-60 do (measured 2026-12-17: several seconds per step, and a request is often two to five steps). On gives better answers to questions of fact at that price.";
      };

      tools = mkOption {
        type = types.listOf types.str;
        default = [ "Assist" ] ++ optional config.my.fleet-actions.gateway.enable "fleet";
        defaultText = literalExpression ''[ "Assist" ] ++ optional config.my.fleet-actions.gateway.enable "fleet"'';
        description = "The tool sets the model gets, by the name Home Assistant shows: `Assist` (the home, exposed scripts) and the fleet's MCP server.";
      };

      instructions = mkOption {
        type = types.lines;
        default = ''
          You are a voice assistant for Home Assistant.
          Answer questions about the world truthfully.
          Answer in plain text. Keep it simple and to the point.
          Your answer is spoken aloud. Write it the way a person would say it: whole sentences, no lists, no dashes or other symbols, no abbreviations, and times as "klockan tio" or "at ten".
          To play anything, use the Play music tool. It starts the music a few seconds after your answer: answer in a few words that you are putting it on
          For the next or previous song, pausing, resuming, stopping and the volume, use the media tools (HassMediaNext, HassMediaPrevious, HassMediaPause, HassMediaUnpause, HassSetVolume) on the speaker that is playing.
          Never say that something is done unless a tool call did it. If no tool fits, say that you cannot do it.
          For a timer, an alarm or a reminder in some time from now ("om 20 sekunder", "in ten minutes"), start a timer with the HassStartTimer tool. An alarm or reminder at a time of day is not possible: say so.
        '';
        description = "The model's instructions: Home Assistant's default three lines, then the household's own.";
      };
    };

    llmUrl = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "http://127.0.0.1:11434";
      description = "Address of the Ollama server the assistant's language model runs on, as Home Assistant reaches it.";
    };

    satellites = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      default = mapAttrsToList (_: node: (nodeEntities node).satellite) cfg.nodes;
      description = "The room nodes as Home Assistant entities (`assist_satellite.…`): what an announcement is spoken on.";
    };

    backupPaths = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      default = [
        config.services.home-assistant.configDir
      ]
      # DynamicUser: the state is under /var/lib/private
      ++ optional cfg.music.enable "/var/lib/private/music-assistant"
      ++ optional (cfg.speechRouter.enable && cfg.speechRouter.speakers.enable) "/var/lib/speech-router";
      # Enrolled voices cannot be declared: they are recordings of people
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
        # Music; the home's own devices are in modules/home-automation
        "music_assistant"
        "radio_browser"
      ]
      # Only there to carry the setting that turns the speech cache off
      # (see `tts` below)
      ++ optional (cfg.ttsRouter.remotes != { }) "marytts";
      config = {
        default_config = { };
        # Home Assistant keeps every short spoken answer on disk and plays
        # the file the next time the same words are asked for. With two
        # voices behind one service that file is whoever spoke first:
        # "Okej." in the fallback voice for ever, with the better one awake
        # (2026-12-17). The router keeps them instead, per voice. Home
        # Assistant's cache is switched off with what Home Assistant
        # calls its legacy options, which are only read from the first
        # `tts:` platform entry: MaryTTS is that entry and nothing else (an
        # engine that points at a server nobody runs). In memory an answer
        # is kept for a minute, the shortest allowed
        tts = mkIf (cfg.ttsRouter.remotes != { }) [
          {
            platform = "marytts";
            cache = false;
            time_memory = 60;
          }
        ];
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
        # Login through Kanidm. The role comes from a claim of its own
        # (`ha_role`, mapped from the admin group below) rather than from
        # Kanidm's group names, which carry the domain
        auth_oidc = mkIf cfg.sso.enable {
          client_id = cfg.sso.clientId;
          discovery_url = "${config.my.sso.issuerFor cfg.sso.clientId}/.well-known/openid-configuration";
          display_name = "Kanidm";
          # Kanidm signs with ES256; the integration assumes RS256
          id_token_signing_alg = "ES256";
          features = {
            # An SSO login lands on the Home Assistant user of the same
            # name: the owner made during onboarding is the operator
            automatic_user_linking = true;
            automatic_person_creation = true;
            # Behind nginx: the callback URL is https whatever the
            # loopback request looks like
            force_https = true;
          };
          claims.groups = "ha_role";
          roles.admin = "admin";
        };
        # What the language model calls to play something: Home Assistant's
        # own play intent knows tracks, albums and artists but no radio
        # stations or podcasts. A script exposed to Assist is a tool of the
        # model, with these fields as its parameters
        script = mkIf cfg.music.enable {
          play_music = {
            alias = "Play music";
            description = "Play music, a radio station or a podcast on a speaker. Use this for every request to play or listen to something.";
            icon = "mdi:music";
            mode = "queued";
            fields = {
              media = {
                name = "Media";
                description = "What to play, as the user said it: the name of a song, album, artist, playlist, radio station or podcast. Leave empty for `mix`";
                required = false;
                selector.text = { };
              };
              media_type = {
                name = "Media type";
                description = "The kind of thing asked for. `radio` for a radio station or channel${
                  optionalString (cfg.music.radioStations != [ ]) (
                    " (these are radio stations: " + concatStringsSep ", " cfg.music.radioStations + ")"
                  )
                }, `podcast` for a podcast, `artist` when only an artist is named, `track` for a song${
                  optionalString (
                    cfg.music.defaultMix != null
                  ) ", `mix` when the user just wants music and names nothing in particular"
                }";
                required = true;
                selector.select.options = [
                  "track"
                  "album"
                  "artist"
                  "playlist"
                  "radio"
                  "podcast"
                ]
                ++ optional (cfg.music.defaultMix != null) "mix";
              };
              # By name, not by entity: the model is told the names of the
              # exposed entities but never their ids
              speaker = {
                name = "Speaker";
                description = "Where to play: the speaker or room the user named. Leave empty when none was named";
                required = false;
                selector.select.options = attrNames cfg.music.speakers;
              };
            };
            # The speaker that was named; else the one of the room node that
            # is asking (its satellite is busy with this very request); else
            # the default
            variables.player = "{{ ${builtins.toJSON cfg.music.speakers}.get(speaker | default('', true) | lower) or ${builtins.toJSON nodeSpeakers}.get(${builtins.toJSON (attrNames nodeSpeakers)} | select('is_state', 'processing') | first | default('')) or ${builtins.toJSON cfg.music.defaultSpeaker} }}";
            # Handed on and not waited for: finding the music takes seconds
            # (five for a playlist at YouTube Music), and the answer is
            # spoken first. The price is that the model is not told when
            # nothing was found
            sequence = [
              {
                action = "script.turn_on";
                target.entity_id = "script.play_music_start";
                data.variables = {
                  player = "{{ player }}";
                  media = "{{ media | default('', true) }}";
                  media_type = "{{ media_type }}";
                };
              }
            ];
          };
          # The playing itself; not a tool of the model
          play_music_start = {
            alias = "Play music (start)";
            mode = "queued";
            sequence = [
              {
                # The household's own mix starts at a random place
                action = "media_player.shuffle_set";
                target.entity_id = "{{ player }}";
                data.shuffle = "{{ media_type == 'mix' }}";
              }
              {
                action = "music_assistant.play_media";
                target.entity_id = "{{ player }}";
                data = {
                  media_id = "{{ ${builtins.toJSON cfg.music.defaultMix} if media_type == 'mix' else media }}";
                  media_type = "{{ 'playlist' if media_type == 'mix' else media_type }}";
                };
              }
            ];
          };
        };
        # Automations and scripts made in the UI live in the state directory
        "automation ui" = "!include automations.yaml";
        "script ui" = "!include scripts.yaml";
        # Who spoke last, as the speech router tells it over a webhook that
        # only this host can call: `sensor.speaker` is a person's name or
        # `unknown`, with how sure it was and when
        template = mkIf (cfg.speechRouter.enable && cfg.speechRouter.speakers.enable) [
          {
            triggers = [
              {
                trigger = "webhook";
                webhook_id = speakerWebhook;
                local_only = true;
                allowed_methods = [ "POST" ];
              }
            ];
            sensor = [
              {
                name = "Speaker";
                unique_id = "voice_assistant_speaker";
                icon = "mdi:account-voice";
                state = "{{ trigger.json.speaker }}";
                attributes = {
                  score = "{{ trigger.json.score }}";
                  heard_at = "{{ now().isoformat() }}";
                };
              }
            ];
          }
        ];
        # A request that reaches the language model finds its host awake:
        # woken the moment a room node hears its wake word, while the
        # request is still being spoken
        shell_command = mkIf (cfg.speechRouter.wake != [ ]) {
          wake_ai_host = escapeShellArgs cfg.speechRouter.wake;
        };
        automation = mkIf (cfg.speechRouter.wake != [ ]) [
          {
            id = "wake_ai_host_on_wake_word";
            alias = "Wake the AI host when a room node starts listening";
            mode = "single";
            triggers = [
              {
                trigger = "template";
                value_template = "{{ states.assist_satellite | selectattr('state', 'eq', 'listening') | list | count > 0 }}";
              }
            ];
            actions = [ { action = "shell_command.wake_ai_host"; } ];
          }
        ];
        "scene ui" = "!include scenes.yaml";
      };
    };

    # What the interface would be clicked for, when Home Assistant is set up
    # from a declaration (modules/home-automation): the speech services,
    # the language model's server and the fleet's tools
    my.home-automation.provision.entries =
      concatLists (
        mapAttrsToList (
          _: l:
          map
            (port: rec {
              domain = "wyoming";
              match = {
                host = "127.0.0.1";
                inherit port;
              };
              steps = [ match ];
            })
            [
              l.sttPort
              l.ttsPort
            ]
        ) cfg.languages
      )
      ++ optional config.my.fleet-actions.gateway.enable rec {
        domain = "mcp";
        match.url = "http://127.0.0.1:${toString config.my.fleet-actions.gateway.port}/mcp";
        steps = [ match ];
      }
      ++ optional (cfg.llmUrl != null) rec {
        domain = "ollama";
        match.url = cfg.llmUrl;
        steps = [ match ];
      }
      ++ mapAttrsToList (_: node: rec {
        domain = "esphome";
        match = {
          host = node.address;
          port = 6053;
        };
        steps = [ match ];
      }) cfg.nodes;

    # Timers, the way people ask for them. Home Assistant's own Swedish
    # sentences know only "sätt/starta en timer på …"; with "om" ("sätt en
    # timer om tio minuter") the request matched its *delayed command*
    # sentence ("<do something> om <time>") instead: no timer, nothing
    # rings, and ten minutes later "sätt en timer" is run as a command
    # (2026-12-17). English has the same trap with "in". These are
    # preferred over the built-in ones; a mishearing of "sätt" as "sett"
    # is taken too
    my.home-automation.sentences = {
      sv.timers = {
        intents.HassStartTimer.data = [
          {
            sentences = [
              "<timer_ask> [(en|ett)] <timer_word> [(på|om|i|för)] <timer_duration>"
              "<timer_ask> [(en|ett)] <timer_duration>[s] <timer_word>"
              "<timer_word> [(på|om|i|för)] <timer_duration>"
              "(väck mig|säg till|påminn mig) om <timer_duration>"
            ];
          }
        ];
        expansion_rules = {
          timer_word = "(timer[n]|tajmer[n]|äggklocka[n]|tidur[et]|alarm[et]|larm[et]|nedräkning[en])";
          timer_ask = "[(kan du|skulle du kunna|jag vill|jag skulle vilja|jag har|vi vill)] (starta|sätt|sätta|sett|satt|ställ|ställa|ställt|ha|skapa|lägg|lägga)";
        };
      };
      en.timers = {
        intents.HassStartTimer.data = [
          {
            sentences = [
              "<timer_ask> [(a|an|the)] <timer_word> [(for|in|of)] <timer_duration>"
              "<timer_word> [(for|in|of)] <timer_duration>"
              "(wake me|remind me|tell me) in <timer_duration>"
            ];
          }
        ];
        expansion_rules = {
          timer_word = "(timer|alarm|countdown)";
          timer_ask = "[(can you|could you|please|i want to|i would like to)] (start|set|create|have|put on)";
        };
      };
    };

    my.home-automation.provision.agents = optional (cfg.llmUrl != null) {
      inherit (cfg.agent) name tools;
      entry = ollamaEntry;
      settings = {
        inherit (cfg.agent) model think;
        # The instructions are a template, rendered for each conversation.
        # Who is speaking is said only for a request spoken at a node just
        # now: the sensor keeps the last speaker, who did not type in a chat
        prompt =
          removeSuffix "\n" cfg.agent.instructions
          + optionalString (cfg.speechRouter.enable && cfg.speechRouter.speakers.enable) (
            "\n"
            + ''{% if llm_context.device_id and states('sensor.speaker') not in ['unknown', 'unavailable'] and (now() - (state_attr('sensor.speaker', 'heard_at') | as_datetime(now() - timedelta(hours=1)))).total_seconds() < 30 %}The person speaking is {{ states('sensor.speaker') | capitalize }}, recognised by voice.{% endif %}''
          );
      };
    };

    my.home-automation.automations = mkMerge [
      (mkIf (cfg.music.enable && cfg.music.speakers != { }) musicControl)
      (mkIf cfg.music.enable musicPlay)
      (mkIf cfg.music.enable musicDucking)
      # "Vem är jag?": answered from what the speech router heard, with no
      # language model, so it also shows whether recognition works
      (mkIf (cfg.speechRouter.enable && cfg.speechRouter.speakers.enable) {
        who_is_speaking = {
          alias = "Vem är det som pratar";
          triggers = [
            {
              trigger = "conversation";
              command = [
                "[(kan du (berätta|säga)|vet du)] vem (är jag|jag är) [tack]"
                "[(kan du (berätta|säga)|vet du)] vem [(är det|det är)] [som] (pratar|talar) [(nu|med dig)] [tack]"
                "(känner du igen|vet du vem det är som|hör du vem) [(mig|min röst)] [(pratar|talar)]"
                "[(can you tell me|do you know)] who (am i|i am)"
                "[(can you tell me|do you know)] who [(is|this is)] (speaking|talking) [now]"
                "do you (recognise|recognize) (me|my voice)"
              ];
            }
          ];
          actions = [
            {
              set_conversation_response = ''
                {%- set english = trigger.sentence | lower is search('who|recogni') -%}
                {%- set name = states('sensor.speaker') -%}
                {%- if name in ['unknown', 'unavailable'] -%}
                {{ "I don't recognise your voice." if english else 'Jag känner inte igen din röst.' }}
                {%- else -%}
                {{ ('You are ' if english else 'Du är ') ~ (name | capitalize) ~ '.' }}
                {%- endif -%}'';
            }
          ];
        };
      })
    ];

    # A registered node: its connection, and which assistant and wake word
    # it uses. Home Assistant connects out to it (ESPHome's API port)
    # A node has two slots, each a wake word and the assistant it calls: the
    # node's own language takes the first, the next language with a wake
    # word the second ("Hey Jarvis" in Swedish, "Hey Mycroft" in English).
    # The node's `wakeWord` overrides the first slot's wake word
    my.home-automation.provision.selects = mkMerge (
      mapAttrsToList (
        _: node:
        let
          entities = nodeEntities node;
          own = node.language or cfg.preferredLanguage;
          second = findFirst (language: language != own && cfg.languages.${language}.wakeWord != null) null (
            attrNames cfg.languages
          );
          wakeWord = node.wakeWord or cfg.languages.${own}.wakeWord;
        in
        { ${entities.assistant} = cfg.languages.${own}.assistant; }
        // optionalAttrs (wakeWord != null) { ${entities.wakeWord} = wakeWord; }
        // optionalAttrs (second != null) {
          "${entities.assistant}_2" = cfg.languages.${second}.assistant;
          "${entities.wakeWord}_2" = cfg.languages.${second}.wakeWord;
        }
      ) cfg.nodes
    );

    my.home-automation.provision.assistants = mapAttrsToList (language: l: {
      name = l.assistant;
      preferred = language == cfg.preferredLanguage;
      stt = wyomingEntry l.sttPort;
      tts = wyomingEntry l.ttsPort;
      agent =
        if cfg.llmUrl == null then
          null
        else
          {
            inherit (cfg.agent) name;
            entry = ollamaEntry;
          };
      settings = {
        inherit language;
        # A language model answers in any language; Home Assistant's own
        # agent only in the assistant's
        conversation_language = if cfg.llmUrl == null then language else "*";
        stt_language = language;
        tts_language = l.ttsLanguage;
        tts_voice = l.voice;
        # Timers, lights and the like never wait for the model
        prefer_local_intents = true;
      };
    }) cfg.languages;

    services.home-assistant.customComponents = optional cfg.sso.enable pkgs.home-assistant-custom-components.auth_oidc;

    # The consumer owns its registration at the identity provider: the
    # client, the role group and who is in it
    my.sso = mkIf cfg.sso.enable {
      clients.${cfg.sso.clientId} = {
        displayName = "Home Assistant";
        redirectUrls = [ "https://${cfg.domain}/auth/oidc/callback" ];
        landing = "https://${cfg.domain}/";
        public = true;
        # The integration asks for `groups`; Kanidm only hands out scopes
        # that are granted outright, not the supplementary ones
        scopes = [
          "openid"
          "profile"
          "email"
          "groups"
        ];
        settings.claimMaps.ha_role = {
          joinType = "array";
          valuesByGroup.${cfg.sso.adminGroup} = [ "admin" ];
        };
      };
      groups = [ cfg.sso.adminGroup ];
      persons = genAttrs cfg.sso.admins (_: {
        groups = [ cfg.sso.adminGroup ];
      });
    };

    assertions = [
      {
        assertion = all (node: node ? speaker -> cfg.music.speakers ? ${node.speaker}) (attrValues cfg.nodes);
        message = "a voice node's `speaker` must be a name in my.voice-assistant.music.speakers";
      }
      {
        assertion =
          (cfg.music.enable && cfg.music.playCheck.enable)
          -> (config.home-manager.users.${cfg.music.playCheck.user}.my.deck.enable or false);
        message = "my.voice-assistant.music.playCheck files its card with the `deck` of ${cfg.music.playCheck.user}, who needs my.deck.enable";
      }
      {
        assertion = cfg.sso.enable -> config.my.sso.enable;
        message = "my.voice-assistant.sso needs my.sso on the same host (the client, group and role claim are provisioned there)";
      }
    ];

    # Home Assistant refuses to start when an included file is missing
    systemd.tmpfiles.rules =
      map (file: "f ${config.services.home-assistant.configDir}/${file} 0644 hass hass -")
        [
          "automations.yaml"
          "scripts.yaml"
          "scenes.yaml"
        ]
      # What the speech cache had kept
      ++ optional (
        cfg.ttsRouter.remotes != { }
      ) "R ${config.services.home-assistant.configDir}/tts - - - - -";

    services.wyoming.faster-whisper.servers = mapAttrs (language: l: {
      enable = true;
      inherit language;
      model = l.sttModel;
      device = "cpu";
      # Greedy decoding: half the time of the default beam on this CPU,
      # same text for short commands
      beamSize = 1;
      uri = "tcp://127.0.0.1:${toString (localSttPort l)}";
    }) cfg.languages;

    systemd.services = mkMerge [
      (mapAttrs' (
        language: remote:
        nameValuePair "tts-router-${language}" {
          description = "Text-to-speech router (${language})";
          wantedBy = [ "multi-user.target" ];
          after = [ "wyoming-piper-${language}.service" ];
          serviceConfig = {
            ExecStart = escapeShellArgs [
              (getExe ttsRouter)
              "--listen"
              "127.0.0.1:${toString cfg.languages.${language}.ttsPort}"
              "--local"
              "127.0.0.1:${toString (localTtsPort language cfg.languages.${language})}"
              "--remote"
              remote
              # Short answers in the remote voice, kept for the next time
              "--cache"
              "/var/cache/tts-router-${language}"
            ];
            DynamicUser = true;
            CacheDirectory = "tts-router-${language}";
            Restart = "on-failure";
            RestartSec = 5;
          };
        }
      ) cfg.ttsRouter.remotes)
      # After every start of Music Assistant, and when the declaration changes
      (mkIf (cfg.music.enable && cfg.music.provision.enable) {
        ma-provision = {
          description = "Set up Music Assistant from its declaration";
          wantedBy = [
            "music-assistant.service"
            "multi-user.target"
          ];
          # The link needs Home Assistant with its owner in place
          after = [
            "music-assistant.service"
            "ha-provision.service"
          ];
          partOf = [ "music-assistant.service" ];
          restartTriggers = [ musicDeclaration ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${getExe musicProvision} ${musicDeclaration}${optionalString cfg.music.provision.dryRun " --dry-run"}";
            LoadCredential = [
              "admin-password:${cfg.music.provision.adminPasswordFile}"
            ]
            ++ optional cfg.music.provision.linkHomeAssistant "home-assistant-owner-password:${config.my.home-automation.provision.owner.passwordFile}";
            DynamicUser = true;
          };
        };
      })
      (mkIf (cfg.music.enable && cfg.music.playCheck.enable) {
        ytmusic-play-check = {
          description = "Check that YouTube Music can be played";
          after = [
            "network-online.target"
            "podman-ytmusic-po-token.service"
          ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = getExe playCheck;
            User = cfg.music.playCheck.user;
          };
        };
      })
      (mkIf cfg.speechRouter.enable (
        mapAttrs' (
          language: l:
          nameValuePair "speech-router-${language}" {
            description = "Speech-to-text router (${language})";
            wantedBy = [ "multi-user.target" ];
            after = [ "wyoming-faster-whisper-${language}.service" ];
            serviceConfig = {
              ExecStart = escapeShellArgs (
                [
                  (getExe speechRouter)
                  "--uri"
                  "tcp://127.0.0.1:${toString l.sttPort}"
                  "--local"
                  "tcp://127.0.0.1:${toString (localSttPort l)}"
                  "--remote"
                  (cfg.speechRouter.remotes.${language} or cfg.speechRouter.remote)
                  "--language"
                  language
                ]
                ++ optionals cfg.speechRouter.speakers.enable [
                  "--speaker-model"
                  "${cfg.speechRouter.speakers.model}"
                  "--speakers-dir"
                  speakersDir
                  "--speaker-threshold"
                  (toString cfg.speechRouter.speakers.threshold)
                  "--speaker-webhook"
                  "http://127.0.0.1:${toString cfg.port}/api/webhook/${speakerWebhook}"
                ]
                # Last: everything after --wake is the command
                ++ optionals (cfg.speechRouter.wake != [ ]) ([ "--wake" ] ++ cfg.speechRouter.wake)
              );
              # One account for the routers of all languages: they share the
              # enrolled voiceprints
              User = "speech-router";
              Group = "speech-router";
              StateDirectory = "speech-router";
              StateDirectoryMode = "0750";
              Restart = "on-failure";
              RestartSec = 5;
            };
          }
        ) cfg.languages
      ))
    ];

    users.users.speech-router = mkIf cfg.speechRouter.enable {
      isSystemUser = true;
      group = "speech-router";
    };
    users.groups.speech-router = mkIf cfg.speechRouter.enable { };

    environment.systemPackages = optional (
      cfg.speechRouter.enable && cfg.speechRouter.speakers.enable
    ) speakersCommand;

    sops.secrets."music-assistant-admin-password" =
      mkIf (cfg.music.enable && cfg.music.provision.enable)
        {
          key = "services/music-assistant/admin-password";
        };

    services.music-assistant = mkIf cfg.music.enable {
      enable = true;
      # Its own pin (flake input nixpkgs-music); 26.05's 2.8 does not build
      # either (the tests of its dependency gql fail)
      package = pkgs.musicPkgs.music-assistant;
      providers = unique (cfg.music.providers ++ mapAttrsToList (_: player: player.provider) cfg.music.players);
    };

    virtualisation.oci-containers = mkIf (cfg.music.enable && cfg.music.poTokenServer.enable) {
      backend = mkDefault "podman";
      containers.ytmusic-po-token = {
        inherit (cfg.music.poTokenServer) image;
        ports = [ "127.0.0.1:${toString cfg.music.poTokenServer.port}:4416" ];
      };
    };

    systemd.timers.ytmusic-play-check = mkIf (cfg.music.enable && cfg.music.playCheck.enable) {
      description = "Daily check that YouTube Music can be played";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 05:30:00";
        Persistent = true;
      };
    };

    # On the LAN the name has to lead to this host directly: the public
    # record points at the WAN address, which a LAN device cannot use
    my.dns-filter.customDomains = mkIf (lan != null && config.my.dns-filter.enable) {
      ${cfg.domain} = lan.address;
    };

    # Home Assistant finds new nodes by mDNS
    networking.firewall.interfaces = mkIf (lan != null) {
      ${lan.interface} = {
        allowedUDPPorts = [ 5353 ];
        # The nodes fetch the audio they play straight from Music Assistant
        allowedTCPPorts = optional cfg.music.enable cfg.music.streamPort;
      };
    };

    services.wyoming.piper.servers = mapAttrs (language: l: {
      enable = true;
      inherit (l) voice;
      uri = "tcp://127.0.0.1:${toString (localTtsPort language l)}";
      extraArgs = optionals (l.voiceFiles != null) [
        "--data-dir"
        "${l.voiceFiles}"
      ];
    }) cfg.languages;

    my.reverse-proxy = {
      domains = [ cfg.domain ] ++ optional cfg.music.enable cfg.music.domain;
      vhosts.voice-assistant = {
        inherit (cfg) domain;
        upstream = "http://127.0.0.1:${toString cfg.port}";
        extraConfig = selfLib.tailnet.nginxAllowOnly (mapAttrsToList (_: node: node.address) cfg.nodes);
      };
      vhosts.music-assistant = mkIf cfg.music.enable {
        inherit (cfg.music) domain;
        upstream = "http://127.0.0.1:${toString cfg.music.port}";
        extraConfig = selfLib.tailnet.nginxAllowOnly [ ];
      };
    };
  };
}
