# The `household` command: the operator's tool for the people of the home.
# It asks what is needed about a person and writes it to lib/household.json
# in the repository; the NixOS half turns that file into their login and
# accounts. See SPEC.md
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;

let
  cfg = config.my.household;

  household = pkgs.writeShellApplication {
    name = "household";
    runtimeInputs = with pkgs; [
      coreutils
      git
      jq
    ];
    text = ''
      usage() {
        cat <<'TEXT'
      household: the people of the home

        household add [--login L --name N --email E --devices D,D --shared S,S]
                                  ask about a person and add them
        household list            who is in the household
        household remove LOGIN    take a person out of the file

      It only edits lib/household.json in the repository (default
      ${cfg.repository}, or the one the current directory is in). Review the
      change, commit, and rebuild the host that runs the home's services:
      the login and the accounts are made there.
      TEXT
      }

      repository=''${HOUSEHOLD_REPO:-}
      if [ -z "$repository" ]; then
        here=$(git rev-parse --show-toplevel 2>/dev/null || true)
        if [ -n "$here" ] && [ -f "$here/lib/household.json" ]; then
          repository=$here
        else
          repository=${escapeShellArg cfg.repository}
        fi
      fi
      file=$repository/lib/household.json
      [ -f "$file" ] || { echo "household: $file not found" >&2; exit 1; }

      # ask QUESTION [DEFAULT]: one line from the person at the keyboard
      ask() {
        local answer
        if [ -n "''${2:-}" ]; then
          read -r -p "$1 [$2]: " answer
          echo "''${answer:-$2}"
        else
          read -r -p "$1: " answer
          echo "$answer"
        fi
      }

      # list_of "a, b ,c" → a JSON array of the trimmed, non-empty items
      list_of() {
        jq -cn --arg items "$1" '$items | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))'
      }

      case "''${1:-}" in
        add)
          shift
          login="" name="" email="" devices="" shared="" asked=""
          while [ $# -gt 0 ]; do
            case "$1" in
              --login) login=$2 ;;
              --name) name=$2 ;;
              --email) email=$2 ;;
              --devices) devices=$2 ;;
              --shared) shared=$2 ;;
              *) usage >&2; exit 1 ;;
            esac
            shift 2
          done

          calendars=$(jq -r '.shared.calendars | keys | join(", ")' "$file")
          lists=$(jq -r '.shared.lists | keys | join(", ")' "$file")
          everything=$(jq -r '[.shared.calendars, .shared.lists] | map(keys) | add | join(",")' "$file")

          if [ -z "$login" ]; then
            asked=1
            echo "Adding a person to the household. Nothing is changed outside"
            echo "$file."
            echo
            login=$(ask "Login name (lower case, e.g. luisa)")
          fi
          case "$login" in
            "" | *[!a-z0-9-]* | [!a-z]*)
              echo "household: a login name is lower-case letters, digits and -, starting with a letter" >&2
              exit 1
              ;;
          esac
          if jq -e --arg login "$login" '.people[$login]' "$file" >/dev/null; then
            echo "household: $login is already in the household" >&2
            exit 1
          fi
          if [ "$login" = ${escapeShellArg cfg.operator} ]; then
            echo "household: $login is the operator, who is declared in lib/default.nix" >&2
            exit 1
          fi

          [ -n "$name" ] || name=$(ask "Full name")
          [ -n "$email" ] || email=$(ask "Email address")
          case "$email" in
            *@*.*) ;;
            *) echo "household: that does not look like an email address" >&2; exit 1 ;;
          esac
          [ -n "$name" ] || { echo "household: a name is needed" >&2; exit 1; }
          if [ -z "$devices" ] && [ -n "$asked" ]; then
            devices=$(ask "Devices they will use (iphone, mac, android, other; comma-separated)" "iphone")
          fi
          if [ -z "$shared" ]; then
            if [ -n "$asked" ]; then
              echo "Shared things: calendars ($calendars), lists ($lists)."
              shared=$(ask "Which of them should $login be part of (comma-separated)" "$everything")
            else
              shared=$everything
            fi
          fi

          # Only what is declared as shared can be asked for
          unknown=$(jq -rn --argjson asked "$(list_of "$shared")" --slurpfile household "$file" \
            '$asked - ($household[0].shared | [.calendars, .lists] | map(keys) | add) | join(", ")')
          if [ -n "$unknown" ]; then
            echo "household: not a shared calendar or list: $unknown" >&2
            exit 1
          fi

          updated=$(jq --arg login "$login" --arg name "$name" --arg email "$email" \
            --argjson devices "$(list_of "$devices")" --argjson shared "$(list_of "$shared")" \
            '.people[$login] = { name: $name, email: $email, devices: $devices, shared: $shared }' "$file")
          echo "$updated" >"$file"

          echo
          echo "Added to $file:"
          jq --arg login "$login" '{ ($login): .people[$login] }' "$file"
          cat <<TEXT

      Next, by you:
        1. Review:  git -C $repository diff lib/household.json
        2. Commit and push it.
        3. Rebuild the host that runs the home's services (controller).
           That creates $login's login and Nextcloud account.
      TEXT
          ;;

        list)
          jq -r '
            if (.people | length) == 0 then "nobody besides the operator"
            else .people | to_entries[]
              | "\(.key): \(.value.name) <\(.value.email)>  devices: \(.value.devices | join(", "))  shared: \(.value.shared | join(", "))"
            end' "$file"
          ;;

        remove)
          login=''${2:?household remove LOGIN}
          jq -e --arg login "$login" '.people[$login]' "$file" >/dev/null || {
            echo "household: no such person: $login" >&2
            exit 1
          }
          updated=$(jq --arg login "$login" 'del(.people[$login])' "$file")
          echo "$updated" >"$file"
          echo "Removed $login from $file."
          echo "Their login and accounts are not deleted by that: after the rebuild,"
          echo "remove them by hand where they should go (identity provider, Nextcloud)."
          ;;

        *)
          usage
          [ "''${1:-}" = "" ] || [ "$1" = help ] || [ "$1" = --help ] || exit 1
          ;;
      esac
    '';
  };
in
{
  options.my.household = {
    enable = mkEnableOption "the `household` command: add a person to the home (their login and accounts follow from the repository)";

    repository = mkOption {
      type = types.str;
      default = "${config.home.homeDirectory}/nix-home";
      description = "The checkout of this repository whose `lib/household.json` the command edits, when it is not run from inside one.";
    };

    operator = mkOption {
      type = types.str;
      default = inputs.self.lib.operator.login;
      defaultText = literalExpression "lib.operator.login";
      description = "The operator's login, which is declared in `lib/default.nix` and cannot be added as a household member.";
    };
  };

  config = mkIf cfg.enable {
    home.packages = [ household ];
  };
}
