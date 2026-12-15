# What this host lets the rest of the fleet do, by name: the declared
# actions are served to the fleet's admin identities through an SSH account
# that can run nothing else, and `fleet` calls another host's. See SPEC.md
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

let
  cfg = config.my.fleet-actions;
  selfLib = inputs.self.lib;
  host = config.my.common.host;

  serve = cfg.actions != { } && config.services.openssh.enable;

  actions = pkgs.writeText "fleet-actions.json" (builtins.toJSON cfg.actions);

  # list | call NAME [JSON | base64 of it]. A call runs the action's command
  # only after lib.actionArgv has checked the arguments
  act = pkgs.writeShellApplication {
    name = "fleet-act";
    runtimeInputs = with pkgs; [
      coreutils
      jq
    ];
    text = ''
      refuse() {
        echo "fleet-act: refused: $*" >&2
        exit 64
      }

      case "''${1:-}" in
        list)
          jq 'to_entries | map({ name: .key } + (.value | { description, parameters, confirm }))' ${actions}
          ;;
        call)
          name=''${2:-}
          given=''${3:-}
          [[ "$name" =~ ^[A-Za-z0-9_-]+$ ]] || refuse "no such action"
          spec=$(jq -c --arg name "$name" '.[$name] // empty' ${actions})
          [ -n "$spec" ] || refuse "no such action: $name"
          case "$given" in
            "") given="{}" ;;
            "{"*) ;;
            *) given=$(base64 -d <<<"$given" 2>/dev/null) || refuse "arguments are not JSON" ;;
          esac
          out=$(jq -n --argjson arguments "$given" '{ $arguments }' 2>/dev/null \
            | jq -r --argjson spec "$spec" ${escapeShellArg selfLib.actionArgv} 2>/dev/null) \
            || refuse "$name: an argument is missing, unknown or not allowed"
          argv=()
          while IFS= read -r line; do argv+=("$(base64 -d <<<"$line")"); done <<<"$out"
          export PATH="/run/current-system/sw/bin:$PATH"
          exec "''${argv[@]}"
          ;;
        *) refuse "''${1:-nothing}" ;;
      esac
    '';
  };

  # What the `fleet` account's keys are confined to
  dispatch = pkgs.writeShellScript "fleet-act-dispatch" ''
    read -r verb name given <<<"''${SSH_ORIGINAL_COMMAND-}"
    case "$verb" in
      list) exec ${getExe act} list ;;
      call) exec ${getExe act} call "$name" "$given" ;;
      *)
        echo "fleet-act: refused: ''${SSH_ORIGINAL_COMMAND-}" >&2
        exit 64 ;;
    esac
  '';

  # The other hosts that run fleet sshd, and how this one wakes them
  others = filterAttrs (name: h: name != host && (h.ssh.host or null) != null) selfLib.hosts;
  wakeCommand =
    name: h:
    let
      relay = h.wol.relay or null;
    in
    if relay == null || (h.wol.macs or [ ]) == [ ] then
      null
    else if relay == host then
      "wake-${name}"
    else
      "ssh -o BatchMode=yes ${selfLib.tailnet.fqdn relay} wake-${name}";

  # fleet HOST [ACTION [name=value...]]
  client = pkgs.writeShellApplication {
    name = "fleet";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      openssh
      util-linux
    ];
    text = ''
      usage() {
        echo "usage: fleet HOST                         that host's actions" >&2
        echo "       fleet HOST ACTION [name=value...]  run one" >&2
        echo "hosts: ${concatStringsSep " " (attrNames others)}" >&2
        exit 64
      }

      case "''${1:-}" in
        ${concatStrings (
          mapAttrsToList (name: h: ''
            ${name})
              address=${selfLib.tailnet.fqdn name}
              wake() { ${
                let
                  w = wakeCommand name h;
                in
                if w == null then "return 1" else "${w} >/dev/null"
              }; }
              ;;
          '') others
        )}
        *) usage ;;
      esac
      host=$1
      shift

      remote() { ssh -o BatchMode=yes -o ConnectTimeout=5 "fleet@$address" "$@"; }

      # Whether sshd answers at all
      up() { timeout 3 bash -c "</dev/tcp/$address/22" 2>/dev/null; }

      # ssh's own failure is 255. With sshd silent the host is asleep or off:
      # wake it through its relay and wait. With sshd answering it is a
      # refusal (no fleet account there, or this key is not accepted)
      attempt() {
        local status=0
        remote "$@" || status=$?
        [ "$status" -eq 255 ] || return "$status"
        if up; then
          echo "fleet: $host is up but refused the connection" >&2
          return 255
        fi
        echo "fleet: $host does not answer, waking it" >&2
        wake || { echo "fleet: $host cannot be woken from here" >&2; return 255; }
        for _ in $(seq 30); do
          sleep 3
          if up; then
            remote "$@"
            return
          fi
        done
        echo "fleet: $host did not come up" >&2
        return 255
      }

      if [ $# -eq 0 ]; then
        attempt list | jq -r '.[] | "\(.name)\t\(.description)\t\(.parameters | to_entries
          | map(.key + "=" + (if .value.enum then (.value.enum | join("|")) else "TEXT" end)) | join(" "))"' \
          | column -t -s $'\t'
        exit
      fi

      action=$1
      shift
      given="{}"
      for pair in "$@"; do
        [[ "$pair" == *=* ]] || usage
        given=$(jq -c --arg name "''${pair%%=*}" --arg value "''${pair#*=}" '.[$name] = $value' <<<"$given")
      done
      attempt call "$action" "$(base64 -w0 <<<"$given")"
    '';
  };
in
{
  options.my.fleet-actions = {
    actions = mkOption {
      type = types.attrsOf selfLib.actionType;
      default = { };
      description = ''
        What the fleet may ask this host to do, named `like_this`. Each is a
        fixed command; a caller chooses the action and the values of its
        parameters and nothing else. Commands run as the `fleet` system user
      '';
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = act;
      description = "The `fleet-act` command the `fleet` account is confined to (list, call)";
    };

    client = mkOption {
      type = types.package;
      readOnly = true;
      default = client;
      description = "The `fleet` command, for other modules";
    };
  };

  config = mkMerge [
    # `fleet` on the PATH where a user has the AI box (modules/ai), which is
    # what calls it; the servers are reached, they do not call
    (mkIf (selfLib.anyHomeUser config (user: user.my.ai.enable)) {
      environment.systemPackages = [ client ];
    })

    (mkIf serve {
      # The fleet's admin identities on every other host may log in as
      # `fleet` and reach nothing but the dispatcher: no shell, no pty, no
      # forwarding
      users.users.fleet = {
        isSystemUser = true;
        group = "fleet";
        shell = pkgs.bash;
        openssh.authorizedKeys.keys = map (key: "restrict,command=\"${dispatch}\" ${key}") (
          selfLib.sshPeerKeys (filter (peer: peer.host != host) selfLib.fleetPeers)
        );
      };
      users.groups.fleet = { };

      environment.systemPackages = [ act ];
    })
  ];
}
