{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.my.home-network;

  isController = cfg.mode == "controller";
  isBootstrap = cfg.mode == "bootstrap";
  isOnboarded = cfg.mode == "onboarded";
  isTailnetMember = isController || isOnboarded;

  preauthBlobPath = "/var/lib/home-network/preauth.age";
  # Left by the bootstrap join: tailscaled's node is the ephemeral one, which
  # the onboarded autoconnect logs out so the key registers a permanent node
  bootstrapMarker = "/var/lib/home-network/bootstrap-node";

  # Hardcoded: matches the comment on the operator's FIDO resident SSH key
  # authorized in hosts/controller/system.nix. Changing this only makes sense
  # if you also re-create the YubiKey resident key with a new application string.
  fidoBootstrapKeyName = "id_ed25519_sk_rk_nix-vault";
  selfLib = inputs.self.lib;
  controllerFqdn = selfLib.tailnet.fqdn "controller";
  advertiseRoutesFlag = "--advertise-routes=${concatStringsSep "," cfg.advertiseRoutes}";
  controllerAdminUser = "betongsuggan";

  # Every registry LAN can be advertised into the tailnet (controller
  # auto-approves them all). The rule sits before tailscale's own (5210-5270).
  lanSubnets = map (h: h.lan.subnet) (attrValues (filterAttrs (_: h: h ? lan.subnet) selfLib.hosts));
  lanRule = subnet: "to ${subnet} lookup main suppress_prefixlength 0 priority 5000";

  # Single operator-facing command for the bootstrap-mode workflow. Idempotent
  # at each step so accidentally exiting the controller SSH session early just
  # means re-running the same command — it'll skip the already-done work and
  # re-open the SSH session.
  bootstrapHelper = pkgs.writeShellApplication {
    name = "home-network-bootstrap";
    runtimeInputs = with pkgs; [
      age
      age-plugin-yubikey
      tailscale
      curl
      coreutils
      openssh
    ];
    text = ''
      blob_url="''${BLOB_URL:-${cfg.bootstrap.blobUrl}}"
      login_server="''${LOGIN_SERVER:-${cfg.bootstrap.loginServer}}"
      fido_key="$HOME/.ssh/${fidoBootstrapKeyName}"

      step() { printf '==> %s\n' "$1"; }

      # --- 1. Tailnet join (idempotent) -----------------------------------

      if sudo tailscale ip -4 >/dev/null 2>&1; then
        step "Already on the tailnet — skipping join."
      else
        # No secrets touch disk: the YubiKey identity is just a recipient stub,
        # and the decrypted preauth key lives only in a shell variable until
        # tailscale up consumes it.
        step "Discovering YubiKey age identity (touch the YubiKey)..."
        identity=$(age-plugin-yubikey --identity)

        step "Fetching and decrypting preauth blob from $blob_url (touch the YubiKey)..."
        preauth_key=$(curl -fsSL "$blob_url" | age -d -i <(printf '%s' "$identity"))

        # Under the OS hostname: headscale names the machine at its first
        # join and keeps that name when the onboarded host registers again
        step "Joining tailnet (login server $login_server)..."
        sudo tailscale up \
          --login-server "$login_server" \
          --authkey "$preauth_key"
        sudo install -D -m 0644 /dev/null ${bootstrapMarker}

        unset identity preauth_key
      fi

      # --- 2. FIDO bootstrap SSH key materialization (idempotent) ---------

      mkdir -p "$HOME/.ssh"
      chmod 700 "$HOME/.ssh"

      if [ -f "$fido_key" ]; then
        step "FIDO bootstrap SSH key already at $fido_key — skipping."
      else
        step "Materializing YubiKey resident SSH keys (touch the YubiKey)..."
        ( cd "$HOME/.ssh" && ssh-keygen -K )
        if [ ! -f "$fido_key" ]; then
          echo "Expected $fido_key after ssh-keygen -K but it's not there." >&2
          echo "Resident keys found in ~/.ssh:" >&2
          ls "$HOME/.ssh"/id_*_sk_rk_* 2>/dev/null >&2 || echo "  (none)" >&2
          echo "The YubiKey may not have a resident key with application 'ssh:nix-vault'." >&2
          exit 1
        fi
      fi

      # --- 3. SSH into controller (always) --------------------------------

      step "Opening SSH session on ${controllerFqdn} (touch the YubiKey)..."
      echo "    Inside the session, the typical onboarding flow is:"
      echo "      cd ~/nix-home && git pull && sudo nixos-rebuild switch --flake .#controller"
      echo "      sudo headscale preauthkeys create --user birger --reusable --expiration 8760h"
      echo "    Exit the session when done (or re-run this command if you exit too early)."
      echo

      # `-F /dev/null` bypasses the user's ~/.ssh/config which pins
      # identitiesOnly+id_rsa for `controller` (would otherwise block the
      # FIDO key). `exec` replaces this shell with ssh so the script's exit
      # code is ssh's.
      exec ssh -F /dev/null \
               -i "$fido_key" \
               -o IdentitiesOnly=yes \
               -o StrictHostKeyChecking=accept-new \
               ${controllerAdminUser}@${controllerFqdn}
    '';
  };
in
{
  options.my.home-network = {
    enable = mkEnableOption ''
      Membership of the home tailnet. Wraps headscale (controller mode),
      tailscale client, SSH-on-tailscale0 firewall + authorized_keys, and
      onboarding tooling under a single `mode` switch.
    '';

    mode = mkOption {
      type = types.enum [
        "controller"
        "bootstrap"
        "onboarded"
      ];
      description = ''
        Which side of the home tailnet this host represents.

        - `controller`: runs the headscale coordinator + the rotated, age-encrypted
          preauth-key endpoint that new hosts pull from during onboarding. Also
          a regular tailnet member itself.
        - `bootstrap`: not on the tailnet yet. Provides the single
          `home-network-bootstrap` helper which idempotently joins the tailnet
          (via the YubiKey-decrypted public blob), materializes the FIDO
          resident SSH key, and drops the operator into an interactive SSH
          session on controller for the manual enrollment steps. Flipped to
          `onboarded` once `nix-vault` registration is complete.
        - `onboarded`: steady-state tailnet member. Tailscale client auto-joins
          via a sops-decrypted per-host preauth key, sshd listens only on
          `tailscale0`.

        No default — must be explicit so a typo cannot silently land a host in
        the wrong state.
      '';
    };

    advertiseRoutes = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "192.168.50.0/24" ];
      description = ''
        Subnets this member routes into the tailnet (subnet router). They
        also need approval on the headscale side (autoApprovedRoutes).
      '';
    };

    bootstrap = {
      blobUrl = mkOption {
        type = types.str;
        default = "https://rydback.net/.well-known/tailnet-bootstrap.age";
        description = ''
          Public URL of the age-encrypted preauth blob served by the controller.
          The default matches the controller's `home-network.controller.bootstrap`
          settings; override only if you've moved the endpoint.
        '';
      };

      loginServer = mkOption {
        type = types.str;
        default = inputs.self.lib.tailnet.loginServer;
        defaultText = literalExpression "lib.tailnet.loginServer";
        description = "Headscale control-server URL passed to `tailscale up`.";
      };
    };

    controller = {
      yubikeyAgeRecipient = mkOption {
        type = types.str;
        default = inputs.self.lib.operator.yubikey.ageRecipient;
        defaultText = literalExpression "lib.operator.yubikey.ageRecipient";
        example = "age1yubikey1q...";
        description = ''
          Public age recipient for the operator's YubiKey. The same identity used
          for sops. Used only in `controller` mode to encrypt the rotated preauth
          blob.
        '';
      };

      headscaleUser = mkOption {
        type = types.str;
        default = "";
        example = "birger";
        description = "Headscale user the rotated preauth keys are scoped to.";
      };

      headscale = {
        domain = mkOption {
          type = types.str;
          default = inputs.self.lib.tailnet.controlDomain;
          defaultText = literalExpression "lib.tailnet.controlDomain";
          description = "Public domain headscale is served under (proxied by nginx).";
        };
        baseDomain = mkOption {
          type = types.str;
          default = inputs.self.lib.tailnet.baseDomain;
          defaultText = literalExpression "lib.tailnet.baseDomain";
          description = "MagicDNS base domain. MUST differ from `domain`.";
        };
        users = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Headscale users to provision idempotently on startup.";
        };
        nameservers = mkOption {
          type = types.listOf types.str;
          default = [
            "1.1.1.1"
            "9.9.9.9"
          ];
          description = ''
            Global nameservers pushed to tailnet clients, forwarded to
            `headscale.nameservers`. Point this at a tailnet-reachable
            resolver (e.g. a `dns-filter` host) to filter DNS for every
            member, phones included, wherever they are.
          '';
        };
        extraDnsRecords = mkOption {
          type = types.listOf (
            types.submodule {
              options = {
                name = mkOption { type = types.str; };
                type = mkOption {
                  type = types.str;
                  default = "A";
                };
                value = mkOption { type = types.str; };
              };
            }
          );
          default = [ ];
          description = "Extra DNS records pushed to tailnet clients via MagicDNS.";
        };
        autoApprovedRoutes = mkOption {
          type = types.attrsOf (types.listOf types.str);
          default = { };
          example = {
            "192.168.50.0/24" = [ "birger@" ];
          };
          description = ''
            Subnet routes to auto-approve, forwarded to
            `headscale.autoApprovedRoutes` (see that module for semantics,
            including the allow-all ACL that comes with a policy file).
          '';
        };
      };

      bootstrap = {
        publicDomain = mkOption {
          type = types.str;
          default = "rydback.net";
          description = ''
            Existing reverse-proxy domain the encrypted preauth blob is served
            from. Must already (or via this module) be present in
            `reverse-proxy.domains` so ACME issues a cert for it.
          '';
        };
        urlPath = mkOption {
          type = types.str;
          default = "/.well-known/tailnet-bootstrap.age";
          description = "Path under `publicDomain` where the blob is served.";
        };
        rotateInterval = mkOption {
          type = types.str;
          default = "15min";
          description = "How often a fresh preauth blob is generated.";
        };
        keyTtl = mkOption {
          type = types.str;
          default = "1h";
          description = "TTL of each issued preauth key.";
        };
      };
    };
  };

  config = mkMerge [
    # Tailnet membership: tailscale client, SSH on tailscale0 only, and the
    # peer keys the registry allows in
    (mkIf (cfg.enable && isTailnetMember) (mkMerge [
      {
        services.tailscale = {
          enable = true;
          useRoutingFeatures = mkIf (cfg.advertiseRoutes != [ ]) "server";
          extraUpFlags = [
            "--login-server=${selfLib.tailnet.loginServer}"
          ]
          ++ optional (cfg.advertiseRoutes != [ ]) advertiseRoutesFlag
          ++ [
            "--accept-routes"
            "--accept-dns"
          ];
          # Unlike up-flags (registration only), set-flags are applied by the
          # nixpkgs tailscaled-set service on every daemon start, so route
          # changes converge on rebuild without re-registering the node.
          extraSetFlags = optional (cfg.advertiseRoutes != [ ]) advertiseRoutesFlag;
        };

        # Accepted subnet routes land in tailscale's table 52, behind a policy
        # rule that beats the main table. A member sitting on an advertised
        # LAN then sends traffic for its own neighbours into tailscale0; the
        # replies carry a LAN source the tailnet drops, so the LAN addresses
        # of the other members are dead from there. Ask the main table first
        # for the registry LANs: `suppress_prefixlength 0` ignores its default
        # route, so only a directly connected (or otherwise specific) route
        # wins and everywhere else the subnet router still does.
        systemd.services.home-network-lan-rules = {
          description = "Prefer connected routes over accepted tailnet subnet routes";
          wantedBy = [ "multi-user.target" ];
          path = [ pkgs.iproute2 ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = concatMapStrings (subnet: ''
            ip -4 rule del ${lanRule subnet} 2>/dev/null || true
            ip -4 rule add ${lanRule subnet}
          '') lanSubnets;
          preStop = concatMapStrings (subnet: ''
            ip -4 rule del ${lanRule subnet} || true
          '') lanSubnets;
        };

        # The global firewall stays closed (common's default); 22 is opened on
        # tailscale0 only.
        services.openssh.enable = true;
        networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 ];

        # nix-daemon (root) reaches nix-vault over the tailnet using the host SSH
        # key. `localuser` (not `user`) is the criterion for the local account
        # running ssh — `Match user` matches the *remote* login name, and these
        # fetches log in as git@controller, so a `Match user root` block never
        # applies and root falls back to nonexistent /root/.ssh keys. Scoped to
        # localuser root + remote user git so neither user SSH configs nor root's
        # admin logins to controller are affected.
        programs.ssh.extraConfig = ''
          Match localuser root user git host ${controllerFqdn}
            IdentityFile /etc/ssh/ssh_host_ed25519_key
            IdentitiesOnly yes
        '';

        # Peer keys for each account, from lib.sshFrom (the admin mesh by default)
        users.users = genAttrs config.my.common.accounts (user: {
          openssh.authorizedKeys.keys = selfLib.sshPeerKeys (selfLib.sshFrom config.my.common.host user);
        });
      }

      (mkIf config.my.sops.enable {
        services.tailscale.authKeyFile = config.sops.secrets."headscale-preauthkey".path;

        # The auth key is only needed to register. An already registered node
        # skips the autoconnect unit, which otherwise polls tailscaled until it
        # is Running and times out after 90 s on every boot without network
        # (laptops that join Wi-Fi after login). The prefs are readable
        # offline; if the check itself fails, the unit runs as before.
        #
        # The bootstrap join's node is ephemeral: headscale deletes it once the
        # host has been offline for a while. While its marker is there, the
        # node is logged out first so the key registers a permanent one.
        systemd.services.tailscaled-autoconnect.serviceConfig =
          let
            tailscale = getExe config.services.tailscale.package;
          in
          {
            ExecCondition = pkgs.writeShellScript "tailscale-needs-login" ''
              [ -e ${bootstrapMarker} ] || ! ${tailscale} debug prefs \
                | ${getExe pkgs.jq} -e '.LoggedOut == false and (.Config.NodeID // "") != ""' >/dev/null
            '';
            # Offline, the logout fails, the marker stays and the next boot retries
            ExecStartPre = pkgs.writeShellScript "tailscale-drop-bootstrap-node" ''
              if [ -e ${bootstrapMarker} ]; then
                echo "Logging out the ephemeral bootstrap node"
                ${pkgs.coreutils}/bin/timeout 15 ${tailscale} logout && rm -f ${bootstrapMarker} || true
              fi
            '';
          };
        sops.secrets."headscale-preauthkey" = {
          key = "services/headscale-preauthkey";
          owner = "root";
          mode = "0400";
        };
      })
    ]))

    (mkIf (cfg.enable && isController) {
      assertions = [
        {
          assertion = cfg.controller.yubikeyAgeRecipient != "";
          message = "home-network.mode = \"controller\" requires controller.yubikeyAgeRecipient.";
        }
        {
          assertion = cfg.controller.headscaleUser != "";
          message = "home-network.mode = \"controller\" requires controller.headscaleUser.";
        }
        {
          assertion = cfg.controller.headscale.domain != "" && cfg.controller.headscale.baseDomain != "";
          message = "home-network.mode = \"controller\" requires controller.headscale.{domain,baseDomain}.";
        }
      ];

      my.headscale = {
        enable = true;
        inherit (cfg.controller.headscale)
          domain
          baseDomain
          users
          nameservers
          extraDnsRecords
          autoApprovedRoutes
          ;
      };

      # Server-side bootstrap rotator: every `rotateInterval`, mint a fresh
      # single-use preauth key from headscale, age-encrypt it to the operator's
      # YubiKey recipient, atomically write it to a path served publicly by
      # nginx. The new host's installer fetches the blob, decrypts with the
      # YubiKey, and uses the key to join the tailnet. Ciphertext is safe to
      # leak — security comes from the YubiKey, not access control.
      systemd.tmpfiles.rules = [
        "d /var/lib/home-network 0755 root root -"
      ];

      systemd.services.home-network-rotate-preauth = {
        description = "Rotate the age-encrypted headscale preauth key for tailnet onboarding";
        after = [
          "headscale.service"
          "headscale-provision-users.service"
        ];
        requires = [ "headscale.service" ];
        wants = [ "headscale-provision-users.service" ];
        path = [
          pkgs.headscale
          pkgs.age
          # `age` invokes the plugin binary by name to interpret an
          # `age1yubikey1…` recipient string at encrypt time — no YubiKey needs
          # to be inserted, but the plugin must be on PATH.
          pkgs.age-plugin-yubikey
          pkgs.jq
          pkgs.coreutils
        ];
        serviceConfig = {
          Type = "oneshot";
          UMask = "0022";
        };
        script = ''
          set -euo pipefail

          # Newer headscale wants a numeric user ID, not a name. Resolve by name.
          uid=$(headscale users list --output json \
                | jq -r --arg n ${escapeShellArg cfg.controller.headscaleUser} \
                    'first(.[] | select(.name == $n) | .id) // empty')
          if [ -z "$uid" ]; then
            echo "headscale user '${cfg.controller.headscaleUser}' not found" >&2
            exit 1
          fi

          # `--ephemeral` makes headscale auto-remove the joining node a few
          # minutes after it goes offline. A new host's bootstrap node is
          # replaced by a permanent one once it rebuilds into `onboarded` mode
          # and tailscaled registers again. No accumulation in
          # `headscale nodes list`.
          key=$(headscale preauthkeys create \
                  --user "$uid" \
                  --ephemeral \
                  --expiration ${escapeShellArg cfg.controller.bootstrap.keyTtl} \
                  --output json \
                | jq -r .key)

          tmp=$(mktemp /var/lib/home-network/preauth.age.XXXXXX)
          trap 'rm -f "$tmp"' EXIT
          printf '%s' "$key" \
            | age -r ${escapeShellArg cfg.controller.yubikeyAgeRecipient} -o "$tmp"
          chmod 0644 "$tmp"
          mv -f "$tmp" ${preauthBlobPath}
          trap - EXIT
        '';
      };

      systemd.timers.home-network-rotate-preauth = {
        description = "Rotate the tailnet onboarding preauth blob";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "30s";
          OnUnitActiveSec = cfg.controller.bootstrap.rotateInterval;
          Unit = "home-network-rotate-preauth.service";
          AccuracySec = "10s";
        };
      };

      my.reverse-proxy = {
        domains = [
          cfg.controller.headscale.domain
          cfg.controller.bootstrap.publicDomain
        ];
        vhosts.headscale = {
          domain = cfg.controller.headscale.domain;
          upstream = "http://127.0.0.1:8080";
        };
      };

      # Exact-match location (`= /path`) — gixy rejects `alias` under a prefix
      # location because nginx can synthesize traversal paths off the end of a
      # prefix. Exact match makes it apply to this single file only.
      services.nginx.virtualHosts.${cfg.controller.bootstrap.publicDomain}.locations."= ${cfg.controller.bootstrap.urlPath}" =
        {
          alias = preauthBlobPath;
          extraConfig = ''
            default_type application/octet-stream;
            add_header Cache-Control "no-store";
            limit_except GET { deny all; }
          '';
        };
    })

    (mkIf (cfg.enable && isBootstrap) {
      environment.systemPackages = with pkgs; [
        age
        age-plugin-yubikey
        tailscale
        curl
        openssh
        git
        ssh-to-age
        sops
        jq
        util-linux
        bootstrapHelper
      ];

      # PC/SC daemon for smartcard access — needed for age-plugin-yubikey to
      # talk to the inserted YubiKey during the bootstrap helper run.
      services.pcscd.enable = true;

      # Generate `/etc/ssh/ssh_host_ed25519_key{,.pub}` at activation so the
      # operator can immediately derive the host's age recipient via
      # `cat /etc/ssh/ssh_host_ed25519_key.pub | ssh-to-age` during the
      # nix-vault enrollment step. Firewall stays closed (sshd is effectively
      # unreachable) — we just need the key on disk.
      services.openssh.enable = true;

      # Kernel-mode tailscaled with no auto-join key. The bootstrap helper
      # drives the join manually via `tailscale up` with the YubiKey-decrypted
      # preauth key. Running the system daemon (rather than a userspace one)
      # gives us a real `tailscale0` interface and MagicDNS via the system
      # resolver, so `ssh controller` / `git clone git@controller:...` work
      # without per-app proxy plumbing.
      services.tailscale.enable = true;
    })
  ];
}
