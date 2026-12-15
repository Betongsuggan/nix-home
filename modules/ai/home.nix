# The one door to a model. Two backends: `home` (Ollama and speaches on the
# fleet's AI server) for the laptop's own tooling, `claude` for anything that
# comes out of a work path. Which one is decided here and nowhere else, so
# work content cannot reach the home server by a mistake in some other
# script. See SPEC.md
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

let
  cfg = config.my.ai;
  inherit (inputs.self.lib) domain;

  notify =
    args:
    config.my.notifications.send (
      {
        category = "ai";
      }
      // args
    );

  ai = pkgs.writeShellApplication {
    name = "ai";
    runtimeInputs =
      (with pkgs; [
        coreutils
        curl
        jq
        pipewire
      ])
      ++ optional config.my.development.enable config.my.development.claudeCode;
    text = ''
      runtime="''${XDG_RUNTIME_DIR:-/tmp}/ai"
      mkdir -p "$runtime"

      die() {
        echo "ai: $*" >&2
        exit 1
      }

      # home or claude for a path: claude inside a work path, home otherwise
      backend_for() {
        local path work works=(${escapeShellArgs cfg.workPaths})
        path=$(realpath -m -- "$1")
        for work in "''${works[@]}"; do
          work=$(realpath -m -- "$work")
          if [ "$path" = "$work" ] || [ "''${path#"$work"/}" != "$path" ]; then
            echo claude
            return
          fi
        done
        echo home
      }

      # The AI server sleeps; the first request wakes it through the
      # wake-proxy, which can take a minute. Say so when a caller with a
      # person waiting (--notify) has heard nothing for a few seconds
      wake_notice() {
        (
          sleep 3
          ${notify {
            summary = "Waking the AI server";
            body = "The answer takes a little longer";
            timeout = 4000;
          }}
        ) >/dev/null 2>&1 &
        notice=$!
      }
      notice=""
      cleanup() { if [ -n "$notice" ]; then kill "$notice" 2>/dev/null || true; fi; }
      trap cleanup EXIT

      home_chat() {
        local body=$1 stream=$2
        if [ "$stream" = true ]; then
          curl -sS --no-buffer --fail-with-body --connect-timeout 30 --max-time 600 \
            -H 'Content-Type: application/json' -d "$body" ${escapeShellArg "${cfg.home.llmUrl}/api/chat"} \
            | jq --unbuffered -rj '.message.content // empty'
          echo
        else
          curl -sS --fail-with-body --connect-timeout 30 --max-time 600 \
            -H 'Content-Type: application/json' -d "$body" ${escapeShellArg "${cfg.home.llmUrl}/api/chat"} \
            | jq -er '.message.content'
        fi
      }

      ask() {
        local from="" system="" schema="" image="" model="" stream=false announce=false prompt backend
        while [ $# -gt 0 ]; do
          case "$1" in
            --from) from=''${2:?--from PATH}; shift 2 ;;
            --system) system=''${2:?--system TEXT}; shift 2 ;;
            --schema) schema=''${2:?--schema FILE}; shift 2 ;;
            --image) image=''${2:?--image FILE}; shift 2 ;;
            --model) model=''${2:?--model NAME}; shift 2 ;;
            --stream) stream=true; shift ;;
            --notify) announce=true; shift ;;
            --) shift; break ;;
            -*) die "ask: unknown option $1" ;;
            *) break ;;
          esac
        done
        prompt="$*"
        # Piped input is the material the prompt is about
        if [ ! -t 0 ]; then
          prompt="$prompt"$'\n\n'"$(cat)"
        fi
        [ -n "''${prompt//[[:space:]]/}" ] || die "ask: no prompt"

        backend=home
        if [ -n "$from" ]; then backend=$(backend_for "$from"); fi

        if [ "$backend" = claude ]; then
          [ -z "$image" ] || die "ask: no images on the claude backend"
          command -v claude >/dev/null || die "ask: $from is a work path and Claude Code is not installed"
          if [ -n "$schema" ]; then
            system="$system"$'\n'"Answer with one JSON object matching this JSON schema and nothing else: $(cat "$schema")"
          fi
          # Its own directory, so modules/agents can tell these runs from
          # the sessions it supervises
          cd "$runtime"
          claude --print --model ${escapeShellArg cfg.claude.model} --no-session-persistence \
            --tools "" --strict-mcp-config --disable-slash-commands \
            --system-prompt "''${system:-You answer briefly and to the point.}" <<<"$prompt"
          return
        fi

        local body
        if [ -z "$model" ]; then
          model=${escapeShellArg cfg.home.model}
          if [ -n "$image" ]; then model=${escapeShellArg cfg.home.visionModel}; fi
        fi
        body=$(jq -n --arg model "$model" --arg system "$system" --arg prompt "$prompt" \
          --argjson stream "$stream" \
          '{ model: $model, stream: $stream, think: false,
             messages: ((if $system == "" then [] else [ { role: "system", content: $system } ] end)
                        + [ { role: "user", content: $prompt } ]) }')
        if [ -n "$schema" ]; then
          body=$(jq --slurpfile schema "$schema" '.format = $schema[0]' <<<"$body")
        fi
        if [ -n "$image" ]; then
          body=$(jq --rawfile image <(base64 -w0 "$image") '.messages[-1].images = [ $image ]' <<<"$body")
        fi
        if [ "$announce" = true ]; then wake_notice; fi
        if ! home_chat "$body" "$stream"; then
          if [ "$announce" = true ]; then
            ${notify {
              summary = "No answer from the AI server";
              body = "It may be asleep or off the tailnet";
            }}
          fi
          return 1
        fi
      }

      transcribe() {
        curl -sS --fail-with-body --connect-timeout 30 --max-time 600 \
          -F "file=@''${1:?ai transcribe FILE}" -F model=${escapeShellArg cfg.home.sttModel} \
          ${escapeShellArg "${cfg.home.voiceUrl}/v1/audio/transcriptions"} | jq -er '.text'
      }

      speak() {
        local text file
        text=$(cat)
        [ -n "''${text//[[:space:]]/}" ] || die "speak: nothing on stdin"
        file=$(mktemp "$runtime/speech-XXXXXX.wav")
        jq -n --arg model ${escapeShellArg cfg.home.ttsModel} --arg voice ${escapeShellArg cfg.home.ttsVoice} \
          --arg input "$text" '{ model: $model, voice: $voice, input: $input, response_format: "wav" }' \
          | curl -sS --fail-with-body --connect-timeout 30 --max-time 300 \
              -H 'Content-Type: application/json' -d @- -o "$file" \
              ${escapeShellArg "${cfg.home.voiceUrl}/v1/audio/speech"}
        pw-play "$file"
        rm -f "$file"
      }

      case "''${1:-}" in
        ask) shift; ask "$@" ;;
        transcribe) transcribe "''${2:-}" ;;
        speak) speak ;;
        backend) backend_for "''${2:?ai backend PATH}" ;;
        *)
          echo "usage: ai ask [--from PATH] [--system TEXT] [--schema FILE] [--image FILE] [--model NAME] [--stream] [--notify] [PROMPT...]" >&2
          echo "       ai transcribe FILE | speak | backend PATH" >&2
          exit 64
          ;;
      esac
    '';
  };
in
{
  options.my.ai = {
    enable = mkEnableOption "the `ai` command: one door to the home AI server and to Claude";

    workPaths = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = literalExpression ''[ "''${config.home.homeDirectory}/Development" ]'';
      description = ''
        Directories whose content is work. `ai ask --from <path>` inside one
        of them goes to Claude and never to the home server
      '';
    };

    home = {
      llmUrl = mkOption {
        type = types.str;
        default = "https://llm.${domain}";
        description = "Ollama on the AI server (modules/ai-server)";
      };
      voiceUrl = mkOption {
        type = types.str;
        default = "https://voice.${domain}";
        description = "speaches (speech-to-text and text-to-speech) on the AI server";
      };
      model = mkOption {
        type = types.str;
        default = "qwen3.5:9b";
        description = "An Ollama model the AI server has pulled; called with `think: false`";
      };
      visionModel = mkOption {
        type = types.str;
        default = cfg.home.model;
        defaultText = literalExpression "config.my.ai.home.model";
        description = "The model for `ask --image`; the same one by default, so no second model has to load";
      };
      sttModel = mkOption {
        type = types.str;
        default = "deepdml/faster-whisper-large-v3-turbo-ct2";
        description = "Speech-to-text model speaches has pulled";
      };
      ttsModel = mkOption {
        type = types.str;
        default = "speaches-ai/Kokoro-82M-v1.0-ONNX-fp16";
        description = "Text-to-speech model speaches has pulled";
      };
      ttsVoice = mkOption {
        type = types.str;
        default = "af_heart";
        description = "Voice of `ai speak`";
      };
    };

    claude.model = mkOption {
      type = types.str;
      default = "haiku";
      description = "Claude model for the small jobs that come out of a work path";
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = ai;
      description = "The `ai` command, for other modules and keybinds";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.workPaths == [ ] || config.my.development.enable;
        message = "my.ai.workPaths sends work content to Claude Code, which my.development installs.";
      }
    ];

    home.packages = [ ai ];
  };
}
