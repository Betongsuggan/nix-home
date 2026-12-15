# Agent supervision: the running Claude Code sessions as a desktop feature.
# `claude agents --json` is the one source of truth, so a session started by
# hand in nvim and one started with `agents new` are treated alike. See SPEC.md
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;

let
  cfg = config.my.agents;
  wm = config.my.window-manager;
  colors = config.my.theming.colors;
  notify = config.my.notifications.send;

  projects = pkgs.writeText "agents-projects.json" (builtins.toJSON cfg.projects);

  # One card per session; closing it (focus, or the agent moving on) ends the
  # command, choosing an action prints its key after the id
  card =
    urgency:
    notify {
      category = "agents";
      inherit urgency;
      summary = "\$2";
      body = "\$3";
      printId = true;
      actions = {
        default = "Focus";
        focus = "Focus";
      };
    };

  rgb = color: "rgb(${removePrefix "#" color})";

  agents = pkgs.writeShellApplication {
    name = "agents";
    runtimeInputs =
      (with pkgs; [
        coreutils
        gawk
        gnugrep
        gnused
        jq
        util-linux
        systemd
        hyprland
        neovim-unwrapped
        git
      ])
      ++ [ config.my.development.claudeCode ]
      ++ optional config.my.deck.enable config.my.deck.package
      ++ optional config.my.direnv.enable pkgs.direnv;
    text = ''
      runtime="''${XDG_RUNTIME_DIR:-/tmp}/agents"
      tasks="''${XDG_STATE_HOME:-$HOME/.local/state}/agents"
      mkdir -p "$runtime" "$tasks"
      self=$(realpath "$0")

      pick_agent() { ${config.my.launcher.dmenu { prompt = "Agents"; }}; }
      pick_project() { ${config.my.launcher.dmenu { prompt = "Project"; }}; }
      pick_task() { ${config.my.launcher.dmenu { prompt = "Task: a card, or type a title"; }}; }
      message() { ${
        notify {
          category = "agents";
          urgency = "low";
          summary = "$1";
          timeout = 3000;
        }
      } >/dev/null; }

      # The tasks `agents new` started, by session name
      tasks_json() {
        local files=("$tasks"/*.json)
        if [ -e "''${files[0]}" ]; then
          jq -s 'map(select(.name != null) | {(.name): .}) | add // {}' "''${files[@]}"
        else
          echo '{}'
        fi
      }

      # Every session with its state, its window (the first ancestor process
      # that owns a Hyprland window) and the nvim it runs in, most urgent first
      rows() {
        local sessions clients extra="" pid p addr nvim previous key value branches dir
        local -A owner=()
        sessions=$(claude agents --json 2>/dev/null) || sessions='[]'
        clients=$(hyprctl -j clients 2>/dev/null) || clients='[]'
        previous=$(cat "$runtime/state.json" 2>/dev/null) || previous='{}'
        # /proc is read with builtins: this runs on every state change
        while read -r p addr; do
          owner[$p]=''${owner[$p]:-$addr}
        done < <(jq -r '.[] | "\(.pid) \(.address)"' <<<"$clients")
        for pid in $(jq -r '.[].pid' <<<"$sessions"); do
          [ -r "/proc/$pid/environ" ] || continue
          nvim=""
          while IFS= read -r -d "" value; do
            if [[ $value == NVIM=* ]]; then nvim=''${value#NVIM=}; fi
          done <"/proc/$pid/environ"
          addr=""
          p=$pid
          while [ -n "$p" ] && [ "$p" -gt 1 ]; do
            addr=''${owner[$p]:-}
            if [ -n "$addr" ] || [ ! -r "/proc/$p/status" ]; then break; fi
            while read -r key value; do
              if [ "$key" = PPid: ]; then p=$value; fi
            done <"/proc/$p/status"
          done
          extra+="$pid"$'\t'"$addr"$'\t'"$nvim"$'\n'
        done
        extra=$(jq -R -s 'split("\n") | map(select(. != "") | split("\t")
          | { (.[0]): { address: .[1], nvim: .[2] } }) | add // {}' <<<"$extra")
        # The branch of each directory holding a session that still has
        # Claude Code's placeholder name (<directory>-<two hex digits>)
        branches=$(jq -r '.[] | select((.name // "") | test("-[0-9a-f]{2}$")) | .cwd' <<<"$sessions" | sort -u \
          | while IFS= read -r dir; do
            printf '%s\t%s\n' "$dir" "$(git -C "$dir" branch --show-current 2>/dev/null || true)"
          done | jq -R -s 'split("\n") | map(select(. != "") | split("\t") | { (.[0]): (.[1] // "") }) | add // {}')
        jq -n --argjson sessions "$sessions" --argjson clients "$clients" --argjson extra "$extra" \
          --argjson previous "$previous" --argjson tasks "$(tasks_json)" --argjson branches "$branches" '
          def state: if .status == "waiting" then "waiting" elif .status == "idle" then "idle" else "busy" end;
          def plain: gsub("[^A-Za-z0-9 ._/()-]"; "");
          [ $sessions[]
            | . as $s
            | ($extra[.pid | tostring] // {}) as $w
            | ([$clients[] | select(.address == $w.address)][0]) as $window
            | ($previous[.sessionId] // {}) as $before
            | state as $state
            | (.name // .sessionId[0:8]) as $name
            | (.cwd | split("/") | last) as $directory
            | ($branches[.cwd] // "") as $branch
            # A placeholder says nothing; the branch at least says what for
            | (if ($name | startswith($directory + "-")) and ($name | test("-[0-9a-f]{2}$"))
                  and ($branch | IN("", "main", "master") | not)
               then "\($name) (\($branch))" else $name end) as $display
            | { waiting: "●", idle: "○", busy: "◌" }[$state] as $glyph
            | (if $state == "waiting" then (.waitingFor // "needs you")
               elif $state == "idle" then "your turn" else "working" end) as $label
            | {
                sessionId, pid, cwd,
                name: $name,
                display: $display,
                project: (.cwd | sub("/\\.claude/worktrees/[^/]+$"; "") | split("/") | last),
                state: $state,
                glyph: $glyph,
                label: $label,
                title: "\($glyph) \($display | plain) · \($label | plain)",
                address: ($w.address // ""),
                nvim: ($w.nvim // ""),
                workspace: ($window.workspace.name // ""),
                since: (if $before.state == $state then $before.since else (now | floor) end),
                task: ($tasks[$name] // null)
              }
          ] | sort_by([{ waiting: 0, idle: 1, busy: 2 }[.state], .since])'
      }

      # rows() takes about a second (claude starts node); the watcher's last
      # answer is as good while it is fresh
      fresh_rows() {
        local age
        if [ -f "$runtime/rows.json" ]; then
          age=$(($(date +%s) - $(stat -c %Y "$runtime/rows.json")))
          if [ "$age" -lt ${toString (cfg.pollInterval + 30)} ]; then
            cat "$runtime/rows.json"
            return
          fi
        fi
        rows
      }

      summary_of() {
        jq -r '[ (map(select(.state == "waiting")) | length | select(. > 0) | "\(.) waiting"),
                 (map(select(.state == "idle")) | length | select(. > 0) | "\(.) your turn"),
                 (map(select(.state == "busy")) | length | select(. > 0) | "\(.) working") ] | join(" · ")'
      }

      focus_row() {
        local addr
        addr=$(jq -r '.address' <<<"$1")
        if [ -z "$addr" ]; then
          message "$(jq -r '.name' <<<"$1") has no window"
          return 1
        fi
        hyprctl dispatch focuswindow "address:$addr" >/dev/null
      }

      # Windows on the special workspace `agents`
      hidden_count() {
        hyprctl -j clients | jq '[ .[] | select(.workspace.name == "special:agents") ] | length'
      }

      # Show or hide the agents workspace. An empty special workspace only
      # dims the screen and takes the focus away, so it is never shown empty
      toggle_workspace() {
        if hyprctl -j monitors | jq -e 'any(.[]; .specialWorkspace.name == "special:agents")' >/dev/null \
          || [ "$(hidden_count)" -gt 0 ]; then
          hyprctl dispatch togglespecialworkspace agents >/dev/null
        else
          message "No sessions on the agents workspace"
        fi
      }

      close_card() {
        local id
        [ -f "$runtime/card-$1" ] || return 0
        id=$(cat "$runtime/card-$1")
        rm -f "$runtime/card-$1"
        [ -n "$id" ] || return 0
        busctl --user call org.freedesktop.Notifications /org/freedesktop/Notifications \
          org.freedesktop.Notifications CloseNotification u "$id" >/dev/null 2>&1 || true
      }

      # send_card <session> <summary> <body> <urgency>
      send_card() {
        local session=$1 urgency=$4
        close_card "$session"
        (
          if [ "$urgency" = low ]; then ${card "low"}; else ${card "normal"}; fi | {
            read -r id || exit 0
            echo "$id" >"$runtime/card-$session"
            if read -r _; then "$self" focus "$session"; fi
          }
        ) >/dev/null 2>&1 &
      }

      # Set (or with an empty title, release) the title of the terminal an
      # nvim runs in. The title has no quotes: rows() strips them
      nvim_title() {
        [ -S "$1" ] || return 0
        timeout 2 nvim --server "$1" --remote-expr \
          "luaeval('(function(t) vim.o.titlestring = t; vim.o.title = t ~= \"\" end)(_A)', '$2')" \
          >/dev/null 2>&1 || true
      }

      # Bring titles, border tags and notification cards in line with the
      # sessions' states
      sync() {
        local data previous active first=false
        data=$(rows)
        [ -f "$runtime/state.json" ] || first=true
        previous=$(cat "$runtime/state.json" 2>/dev/null) || previous='{}'
        active=$(hyprctl -j activewindow 2>/dev/null | jq -r '.address // ""') || active=""

        # Borders: one agent-<state> tag per window, its most urgent session's
        hyprctl -j clients | jq -r --argjson data "$data" '
          ($data | map(select(.address != "")) | group_by(.address)
            | map({ (.[0].address): "agent-\(.[0].state)" }) | add // {}) as $want
          | .[] | .address as $a
          | (.tags | map(select(startswith("agent-")))) as $have
          | ($have[] | select(. != $want[$a]) | "-\(.) \($a)"),
            ($want[$a] // empty | select(. as $t | $have | index($t) | not) | "+\(.) \($a)")' \
          | while read -r tag addr; do
            hyprctl dispatch tagwindow -- "$tag" "address:$addr" >/dev/null
          done

        # Titles: the most urgent session of each nvim names its window
        jq -r --argjson previous "$previous" '
          (map(select(.nvim != "")) | group_by(.nvim) | map(.[0])) as $named
          | ($named[] | select($previous[.sessionId].title != .title) | "\(.nvim)\t\(.title)"),
            ([$previous[] | select((.nvim // "") != "") | .nvim] | unique
              | map(select(. as $n | $named | map(.nvim) | index($n) | not))[] | "\(.)\t")' <<<"$data" \
          | while IFS=$'\t' read -r socket title; do
            nvim_title "$socket" "$title"
          done

        # Cards: when an agent starts waiting or hands the turn back, unless
        # its window has the focus; gone when it moves on or is looked at
        jq -r --argjson previous "$previous" '.[]
          | [ .sessionId, .state, ($previous[.sessionId].state // "new"), .address, .display, .label ] | @tsv' <<<"$data" \
          | while IFS=$'\t' read -r session state before addr name label; do
            if [ -n "$addr" ] && [ "$addr" = "$active" ]; then
              close_card "$session"
            elif [ "$state" != "$before" ] && [ "$first" = false ]; then
              case "$state" in
                waiting) send_card "$session" "$name" "$label" normal ;;
                idle) if [ "$before" = busy ]; then send_card "$session" "$name" "Done, your turn" low; else close_card "$session"; fi ;;
                *) close_card "$session" ;;
              esac
            fi
          done
        jq -r --argjson data "$data" 'keys - ($data | map(.sessionId)) | .[]' <<<"$previous" \
          | while read -r session; do close_card "$session"; done

        echo "$data" >"$runtime/rows.json.tmp"
        mv "$runtime/rows.json.tmp" "$runtime/rows.json"
        jq 'map({ (.sessionId): { state, since, address, nvim, title } }) | add // {}' <<<"$data" \
          >"$runtime/state.json.tmp"
        mv "$runtime/state.json.tmp" "$runtime/state.json"
      }

      slug() {
        tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//' | cut -c 1-40 | sed -E 's/-+$//'
      }

      # A project, then a Deck card (or a typed title, or nothing): a named
      # session on the agents workspace
      new() {
        local project path worktree board stack cards="" choice title="" cardid="" description="" name prompt
        project=$(jq -r 'keys[]' ${projects} | pick_project) || return 0
        [ -n "$project" ] || return 0
        path=$(jq -r --arg p "$project" '.[$p].path // empty' ${projects})
        if [ -z "$path" ]; then
          message "No project $project (my.agents.projects)"
          return 1
        fi
        worktree=$(jq -r --arg p "$project" '.[$p].worktree' ${projects})
        board=$(jq -r --arg p "$project" '.[$p].deckBoard // empty' ${projects})
        stack=$(jq -r --arg p "$project" '.[$p].deckStack' ${projects})

        if [ -n "$board" ]; then
          cards=$(deck board "$board" --json \
            | jq -r '.[] | select(.title != "Done") | .cards[]? | "#\(.id)  \(.title)"') || cards=""
        fi
        choice=$(printf '%s\n' "Blank session" "$cards" | sed '/^$/d' | pick_task) || return 0
        case "$choice" in
          "") return 0 ;;
          "Blank session") ;;
          "#"[0-9]*)
            cardid=''${choice%%  *}
            cardid=''${cardid#\#}
            title=''${choice#*  }
            description=$(deck card "$cardid" --json | jq -r '.description // ""') || description=""
            ;;
          *)
            title=$choice
            if [ -n "$board" ]; then cardid=$(deck add "$board" "$stack" "$title"); fi
            ;;
        esac

        if [ -n "$title" ]; then
          name=$(slug <<<"$title")
          [ -z "$cardid" ] || name="$cardid-$name"
          prompt=$title
          [ -z "$cardid" ] || prompt="Deck card $cardid on the $board board: $title"
          [ -z "$description" ] || prompt+=$'\n\n'"$description"
        else
          name=""
          prompt=""
        fi
        git -C "$path" rev-parse --git-dir >/dev/null 2>&1 || worktree=false

        file="$tasks/''${name:-blank-$$}.json"
        jq -n --arg name "$name" --arg project "$project" --arg path "$path" --arg board "$board" \
          --arg card "$cardid" --arg title "$title" --arg prompt "$prompt" --argjson worktree "$worktree" \
          '{ name: (if $name == "" then null else $name end), project: $project, path: $path,
             worktree: $worktree, board: $board, card: $card, title: $title, prompt: $prompt }' >"$file"
        # Not silent: the special workspace comes up with the new session focused
        hyprctl dispatch exec "[workspace special:agents] ${config.my.terminal.execCommand} $self run $(basename "$file" .json)" >/dev/null

        if [ -n "$cardid" ]; then
          deck move "$cardid" "$stack" >/dev/null || true
          deck comment "$cardid" "Agent session $name started on $(hostname) ($(date +%F))" >/dev/null || true
        fi
        message "Started ''${name:-a session} in $project"
      }

      # The terminal's program for a task `new` wrote: claude, named after the
      # task, in its own worktree, with the project's direnv environment
      run() {
        local file="$tasks/$1.json" name prompt args=()
        cd "$(jq -r '.path' "$file")"
        name=$(jq -r '.name // ""' "$file")
        prompt=$(jq -r '.prompt' "$file")
        if [ -n "$name" ]; then
          args+=(--name "$name")
          if [ "$(jq -r '.worktree' "$file")" = true ]; then args+=(--worktree "$name"); fi
        else
          rm -f "$file"
        fi
        [ -z "$prompt" ] || args+=("$prompt")
        if [ -f .envrc ] && command -v direnv >/dev/null; then
          exec direnv exec . claude "''${args[@]}"
        fi
        exec claude "''${args[@]}"
      }

      case "''${1:-list}" in
        list)
          if [ "''${2:-}" = --json ]; then
            rows
          else
            rows | jq -r '.[] | [ .glyph, .display, .project, .label, .workspace ] | @tsv' | column -t -s $'\t'
          fi
          ;;
        summary)
          fresh_rows | summary_of
          ;;
        focus)
          row=$(fresh_rows | jq -c --arg k "''${2:?agents focus <session id or name>}" \
            'map(select(.sessionId == $k or .name == $k))[0] // empty')
          if [ -z "$row" ]; then
            echo "agents: no session $2" >&2
            exit 1
          fi
          focus_row "$row"
          ;;
        workspace)
          toggle_workspace
          ;;
        next)
          # The longest-waiting agent that is not already in front; then the
          # ones whose turn it is
          active=$(hyprctl -j activewindow | jq -r '.address // ""')
          row=$(fresh_rows | jq -c --arg a "$active" \
            'map(select(.state != "busy" and .address != "" and .address != $a))[0] // empty')
          if [ -z "$row" ]; then message "No agent is waiting"; else focus_row "$row"; fi
          ;;
        pick)
          data=$(fresh_rows)
          # The launcher shows plain lines in a proportional font: the state
          # is told from the name by a dot in the border's colour and by case
          menu=$(jq -r '.[]
            | { waiting: "🟠", idle: "🟢", busy: "⚪" }[.state] as $dot
            | (if .state == "waiting" then "WAITING: \(.label)"
               elif .state == "idle" then "YOUR TURN" else "WORKING" end) as $state
            | "\($dot)  \(.display)   —   \($state)   ·   \(.project)"' <<<"$data")
          workspace=""
          if [ "$(hidden_count)" -gt 0 ]; then workspace="Show the agents workspace"; fi
          choice=$(printf '%s\n' "$menu" "+ New task" "$workspace" | sed '/^$/d' | pick_agent) || exit 0
          case "$choice" in
            "") ;;
            "+ New task") new ;;
            "Show the agents workspace") toggle_workspace ;;
            *)
              index=$(grep -nxF -- "$choice" <<<"$menu" | head -n 1 | cut -d : -f 1) || exit 0
              focus_row "$(jq -c ".[$((index - 1))]" <<<"$data")"
              ;;
          esac
          ;;
        new) new ;;
        run) run "''${2:?agents run <task>}" ;;
        sync) sync ;;
        seen)
          # The window that just got the focus: its agents' cards are read
          [ -f "$runtime/state.json" ] || exit 0
          jq -r --arg a "''${2:-}" 'to_entries[] | select(.value.address == $a) | .key' "$runtime/state.json" \
            | while read -r session; do close_card "$session"; done
          ;;
        *)
          echo "usage: agents [list [--json] | summary | pick | next | focus <session> | workspace | new | sync]" >&2
          exit 64
          ;;
      esac
    '';
  };

  # Runs `agents sync` when a session's state changes. Claude Code rewrites
  # ~/.claude/sessions/<pid>.json on every change (an internal file, so it is
  # only the trigger: `sync` reads `claude agents --json`), and a slow tick
  # covers the day those files move. Focus changes come from Hyprland's socket
  watch = pkgs.writeShellApplication {
    name = "agents-watch";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      inotify-tools
      jq
      socat
      agents
    ];
    text = ''
      if [ -z "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
        for instance in "$XDG_RUNTIME_DIR"/hypr/*/; do
          HYPRLAND_INSTANCE_SIGNATURE=$(basename "$instance")
        done
        export HYPRLAND_INSTANCE_SIGNATURE
      fi
      sessions="$HOME/.claude/sessions"
      mkdir -p "$sessions"

      fingerprint() {
        # Only what sync tells apart: the raw status also flips between busy
        # and shell on every tool call
        cat "$sessions"/*.json 2>/dev/null \
          | jq -c '[ .pid, (.status | if . == "waiting" or . == "idle" then . else "busy" end), .waitingFor, .name ]' 2>/dev/null \
          | md5sum
      }
      seen() { agents seen "0x''${1#*>>}" || true; }

      last=""
      {
        inotifywait -m -q -e close_write -e moved_to -e delete --format change "$sessions" &
        socat -u "UNIX-CONNECT:$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock" - \
          | grep --line-buffered '^activewindowv2>>' &
        while :; do
          echo tick
          sleep ${toString cfg.pollInterval}
        done
      } | while IFS= read -r event; do
        case "$event" in
          activewindowv2*) seen "$event" ;;
          tick)
            agents sync || true
            last=$(fingerprint)
            ;;
          *)
            # A burst of writes is one change
            while IFS= read -r -t 0.3 more; do
              case "$more" in activewindowv2*) seen "$more" ;; esac
            done
            now=$(fingerprint)
            if [ "$now" != "$last" ]; then
              agents sync || true
              last=$now
            fi
            ;;
        esac
      done
    '';
  };
in
{
  options.my.agents = {
    enable = mkEnableOption ''
      agent supervision: the `agents` command (session list, launcher inbox,
      task launcher) and the watcher that names and colours agent windows and
      sends a notification when one needs input
    '';

    projects = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            path = mkOption {
              type = types.str;
              description = "The checkout the session starts in.";
            };
            worktree = mkOption {
              type = types.bool;
              default = true;
              description = "Start each task in its own git worktree (`claude --worktree <task>`).";
            };
            deckBoard = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "The Deck board whose cards are offered as tasks; null for a project tracked elsewhere.";
            };
            deckStack = mkOption {
              type = types.str;
              default = "Doing";
              description = "The stack a started card moves to (and a typed title is created in).";
            };
          };
        }
      );
      default = { };
      example = literalExpression ''{ nix-home = { path = "/home/me/nix-home"; deckBoard = "nix-home"; }; }'';
      description = "Where `agents new` can start a task.";
    };

    pollInterval = mkOption {
      type = types.ints.positive;
      default = 600;
      description = "Seconds between the watcher's unconditional syncs, the safety net under the change trigger (state changes are picked up at once).";
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = agents;
      defaultText = literalMD "the `agents` command";
      description = "The `agents` command (for keybinds: Mod+I in modules/window-manager).";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = wm.enable && wm.backend == "hyprland";
        message = "my.agents maps sessions to windows through Hyprland (my.window-manager.backend = \"hyprland\")";
      }
      {
        assertion = config.my.development.enable;
        message = "my.agents needs Claude Code (my.development.enable)";
      }
      {
        assertion = config.my.deck.enable || all (p: p.deckBoard == null) (attrValues cfg.projects);
        message = "my.agents.projects.<name>.deckBoard needs my.deck";
      }
    ];

    home.packages = [ agents ];

    # A waiting agent's window is orange and a finished one green, focused or
    # In the ai box (modules/ai): "what are my agents doing", "start a new agent task"
    my.ai.actions = {
      agents_status = {
        description = "List the running Claude Code agent sessions and their state";
        command = [
          (getExe agents)
          "list"
        ];
      };
      new_agent_task = {
        description = "Start a new Claude Code agent task (opens the task picker)";
        command = [
          (getExe agents)
          "new"
        ];
      };
    };

    # Claude Code announces a waiting session itself through the terminal
    # (kitty turns that into a desktop notification), also when the session
    # is in view. The cards of this module replace it
    programs.kitty.settings.filter_notification = mkIf (config.my.terminal.backend == "kitty") ''title:"^Claude Code$"'';

    # Border by state, whether the window is focused or not; a working one
    # keeps the normal border
    my.window-manager.hyprland.windowRules = [
      "border_color ${rgb colors.orange} ${rgb colors.orange}, match:tag agent-waiting"
      "border_size 2, match:tag agent-waiting"
      "border_color ${rgb colors.bright.green} ${rgb colors.bright.green}, match:tag agent-idle"
    ];

    systemd.user.services.agents-watch = {
      Unit = {
        Description = "Name and colour agent windows, notify when an agent needs input";
        BindsTo = [ "hyprland-session.target" ];
        After = [ "hyprland-session.target" ];
      };
      Service = {
        ExecStart = getExe watch;
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "hyprland-session.target" ];
    };
  };
}
