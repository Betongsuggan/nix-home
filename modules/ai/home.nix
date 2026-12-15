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

  wm = config.my.window-manager;
  hyprland = wm.enable && wm.backend == "hyprland";
  dmenu = prompt: config.my.launcher.dmenu { inherit prompt; };

  textTools = pkgs.writeText "ai-text-tools.json" (builtins.toJSON (attrValues cfg.textTools));
  screenTools = pkgs.writeText "ai-screen-tools.json" (builtins.toJSON (attrValues cfg.screenTools));

  # The actions the box may run, and the same list as Ollama tools
  actions = pkgs.writeText "ai-actions.json" (builtins.toJSON cfg.actions);
  tools = pkgs.writeText "ai-tools.json" (
    builtins.toJSON (
      mapAttrsToList (name: action: {
        type = "function";
        function = {
          inherit name;
          inherit (action) description;
          parameters = {
            type = "object";
            properties = mapAttrs (
              _: parameter:
              { type = "string"; }
              // optionalAttrs (parameter.description != "") { inherit (parameter) description; }
              // optionalAttrs (parameter.enum != null) { inherit (parameter) enum; }
            ) action.parameters;
            required = attrNames action.parameters;
          };
        };
      }) cfg.actions
    )
  );

  actionType = types.submodule {
    options = {
      description = mkOption {
        type = types.str;
        description = "What the action does, for the model to match a request against and for the notification";
      };
      command = mkOption {
        type = types.listOf types.str;
        description = "The program and its arguments; `{name}` in an argument is replaced by that parameter's value. Run directly, without a shell";
      };
      parameters = mkOption {
        default = { };
        description = "Values the model has to supply, all required";
        type = types.attrsOf (
          types.submodule {
            options = {
              description = mkOption {
                type = types.str;
                default = "";
                description = "What the value means";
              };
              enum = mkOption {
                type = types.nullOr (types.listOf types.str);
                default = null;
                description = "The allowed values; null accepts any text";
              };
            };
          }
        );
      };
      confirm = mkOption {
        type = types.bool;
        default = false;
        description = "Ask before running";
      };
    };
  };

  boxPrompt = ''
    You are the assistant built into this person's Linux desktop (NixOS, Hyprland, nushell).
    When the request is one of the available actions, call it. Never call an action that was not asked for.
    Otherwise answer the question yourself, briefly and to the point, in Markdown.
  '';

  toolType = types.submodule {
    options = {
      label = mkOption {
        type = types.str;
        description = "The line in the menu";
      };
      prompt = mkOption {
        type = types.nullOr types.lines;
        default = null;
        description = "What the model is told to do with the text or image; null hands the text on unchanged (reading it aloud)";
      };
      output = mkOption {
        type = types.enum [
          "clipboard"
          "window"
          "speech"
        ];
        default = "clipboard";
        description = "Where the answer goes: the clipboard, a floating terminal, or the speakers";
      };
    };
  };

  # glow drops its styling on a pipe unless told the style
  glowStyle = if (config.stylix.polarity or "dark") == "light" then "light" else "dark";

  only = "Answer with the resulting text only: no introduction, no quotes, no comments.";

  ai = pkgs.writeShellApplication {
    name = "ai";
    runtimeInputs =
      (with pkgs; [
        coreutils
        curl
        jq
        pipewire
        findutils
        gawk
        glow
        less
        wl-clipboard
        grim
        slurp
      ])
      ++ optional hyprland pkgs.hyprland
      ++ optional config.my.development.enable config.my.development.claudeCode;
    text = ''
      runtime="''${XDG_RUNTIME_DIR:-/tmp}/ai"
      mkdir -p "$runtime"
      state="''${XDG_STATE_HOME:-$HOME/.local/state}/ai"
      history="$state/box-history"
      mkdir -p "$state"
      self=$(realpath "$0")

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

      pick_text() { ${dmenu "Selection: what to do with it"}; }
      pick_screen() { ${dmenu "Screen region: what to do with it"}; }

      # The chosen entry of a tools file, as JSON
      choose() {
        local label
        label=$("$2" < <(jq -r '.[].label' "$1")) || return 1
        jq -ce --arg label "$label" 'map(select(.label == $label))[0] // empty' "$1"
      }

      # The answer window: a floating terminal running `_window` on a job
      open_window() {
        ${
          if hyprland then
            ''hyprctl dispatch exec "[float on; size 900 600; center on] ${config.my.terminal.execCommand} $self _window $1" >/dev/null''
          else
            ''${config.my.terminal.execCommand} "$self" _window "$1" &''
        }
      }

      # window [ask arguments]: the answer in the answer window, streamed,
      # then rendered as Markdown in a pager. Stdin is the material
      window() {
        local job
        job=$(mktemp -d "$runtime/job-XXXXXX")
        cat >"$job/input"
        printf '%s\0' "$@" >"$job/args"
        open_window "$job"
      }

      # What the floating terminal runs
      show() {
        local job=$1 ok=true args=()
        printf '\033]2;AI\007'
        if [ -f "$job/plain" ]; then
          less -c "$job/answer"
          rm -rf "$job"
          return
        fi
        if [ -f "$job/pid" ]; then
          # The box is still writing the answer: follow it until it is done
          tail --pid="$(cat "$job/pid")" -f -c +1 "$job/stream" || ok=false
          cp "$job/stream" "$job/answer"
        else
          mapfile -d "" args <"$job/args"
          ask --stream "''${args[@]}" <"$job/input" | tee "$job/answer" || ok=false
        fi
        if [ "$ok" = true ]; then
          clear
          CLICOLOR_FORCE=1 glow --style ${glowStyle} --width "$(($(stty size | cut -d ' ' -f 2) - 2))" "$job/answer" | less -Rc
        else
          echo
          echo "No answer from the AI server (asleep, or off the tailnet). Press a key."
          read -rsn 1 || true
        fi
        rm -rf "$job"
      }

      # run_tool <tool json> <text> [image]
      run_tool() {
        local tool=$1 input=$2 image=''${3:-} prompt output result args=()
        prompt=$(jq -r '.prompt // ""' <<<"$tool")
        output=$(jq -r '.output' <<<"$tool")
        if [ -n "$image" ]; then
          # No text to work on: the instruction is the prompt itself
          args=(--image "$image" -- "$prompt")
        elif [ -n "$prompt" ]; then
          args=(--system "$prompt")
        fi
        if [ "$output" = window ]; then
          window "''${args[@]}" <<<"$input"
          return
        fi
        if [ -z "$prompt" ]; then
          result=$input
        else
          result=$(ask --notify "''${args[@]}" <<<"$input") || return 1
        fi
        if [ "$output" = speech ]; then
          speak <<<"$result"
        else
          wl-copy -- "$result"
          ${notify {
            summary = "Copied";
            body = "\${result:0:200}";
          }}
        fi
      }

      # Tools on the selection: what is highlighted, else the clipboard
      text() {
        local input tool
        input=$(wl-paste --primary --no-newline --type text 2>/dev/null || true)
        if [ -z "''${input//[[:space:]]/}" ]; then
          input=$(wl-paste --no-newline --type text 2>/dev/null || true)
        fi
        if [ -z "''${input//[[:space:]]/}" ]; then
          ${notify { summary = "Nothing selected"; body = "Select or copy some text first"; }}
          return 1
        fi
        tool=$(choose ${textTools} pick_text) || return 0
        run_tool "$tool" "$input"
      }

      # Tools on a region of the screen (or an image file)
      screen() {
        local file=''${1:-} geometry tool
        find "$runtime" -maxdepth 1 -name 'screen-*.png' -mmin +10 -delete
        if [ -z "$file" ]; then
          geometry=$(slurp) || return 0
          file=$(mktemp "$runtime/screen-XXXXXX.png")
          grim -g "$geometry" "$file"
        fi
        tool=$(choose ${screenTools} pick_screen) || return 0
        run_tool "$tool" "" "$file"
      }

      pick_box() { ${dmenu "Ask, or say what the desktop should do"}; }
      pick_confirm() { ${dmenu "Run this action?"}; }

      # Text in the answer window, as it is
      window_text() {
        local job
        job=$(mktemp -d "$runtime/job-XXXXXX")
        cat >"$job/answer"
        touch "$job/plain"
        open_window "$job"
      }

      # act <tool call>: run a declared action. The name must be declared and
      # every argument must be one of its parameters (and of its enum)
      act() {
        local call=$1 name spec description line out status argv=()
        name=$(jq -r '.name // ""' <<<"$call")
        spec=$(jq -c --arg name "$name" '.[$name] // empty' ${actions})
        if [ -z "$spec" ]; then
          ${notify { summary = "Not done"; body = "The model asked for an action that does not exist: $name"; }}
          return 1
        fi
        description=$(jq -r '.description' <<<"$spec")
        if ! out=$(jq -r --argjson spec "$spec" '
            (.arguments // {}) as $given | $spec.parameters as $parameters
            | if ([ $given | keys[] ] - [ $parameters | keys[] ] | length) > 0 then error("unknown argument") else . end
            | if any($parameters | to_entries[];
                     ($given[.key] | type) != "string"
                     or (.value.enum != null and (.value.enum | index($given[.key])) == null))
              then error("argument missing or not allowed") else . end
            | $spec.command[]
            | reduce ($parameters | keys[]) as $key (.; split("{" + $key + "}") | join($given[$key]))
            | @base64' <<<"$call" 2>/dev/null); then
          ${notify { summary = "Not done"; body = "$description: the model gave arguments that are not allowed"; }}
          return 1
        fi
        while IFS= read -r line; do argv+=("$(base64 -d <<<"$line")"); done <<<"$out"
        if [ "$(jq -r '.confirm' <<<"$spec")" = true ]; then
          [ "$(printf 'Yes: %s\nNo\n' "$description" | pick_confirm)" != No ] || return 0
        fi
        status=0
        out=$("''${argv[@]}" 2>&1) || status=$?
        if [ "$status" -ne 0 ]; then
          ${notify { summary = "Failed: $description"; body = "\${out:0:300}"; urgency = "normal"; }}
        elif [ "''${#out}" -gt 300 ] || [ "$(wc -l <<<"$out")" -gt 6 ]; then
          window_text <<<"$out"
        else
          ${notify { summary = "$description"; body = "\${out:-Done}"; }}
        fi
      }

      # The box: one prompt. The model either calls an action or answers; an
      # answer is streamed into the answer window
      box() {
        local prompt job body line call chunk opened=false
        prompt=$(pick_box < <(tac "$history" 2>/dev/null | awk '!seen[$0]++' | head -n 10)) || return 0
        [ -n "''${prompt//[[:space:]]/}" ] || return 0
        printf '%s\n' "$prompt" >>"$history"
        job=$(mktemp -d "$runtime/job-XXXXXX")
        body=$(jq -n --arg model ${escapeShellArg cfg.home.model} --arg system ${escapeShellArg boxPrompt} \
          --arg prompt "$prompt" --arg now "$(date '+%A %-d %B %Y, %H:%M')" --slurpfile tools ${tools} \
          '{ model: $model, stream: true, think: false, tools: $tools[0],
             messages: [ { role: "system", content: ($system + "Now: " + $now) }, { role: "user", content: $prompt } ] }')
        wake_notice
        while IFS= read -r line; do
          call=$(jq -c '.message.tool_calls[0].function // empty' <<<"$line" 2>/dev/null || true)
          if [ -n "$call" ]; then
            rm -rf "$job"
            act "$call"
            return
          fi
          # x keeps a trailing newline through the command substitution
          chunk=$(jq -rj '.message.content // empty' <<<"$line" 2>/dev/null || true; echo x)
          chunk=''${chunk%x}
          [ -n "$chunk" ] || continue
          printf '%s' "$chunk" >>"$job/stream"
          if [ "$opened" = false ]; then
            opened=true
            cleanup
            echo $$ >"$job/pid"
            open_window "$job"
          fi
        done < <(curl -sS --no-buffer --connect-timeout 30 --max-time 600 \
          -H 'Content-Type: application/json' -d "$body" ${escapeShellArg "${cfg.home.llmUrl}/api/chat"})
        if [ "$opened" = false ]; then
          rm -rf "$job"
          ${notify { summary = "No answer from the AI server"; body = "It may be asleep or off the tailnet"; }}
          return 1
        fi
      }

      case "''${1:-}" in
        ask) shift; ask "$@" ;;
        transcribe) transcribe "''${2:-}" ;;
        speak)echo "       ai transcribe FILE | speak | backend PATH | text | screen [IMAGE]" >&2;;
        backend) backend_for "''${2:?ai backend PATH}" ;;
        box) box ;;
        text) text ;;
        screen) screen "''${2:-}" ;;
        _window) show "''${2:?}" ;;
        _act) act "''${2:?}" ;;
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

    actions = mkOption {
      type = types.attrsOf actionType;
      default = { };
      description = ''
        What `ai box` (Mod+Y) may do on the desktop, named `like_this`. The
        model picks an action and its arguments; `ai` runs it only when the
        name is declared here and every argument is one of its parameters
      '';
    };

    textTools = mkOption {
      type = types.attrsOf toolType;
      description = "The menu of `ai text` (Mod+X): what can be done with the selected text. The defaults can be overridden per field";
    };

    screenTools = mkOption {
      type = types.attrsOf toolType;
      description = "The menu of `ai screen` (Mod+Shift+Y): what can be done with a region of the screen";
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

    my.ai.actions.lock_screen = {
      description = "Lock the screen";
      command = [
        "${pkgs.systemd}/bin/loginctl"
        "lock-session"
      ];
    };

    my.ai.textTools = mapAttrs (_: mapAttrs (_: mkDefault)) {
      fix = {
        label = "Fix spelling and grammar";
        prompt = "Correct spelling, grammar and punctuation in the text. Keep its language, wording, tone and line breaks otherwise. ${only}";
      };
      english = {
        label = "Translate to English";
        prompt = "Translate the text to English. Keep its tone and formatting. ${only}";
      };
      swedish = {
        label = "Translate to Swedish";
        prompt = "Translate the text to Swedish. Keep its tone and formatting. ${only}";
      };
      shorten = {
        label = "Shorten";
        prompt = "Rewrite the text at about half its length, in the same language, keeping every fact that matters. ${only}";
      };
      explain = {
        label = "Explain";
        prompt = "Explain the text to a technical reader who lacks its context: what it says and what it means. Be brief. Use Markdown.";
        output = "window";
      };
      read = {
        label = "Read aloud";
        output = "speech";
      };
    };

    my.ai.screenTools = mapAttrs (_: mapAttrs (_: mkDefault)) {
      explain = {
        label = "Explain this";
        prompt = "Explain what this screenshot shows. If it shows an error, say what it means and what to try. Be brief. Use Markdown.";
        output = "window";
      };
      text = {
        label = "Copy the text";
        prompt = "Transcribe all text in this image exactly, keeping the line breaks. ${only}";
      };
    };
  };
}
