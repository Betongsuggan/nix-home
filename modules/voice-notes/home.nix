# Voice notes: a keybind records, the fleet's speech-to-text (speaches on the
# AI server) transcribes, a local LLM pulls out a title and the action items,
# the note lands in Nextcloud Notes and every action item becomes a card on
# a Deck board. Recordings wait in a queue until all of that worked, so a
# sleeping AI server or a laptop off the tailnet only delays them.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

let
  cfg = config.my.voice-notes;
  deck = config.my.deck;
  inherit (inputs.self.lib) domain;

  stateDir = "${config.xdg.stateHome}/voice-notes";
  recordUnit = "voice-note-record";

  notify =
    args:
    config.my.notifications.send (
      {
        category = "recording";
        appName = "Voice note";
      }
      // args
    );

  # The LLM's answer has this shape (ollama's structured outputs)
  schema = builtins.toJSON {
    type = "object";
    properties = {
      title.type = "string";
      note.type = "string";
      actions = {
        type = "array";
        items.type = "string";
      };
    };
    required = [
      "title"
      "note"
      "actions"
    ];
  };

  prompt = ''
    You turn a dictated voice note into structured data. Answer in the
    language the note is spoken in.
    - title: at most eight words naming what the note is about.
    - note: the note as clean Markdown. Fix obvious transcription errors and
      filler words, keep every fact and the speaker's wording otherwise; use
      a bullet list when the speaker lists things. No heading: the title is
      shown above it.
    - actions: the concrete things the speaker says they will or should do,
      each one short imperative line ("Book the dentist"). Empty when there
      are none. Never invent tasks.
  '';

  voiceNote = pkgs.writeShellApplication {
    name = "voice-note";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      jq
      pipewire
      systemd
      deck.package
    ];
    text = ''
      queue=${escapeShellArg "${stateDir}/queue"}
      mkdir -p "$queue"

      # The token stays out of argv: curl reads it from a config on a pipe
      cloud() {
        curl -sS --fail-with-body -K <(printf 'user = "%s:%s"\n' ${escapeShellArg deck.user} "$(tr -d '\n' <${escapeShellArg deck.tokenFile})") \
          -H 'OCS-APIRequest: true' "$@"
      }

      start() {
        local file
        file="$queue/$(date +%Y-%m-%dT%H-%M-%S).wav"
        # A transient unit, so the recording outlives the keybind's process
        # and `stop` ends it with SIGINT, which makes pw-record finish the file
        systemd-run --user --quiet --unit=${recordUnit} --collect \
          -p KillSignal=SIGINT -p TimeoutStopSec=5 \
          ${pkgs.pipewire}/bin/pw-record --rate 16000 --channels 1 --format s16 "$file.part"
        ${notify {
          summary = "Recording";
          body = "Mod+Shift+R again to stop";
          timeout = 2000;
        }}
      }

      stop() {
        systemctl --user stop ${recordUnit}
        for part in "$queue"/*.wav.part; do
          if [ -e "$part" ]; then mv "$part" "''${part%.part}"; fi
        done
        ${notify {
          summary = "Saved";
          body = "Transcribing…";
          timeout = 2000;
        }}
        # The same job the retry timer runs
        systemctl --user start --no-block voice-notes-process.service
      }

      transcribe() {
        curl -sS --fail-with-body --connect-timeout 30 --max-time 600 \
          -F "file=@$1" -F model=${escapeShellArg cfg.transcription.model} \
          ${escapeShellArg cfg.transcription.url} | jq -r '.text // empty'
      }

      # {title, note, actions} from the transcript; a plain fallback when the
      # model is off or unreachable
      structure() {
        local text="$1" fallback
        fallback=$(jq -n --arg t "$text" \
          '{title: ($t | split(" ") | .[:8] | join(" ")), note: $t, actions: []}')
        ${
          if cfg.llm.enable then
            ''
              jq -n --arg model ${escapeShellArg cfg.llm.model} --arg system ${escapeShellArg prompt} \
                --arg text "$text" --argjson schema ${escapeShellArg schema} \
                '{model: $model, stream: false, think: false, format: $schema,
                  messages: [{role: "system", content: $system}, {role: "user", content: $text}]}' \
                | curl -sS --fail-with-body --connect-timeout 30 --max-time 300 \
                    -H 'Content-Type: application/json' -d @- ${escapeShellArg "${cfg.llm.url}/api/chat"} \
                | jq -ec '.message.content | fromjson | select((.title | type == "string" and length > 0) and (.note | type == "string" and length > 0) and (.actions | type == "array"))' \
                || echo "$fallback"
            ''
          else
            ''echo "$fallback"''
        }
      }

      process_one() {
        local wav="$1" base text data title content id link
        base="''${wav%.wav}"

        # The transcript is kept next to the recording, so a failure further
        # on doesn't transcribe again
        if [ ! -s "$base.txt" ]; then
          if ! text=$(transcribe "$wav"); then
            echo "voice-note: transcription failed for $wav, kept for the next run" >&2
            return 1
          fi
          if [ -z "''${text// /}" ]; then
            rm -f "$wav"
            ${notify {
              summary = "Nothing heard";
              body = "The recording was empty";
            }}
            return 0
          fi
          printf '%s\n' "$text" >"$base.txt"
        fi
        text=$(<"$base.txt")

        data=$(structure "$text")
        title=$(jq -r .title <<<"$data")
        content=$(jq -r --arg raw "$text" --arg when "$(basename "$base" | tr T ' ')" \
          '.note + "\n\n---\n\nRecorded " + $when + ". Transcript:\n\n> " + ($raw | gsub("\n"; "\n> "))' <<<"$data")

        id=$(jq -n --arg title "$title" --arg content "$content" --arg category ${escapeShellArg cfg.category} \
          '{title: $title, content: $content, category: $category}' \
          | cloud -H 'Content-Type: application/json' -d @- \
              ${escapeShellArg "${deck.url}/index.php/apps/notes/api/v1/notes"} | jq -r .id) || {
          echo "voice-note: saving the note failed for $wav, kept for the next run" >&2
          return 1
        }
        link=${escapeShellArg "${deck.url}/index.php/apps/notes/note/"}"$id"

        local count=0 action
        while IFS= read -r action; do
          [ -n "$action" ] || continue
          printf 'From the voice note [%s](%s).\n' "$title" "$link" \
            | deck add ${escapeShellArg cfg.board} ${escapeShellArg cfg.stack} "$action" -d - -l ${escapeShellArg cfg.label} >/dev/null \
            && count=$((count + 1))
        done < <(jq -r '.actions[]' <<<"$data")

        rm -f "$wav" "$base.txt"
        local summary="$title" body="$count task(s) on ${cfg.board}"
        ${notify {
          summary = "$summary";
          body = "$body";
          timeout = 8000;
        }}
      }

      process() {
        local wav failed=0
        for wav in "$queue"/*.wav; do
          [ -e "$wav" ] || continue
          process_one "$wav" || failed=1
        done
        if [ "$failed" = 1 ]; then
          ${notify {
            summary = "Queued";
            body = "Notes will be sent when the AI server and cloud are reachable";
          }}
        fi
      }

      case "''${1:-toggle}" in
        toggle)
          if systemctl --user --quiet is-active ${recordUnit}; then stop; else start; fi
          ;;
        start) start ;;
        stop) stop ;;
        process) process ;;
        queue) ls -1 "$queue" ;;
        *)
          echo "usage: voice-note [toggle|start|stop|process|queue]" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  options.my.voice-notes = {
    enable = mkEnableOption "voice notes: record, transcribe on the AI server, file into Nextcloud Notes and Deck";

    transcription = {
      url = mkOption {
        type = types.str;
        default = "https://voice.${domain}/v1/audio/transcriptions";
        description = "OpenAI-compatible transcription endpoint (speaches, modules/ai-server).";
      };
      model = mkOption {
        type = types.str;
        default = "deepdml/faster-whisper-large-v3-turbo-ct2";
        description = "Speech-to-text model; one speaches has pulled.";
      };
    };

    llm = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Title, cleanup and action items from a local LLM; off files the raw transcript.";
      };
      url = mkOption {
        type = types.str;
        default = "https://llm.${domain}";
        description = "Ollama endpoint (modules/ai-server).";
      };
      model = mkOption {
        type = types.str;
        default = "qwen3.5:9b";
        description = "Ollama model; one the AI server has pulled.";
      };
    };

    category = mkOption {
      type = types.str;
      default = "Voice";
      description = "Nextcloud Notes category (folder) the notes go into.";
    };

    board = mkOption {
      type = types.str;
      default = "Inbox";
      description = "Deck board for the action items.";
    };
    stack = mkOption {
      type = types.str;
      default = "To do";
      description = "Stack on `board` new cards go to.";
    };
    label = mkOption {
      type = types.str;
      default = "voice";
      description = "Label on every card from a voice note (must exist on `board`).";
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = voiceNote;
      description = "The voice-note command, for the keybind.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = deck.enable;
        message = "my.voice-notes needs my.deck (its Nextcloud app password and the deck command)";
      }
    ];

    home.packages = [ voiceNote ];

    # Sends what is queued: right after each recording, and every 15 min
    # while something is waiting (the AI server asleep, no tailnet)
    systemd.user.services.voice-notes-process = {
      Unit = {
        Description = "Transcribe and file queued voice notes";
        ConditionPathExistsGlob = "${stateDir}/queue/*.wav";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${getExe voiceNote} process";
      };
    };
    systemd.user.timers.voice-notes-process = {
      Unit.Description = "Retry queued voice notes";
      Timer = {
        OnStartupSec = "2min";
        OnUnitInactiveSec = "15min";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
