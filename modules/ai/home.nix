# The one door to a model. Two backends: `home` (Ollama and speaches on the
# fleet's AI server) for the laptop's own tooling, `claude` for anything that
# comes out of a work path. Which one is decided here and nowhere else, so
# work content cannot reach the home server by a mistake in some other
# script. See SPEC.md
{
  config,
  osConfig,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

let
  cfg = config.my.ai;
  selfLib = inputs.self.lib;
  host = osConfig.my.common.host;

  # What the other hosts let the fleet do (my.fleet-actions on each), for a
  # user whose keys their `fleet` account accepts: each becomes an action of
  # the box that calls `fleet <host> <action>`
  fleetActions =
    optionalAttrs
      (elem {
        inherit host;
        user = config.home.username;
      } selfLib.fleetPeers)
      (
        concatMapAttrs
          (
            name: _:
            mapAttrs' (
              action: spec:
              nameValuePair "${replaceStrings [ "-" ] [ "_" ] name}_${action}" {
                description = "On the host ${name}: ${spec.description}";
                command = [
                  (getExe osConfig.my.fleet-actions.client)
                  name
                  action
                ]
                ++ map (parameter: "${parameter}={${parameter}}") (attrNames spec.parameters);
                inherit (spec) parameters confirm;
              }
            ) inputs.self.nixosConfigurations.${name}.config.my.fleet-actions.actions
          )
          (
            filterAttrs (
              name: h: name != host && (h.ssh.host or null) != null && inputs.self.nixosConfigurations ? ${name}
            ) selfLib.hosts
          )
      );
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
              {
                type = "string";
              }
              // optionalAttrs (parameter.description != "") { inherit (parameter) description; }
              // optionalAttrs (parameter.enum != null) { inherit (parameter) enum; }
            ) action.parameters;
            required = attrNames action.parameters;
          };
        };
      }) cfg.actions
    )
  );

  inherit (inputs.self.lib) actionType;

  boxPrompt = ''
    You are the assistant built into this person's Linux desktop (NixOS, Hyprland, nushell).
    When the request is one of the available actions, call it. Never call an action that was not asked for.
    Otherwise answer the question yourself, briefly and to the point, in Markdown.
  '';

  whyPrompt = ''
    You are looking at a NixOS machine (systemd; its configuration is a Nix flake, so fixes are made there and not with imperative commands).
    From the material, say what is wrong, the most likely cause, and what to try first. Only use what the material shows; say so when it is not enough to tell.
    Be brief. Use Markdown.
  '';

  runPrompt = ''
    A command failed on a NixOS machine. From the end of its output, say what failed, the most likely cause, and what to try first.
    Quote the one or two lines that show the error. Only use what the output shows; say so when it is not enough to tell.
    Be brief. Use Markdown.
  '';

  changesPrompt = ''
    This is the package difference between the previous and the current NixOS generation (nvd).
    Summarise it in a few lines: the notable upgrades with their versions (kernel, desktop, browsers, drivers first), what was added or removed, and the size change.
    Only use what the list shows. Do not describe what a version contains.
  '';

  reviewPrompt = ''
    These are the errors a NixOS laptop logged (count, source, message), with numbers replaced by N.
    Group them into problems, one per source. For each: a short title, a two-sentence explanation of what it means and what to check, and a severity:
    "noise" for messages known to be harmless, "low" for cosmetic ones, "medium" for something that degrades the machine, "high" for data loss, failing hardware or a broken service.
    Leave out sources you cannot say anything about. Only use what the lines show.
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
          "notification"
          "window"
          "speech"
        ];
        default = "clipboard";
        description = ''
          Where the answer goes. `clipboard`: text to paste, on the clipboard and
          shown in the answer window; `notification`: on the clipboard with only a
          notification; `window`: something to read, rendered in the answer
          window; `speech`: the speakers
        '';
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
        gnused
        gnugrep
        util-linux
        systemd
        nvd
      ])
      ++ optional cfg.journalReview.enable config.my.deck.package
      ++ optional hyprland pkgs.hyprland
      ++ optional config.my.development.enable config.my.development.claudeCode;
    text = ''
      runtime="''${XDG_RUNTIME_DIR:-/tmp}/ai"
      mkdir -p "$runtime"
      state="''${XDG_STATE_HOME:-$HOME/.local/state}/ai"
      history="$state/box-history"
      mkdir -p "$state"
      self=$(realpath "$0")
      # Actions that are verbs of this command name it as `ai`
      PATH="$(dirname "$self"):$PATH"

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
        pw-play "$file" &
        echo $! >"$runtime/speaking"
        wait $! || true
        rm -f "$file" "$runtime/speaking"
      }

      speaking() { [ -f "$runtime/speaking" ] && kill -0 "$(cat "$runtime/speaking")" 2>/dev/null; }

      # quiet: stop what is being read aloud
      quiet() {
        if speaking; then kill "$(cat "$runtime/speaking")"; fi
        rm -f "$runtime/speaking"
      }

      pick_text() { ${dmenu "What to do with the text on the first line"}; }
      # One line of at most 70 characters
      preview() { tr -s "[:space:]" " " | cut -c 1-70; }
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
      # then rendered as Markdown in a pager. Stdin is the material.
      # With `copy` set (to the tool's label) the answer is text to paste: it
      # is put on the clipboard and shown as it is
      window() {
        local job
        job=$(mktemp -d "$runtime/job-XXXXXX")
        cat >"$job/input"
        printf '%s\0' "$@" >"$job/args"
        if [ -n "''${copy:-}" ]; then echo "$copy" >"$job/copy"; fi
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
        if [ "$ok" = true ] && [ -f "$job/copy" ]; then
          # Away from this terminal: wl-copy stays behind to serve the
          # clipboard, and a window is not closed while its terminal is open
          setsid wl-copy --trim-newline <"$job/answer" >/dev/null 2>&1
          clear
          {
            printf '\033[2m%s: copied to the clipboard. q closes.\033[0m\n\n' "$(cat "$job/copy")"
            cat "$job/answer"
          } | less -Rc
        elif [ "$ok" = true ]; then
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
        local tool=$1 input=$2 image=''${3:-} prompt output result label args=()
        prompt=$(jq -r '.prompt // ""' <<<"$tool")
        output=$(jq -r '.output' <<<"$tool")
        if [ -n "$image" ]; then
          # No text to work on: the instruction is the prompt itself
          args=(--image "$image" -- "$prompt")
        elif [ -n "$prompt" ]; then
          args=(--system "$prompt")
        fi
        label=$(jq -r .label <<<"$tool")
        if [ "$output" = window ]; then
          window "''${args[@]}" <<<"$input"
          return
        elif [ "$output" = clipboard ] && [ -n "$prompt" ]; then
          copy=$label window "''${args[@]}" <<<"$input"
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
            summary = "Copied: $label";
            body = "\${result:0:300}";
            timeout = 10000;
          }}
        fi
      }

      # Tools on the selection or the clipboard, whichever changed last (the
      # ai-selection-watch service keeps the two timestamps; without them
      # the selection). The menu's first line shows the text it acts on and
      # a last line switches to the other one
      text() {
        local primary clipboard source=primary input other label tool
        primary=$(wl-paste --primary --no-newline --type text 2>/dev/null || true)
        clipboard=$(wl-paste --no-newline --type text 2>/dev/null || true)
        if [ -z "''${primary//[[:space:]]/}" ]; then
          source=clipboard
        elif [ -n "''${clipboard//[[:space:]]/}" ] && [ "$runtime/clipboard" -nt "$runtime/primary" ]; then
          source=clipboard
        fi
        while true; do
          if [ "$source" = primary ]; then input=$primary other=$clipboard; else input=$clipboard other=$primary; fi
          if [ -z "''${input//[[:space:]]/}" ]; then
            ${notify {
              summary = "Nothing selected";
              body = "Select or copy some text first";
            }}
            return 1
          fi
          label=$(
            {
              if speaking; then echo "Stop reading aloud"; fi
              if [ "$source" = primary ]; then echo "Selected: $(preview <<<"$input")"; else echo "Copied: $(preview <<<"$input")"; fi
              jq -r '.[].label' ${textTools}
              if [ -n "''${other//[[:space:]]/}" ] && [ "$other" != "$input" ]; then
                if [ "$source" = primary ]; then echo "Use the clipboard instead: $(preview <<<"$other")"; else echo "Use the selection instead: $(preview <<<"$other")"; fi
              fi
            } | pick_text
          ) || return 0
          case "$label" in
            "Use the clipboard instead: "*) source=clipboard ;;
            "Use the selection instead: "*) source=primary ;;
            "Stop reading aloud") quiet; return ;;
            *)
              tool=$(jq -ce --arg label "$label" 'map(select(.label == $label))[0] // empty' ${textTools}) || continue
              run_tool "$tool" "$input"
              return
              ;;
          esac
        done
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
          ${notify {
            summary = "Not done";
            body = "The model asked for an action that does not exist: $name";
          }}
          return 1
        fi
        description=$(jq -r '.description' <<<"$spec")
        if ! out=$(jq -r --argjson spec "$spec" ${escapeShellArg inputs.self.lib.actionArgv} <<<"$call" 2>/dev/null); then
          ${notify {
            summary = "Not done";
            body = "$description: the model gave arguments that are not allowed";
          }}
          return 1
        fi
        while IFS= read -r line; do argv+=("$(base64 -d <<<"$line")"); done <<<"$out"
        if [ "$(jq -r '.confirm' <<<"$spec")" = true ]; then
          [ "$(printf 'Yes: %s\nNo\n' "$description" | pick_confirm)" != No ] || return 0
        fi
        status=0
        out=$("''${argv[@]}" 2>&1) || status=$?
        if [ "$status" -ne 0 ]; then
          ${notify {
            summary = "Failed: $description";
            body = "\${out:0:300}";
            urgency = "normal";
          }}
        elif [ "''${#out}" -gt 300 ] || [ "$(wc -l <<<"$out")" -gt 6 ]; then
          window_text <<<"$out"
        else
          ${notify {
            summary = "$description";
            body = "\${out:-Done}";
          }}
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
          ${notify {
            summary = "No answer from the AI server";
            body = "It may be asleep or off the tailnet";
          }}
          return 1
        fi
      }

      # Error-priority journal lines as "count<TAB>source<TAB>message", numbers
      # and ids folded so repeats of one message count together; at most six
      # messages per source. The arguments select the period (journalctl)
      journal_errors() {
        journalctl -p err -o json --no-pager "$@" 2>/dev/null \
          | jq -r '[ (._SYSTEMD_USER_UNIT // ._SYSTEMD_UNIT // .SYSLOG_IDENTIFIER // "unknown"),
                     (.MESSAGE | tostring | gsub("[\\t\\n]"; " ") | .[0:300]) ] | @tsv' \
          | sed -E 's/[0-9a-f]{8,}|[0-9]+/N/g' | sort | uniq -c | sort -rn \
          | awk '{ count = $1; sub(/^ *[0-9]+ /, ""); split($0, field, "\t")
                   if (seen[field[1]]++ < 6) print count "\t" $0 }'
      }

      failed_units() { systemctl "$1" --failed --no-legend --plain | awk '{ print $1 }'; }

      # What systemd and the journal say about one unit
      unit_report() {
        local scope=$1 unit=$2
        echo "## $unit (''${scope#--} unit): systemctl status"
        systemctl "$scope" status --no-pager --lines 0 -- "$unit" 2>&1 || true
        echo "## $unit: last journal lines"
        journalctl "$scope" -u "$unit" -b -n 40 --no-pager -o cat 2>&1 | cut -c 1-400 || true
      }

      # why [unit]: what is wrong with the unit, or with the system (failed
      # units, else the errors logged since boot)
      why() {
        local unit=''${1:-} scope report="" args=()
        if [ -n "$unit" ]; then
          scope=--system
          if systemctl --user cat -- "$unit" >/dev/null 2>&1; then scope=--user; fi
          report=$(unit_report "$scope" "$unit")
        else
          for scope in --system --user; do
            while IFS= read -r unit; do
              [ -n "$unit" ] || continue
              report+=$(unit_report "$scope" "$unit")$'\n'
            done < <(failed_units "$scope")
          done
          if [ -z "$report" ]; then
            report=$(journal_errors -b | head -n 60)
            if [ -z "$report" ]; then
              echo "No failed units and no errors in the journal since boot."
              return
            fi
            report="No unit has failed. Errors in the journal since boot (count, source, message):"$'\n'"$report"
          fi
        fi
        if [ -t 1 ]; then args+=(--stream); fi
        ask "''${args[@]}" --system ${escapeShellArg whyPrompt} <<<"$report"
      }

      # changes: what the newest system generation changed, from nvd
      changes() {
        local generations=() diff args=()
        mapfile -t generations < <(find /nix/var/nix/profiles -maxdepth 1 -name 'system-*-link' | sort -V | tail -n 2)
        [ "''${#generations[@]}" -eq 2 ] || die "changes: fewer than two system generations"
        diff=$(nvd --color never diff "''${generations[@]}")
        printf '%s\n\n' "$diff"
        if [ -t 1 ]; then args+=(--stream); fi
        ask "''${args[@]}" --system ${escapeShellArg changesPrompt} <<<"$diff"
      }

      # A kept run as material: its output without terminal control sequences
      # and redraws (the last copy of a repeated line stays), and the builder
      # log nix points at
      run_material() {
        local dir=$1 derivation
        echo "Command: $(cat "$dir/command"), exit status $(cat "$dir/status")"
        echo "## End of its output"
        sed -E 's/\x1b\[[0-9;?]*[a-zA-Z]//g; s/\x1b\][^\x07]*\x07//g; s/\r/\n/g' "$dir/log" \
          | grep -av '^[[:space:]]*$' | tac | awk '!seen[$0]++' | head -n 120 | tac | cut -c 1-400
        derivation=$(grep -aoE "nix log /nix/store/[^' ]+\.drv" "$dir/log" | tail -n 1 | cut -d ' ' -f 3 || true)
        if [ -n "$derivation" ]; then
          echo "## nix log $derivation"
          nix log "$derivation" 2>/dev/null | tail -n 40 | cut -c 1-400 || true
        fi
      }

      # run CMD...: the command on this terminal; when it fails its output is
      # kept and a notification offers the explanation
      run() {
        [ $# -gt 0 ] || die "run: no command"
        local dir status=0
        mkdir -p "$state/runs"
        dir=$(mktemp -d "$state/runs/$(date +%Y%m%d-%H%M%S)-XXXX")
        printf '%s' "$*" >"$dir/command"
        pwd >"$dir/cwd"
        script -qefc "$(printf '%q ' "$@")" "$dir/log" || status=$?
        if [ "$status" -eq 0 ]; then
          rm -rf "$dir"
          return
        fi
        echo "$status" >"$dir/status"
        # The ten newest failures are kept
        find "$state/runs" -mindepth 1 -maxdepth 1 -type d | sort -r | tail -n +11 | xargs -r rm -rf
        echo "ai: the command failed ($status); 'ai explain' says why" >&2
        setsid -f "$self" _failed "$dir" >/dev/null 2>&1 || true
        return "$status"
      }

      # The notification of a failed run; Explain opens the answer window.
      # Where the command ran decides the backend: one that failed in a work
      # path is explained by Claude
      failed() {
        local dir=$1 command status key
        command=$(cut -c 1-60 "$dir/command")
        status=$(cat "$dir/status")
        key=$(${
          notify {
            summary = "Failed: $command";
            body = "Exit status $status";
            urgency = "normal";
            timeout = 30000;
            actions.explain = "Explain";
          }
        }) || true
        [ "$key" = explain ] || return 0
        run_material "$dir" | window --from "$(cat "$dir/cwd")" --system ${escapeShellArg runPrompt}
      }

      # explain: the newest failed run, here in the terminal
      explain() {
        local dir args=()
        dir=$(find "$state/runs" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | tail -n 1)
        [ -n "$dir" ] || die "explain: no failed run kept (start the command with 'ai run')"
        if [ -t 1 ]; then args+=(--stream); fi
        run_material "$dir" | ask "''${args[@]}" --from "$(cat "$dir/cwd")" --system ${escapeShellArg runPrompt}
      }

      # review [--dry-run]: what the timer runs. The errors logged since the
      # last run, judged by the model, the ones worth fixing filed as Deck
      # cards. The model can only name sources that are in the journal, and
      # the evidence on a card is the journal's own lines
      review() {
        local dry=false now since material sources schema answer source title explanation card count=0
        local stamp="$state/review-since" filed="$state/review-filed"
        if [ "''${1:-}" = --dry-run ]; then dry=true; fi
        now=$(date +%s)
        since=$(cat "$stamp" 2>/dev/null || echo $((now - 86400)))
        touch "$filed"
        # Without the sources that got a card in the last 30 days
        material=$(
          {
            journal_errors --since "@$since"
            { failed_units --system; failed_units --user; } | awk 'NF { print "1\t" $1 "\tThe unit is in the failed state" }'
          } | awk -F '\t' -v limit=$((now - 30 * 86400)) '
                pass == 1 { if ($2 > limit) known[$1] = 1; next }
                !($2 in known)' pass=1 "$filed" pass=2 - | head -n 120
        )
        if [ -z "$material" ]; then
          echo "Nothing new since $(date -d "@$since" '+%F %H:%M')."
          [ "$dry" = true ] || echo "$now" >"$stamp"
          return
        fi
        sources=$(cut -f 2 <<<"$material" | sort -u | jq -R . | jq -cs .)
        schema=$(mktemp "$runtime/review-XXXXXX.json")
        jq -n --argjson sources "$sources" '{
          type: "object", required: [ "problems" ],
          properties: { problems: { type: "array", items: {
            type: "object", required: [ "source", "title", "explanation", "severity" ],
            properties: {
              source: { type: "string", enum: $sources },
              title: { type: "string" },
              explanation: { type: "string" },
              severity: { type: "string", enum: [ "noise", "low", "medium", "high" ] } } } } } }' >"$schema"
        answer=$(ask --system ${escapeShellArg reviewPrompt} --schema "$schema" <<<"$material") || { rm -f "$schema"; return 1; }
        rm -f "$schema"
        while IFS=$'\t' read -r source title explanation; do
          count=$((count + 1))
          title="$source: ''${title:0:80}"
          if [ "$dry" = true ]; then
            printf 'would file: %s\n  %s\n' "$title" "$explanation"
            continue
          fi
          card=$(
            {
              echo "$explanation"
              echo
              echo "Filed by the daily journal review on $(uname -n) (modules/ai). The explanation is a small model's reading; the lines below are the journal's own (count, message)."
              echo
              echo '```'
              awk -F '\t' -v source="$source" '$2 == source { print $1 "x  " $3 }' <<<"$material"
              echo '```'
            } | deck add ${escapeShellArg cfg.journalReview.board} ${escapeShellArg cfg.journalReview.stack} "$title" -d - \
                  -l ${escapeShellArg cfg.journalReview.label}
          ) || return 1
          printf '%s\t%s\t%s\n' "$source" "$now" "$card" >>"$filed"
          echo "filed $card: $title"
        done < <(jq -r --argjson sources "$sources" '
          [ .problems[] | select(.severity == "medium" or .severity == "high")
            | select(.title != "" and .explanation != "")
            | select(.source as $source | $sources | index($source)) ]
          | unique_by(.source)[]
          | [ .source, .title, .explanation ] | map(gsub("[\\t\\n]"; " ")) | @tsv' <<<"$answer")
        [ "$count" -gt 0 ] || echo "Nothing worth a card."
        if [ "$dry" = false ]; then
          echo "$now" >"$stamp"
          if [ "$count" -gt 0 ]; then
            ${notify {
              summary = "Journal review";
              body = "$count new card(s) on ${cfg.journalReview.board}";
            }}
          fi
        fi
      }

      case "''${1:-}" in
        ask) shift; ask "$@" ;;
        transcribe) transcribe "''${2:-}" ;;
        speak) speak ;;
        backend) backend_for "''${2:?ai backend PATH}" ;;
        box) box ;;
        text) text ;;
        screen) screen "''${2:-}" ;;
        why) why "''${2:-}" ;;
        changes) changes ;;
        run) shift; run "$@" ;;
        explain) explain ;;
        quiet) quiet ;;
        review) review "''${2:-}" ;;
        _window) show "''${2:?}" ;;
        _act) act "''${2:?}" ;;
        _failed) failed "''${2:?}" ;;
        *)
          echo "usage: ai ask [--from PATH] [--system TEXT] [--schema FILE] [--image FILE] [--model NAME] [--stream] [--notify] [PROMPT...]" >&2
          echo "       ai transcribe FILE | speak | quiet | backend PATH | box | text | screen [IMAGE]" >&2
          echo "       ai why [UNIT] | changes | run CMD... | explain | review [--dry-run]" >&2
          exit 64
          ;;
      esac
    '';
  };

  # nh's switch through `ai run`: a failed rebuild offers its explanation
  rebuild = pkgs.writeShellApplication {
    name = "rebuild";
    text = ''
      exec ${getExe ai} run ${getExe config.programs.nh.package} os "''${1:-switch}" "''${@:2}"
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

    journalReview = {
      enable = mkEnableOption ''
        the daily review of the journal: new errors and failed units are judged
        by the home model and the ones worth fixing become Deck cards
      '';
      board = mkOption {
        type = types.str;
        example = "nix-home";
        description = "Deck board the cards are filed on";
      };
      stack = mkOption {
        type = types.str;
        default = "Backlog";
        description = "Stack of that board";
      };
      label = mkOption {
        type = types.str;
        default = "health";
        description = "Label the cards get; it has to exist on the board (`deck new-label`)";
      };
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

  config = mkIf cfg.enable (mkMerge [
    { my.ai.actions = fleetActions; }
    {
      assertions = [
        {
          assertion = cfg.workPaths == [ ] || config.my.development.enable;
          message = "my.ai.workPaths sends work content to Claude Code, which my.development installs.";
        }
        {
          assertion = !cfg.journalReview.enable || config.my.deck.enable;
          message = "my.ai.journalReview files its findings with the deck command (my.deck).";
        }
      ];

      home.packages = [ ai ] ++ optional config.programs.nh.enable rebuild;

      # When the selection and the clipboard last changed, for `ai text`
      systemd.user.services.ai-selection-watch = {
        Unit = {
          Description = "Note when the selection and the clipboard change";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = pkgs.writeShellScript "ai-selection-watch" ''
            mkdir -p "$XDG_RUNTIME_DIR/ai"
            cd "$XDG_RUNTIME_DIR/ai"
            ${pkgs.wl-clipboard}/bin/wl-paste --primary --watch ${pkgs.coreutils}/bin/touch primary &
            ${pkgs.wl-clipboard}/bin/wl-paste --watch ${pkgs.coreutils}/bin/touch clipboard &
            wait -n
          '';
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };

      # Daily, and at the next login when the laptop was off or asleep
      systemd.user.services.ai-journal-review = mkIf cfg.journalReview.enable {
        Unit.Description = "Review the journal's new errors and file the ones worth fixing in Deck";
        Service = {
          Type = "oneshot";
          ExecStart = "${getExe ai} review";
        };
      };
      systemd.user.timers.ai-journal-review = mkIf cfg.journalReview.enable {
        Unit.Description = "Daily journal review";
        Timer = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "10min";
        };
        Install.WantedBy = [ "timers.target" ];
      };

      my.ai.actions.stop_reading = {
        description = "Stop reading aloud (be quiet)";
        command = [
          "ai"
          "quiet"
        ];
      };
      my.ai.actions.explain_failures = {
        description = "Explain what is failing on this machine (failed services, errors in the journal)";
        command = [
          "ai"
          "why"
        ];
      };
      my.ai.actions.system_changes = {
        description = "Show what the last system rebuild changed (package upgrades)";
        command = [
          "ai"
          "changes"
        ];
      };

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
    }
  ]);
}
