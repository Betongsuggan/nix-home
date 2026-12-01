# Home Network

The single module every host opts into to join the home tailnet (it absorbed the former `tailnet` and `tailscale-client` modules). Bundles the headscale coordinator (controller side), the tailscale client + SSH-on-`tailscale0` (every member), and the bootstrap tooling new hosts use to join the tailnet for the very first time.

This is **the primary onboarding document** for the fleet. The bootstrapping doctrine — runbook humans follow + configuration surface the fleet exposes — lives here.

## Why this module exists

`controller` exposes port 22 only on `tailscale0`. That creates a chicken-and-egg for new hosts: they cannot reach `controller` to clone `nix-vault` until they are on the tailnet, but the preauth key that gets them onto the tailnet lives in `nix-vault` (encrypted to the new host's age identity, which is itself derived from a key that does not exist yet).

The module breaks the cycle by having controller publish a continuously rotated, single-use, ephemeral, short-TTL preauth key — age-encrypted to the operator's YubiKey — at a public HTTPS path. A new host fetches the blob, decrypts it locally with the inserted YubiKey, and joins the tailnet on its own as a temporary, ephemeral node under its own hostname. Port 22 stays tailnet-only. No preexisting tailnet member is required to onboard a new one — only the YubiKey and `controller` being up.

The trust model mirrors the sops material already checked into `nix-vault`: ciphertext is publicly readable; security comes from the YubiKey, not from access control.

## Modes

Exactly one mode applies per host. Set `my.home-network.mode` explicitly — there is no default, so a typo cannot silently land a host in the wrong state.

| Mode | What it wires up | When it applies |
|------|------------------|-----------------|
| `controller` | headscale + DERP + preauth-key rotator (mints `--ephemeral` keys) + tailscale client + SSH-on-`tailscale0` + reverse-proxy contributions | The single coordinator host (`controller`) |
| `bootstrap` | The `home-network-bootstrap` helper + its runtime tooling (`age`, `age-plugin-yubikey`, `tailscale`, `curl`, `git`, `ssh-to-age`, `sops`) + pcscd + kernel-mode `tailscaled` (not yet joined) + `services.openssh.enable` so `/etc/ssh/ssh_host_ed25519_key` exists for the upcoming sops enrollment (firewall closed) | A new host on its first install pass, before it has been registered in `nix-vault` |
| `onboarded` | tailscale client (sops-decrypted authkey) + SSH-on-`tailscale0` + peer keys from the registry (`sshFrom`) | Steady state for every member after enrollment |

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Master switch |
| `mode` | enum | (required) | `controller` \| `bootstrap` \| `onboarded` |
| `advertiseRoutes` | list str | `[ ]` | Subnets this member routes into the tailnet (applied on every tailscaled start via set-flags; approve them on headscale via `controller.headscale.autoApprovedRoutes`) |
| `bootstrap.blobUrl` | string | `https://rydback.net/.well-known/tailnet-bootstrap.age` | URL the helper fetches |
| `bootstrap.loginServer` | string | `lib.tailnet.loginServer` | Headscale URL passed to `tailscale up` |
| `controller.yubikeyAgeRecipient` | string | `lib.operator.yubikey.ageRecipient` | Public age recipient for operator's YubiKey (must be non-empty in `controller` mode) |
| `controller.headscaleUser` | string | `""` | Headscale user the rotated preauth keys are scoped to (required in `controller` mode) |
| `controller.headscale.domain` | string | `lib.tailnet.controlDomain` | Public domain for headscale (`server_url` host) |
| `controller.headscale.baseDomain` | string | `lib.tailnet.baseDomain` | MagicDNS base domain, must differ from `domain` |
| `controller.headscale.users` | list str | `[ ]` | Headscale users to provision idempotently |
| `controller.headscale.nameservers` | list str | `[ "1.1.1.1" "9.9.9.9" ]` | Global nameservers pushed to every member, forwarded to `my.headscale.nameservers`. Point at a tailnet-reachable `dns-filter` to filter DNS for phones wherever they are |
| `controller.headscale.extraDnsRecords` | list submod | `[ ]` | MagicDNS overrides pushed to tailnet clients |
| `controller.headscale.autoApprovedRoutes` | attrs of list str | `{ }` | Subnet routes to auto-approve, forwarded to `my.headscale.autoApprovedRoutes` (installs an allow-all ACL policy — see that module's SPEC) |
| `controller.bootstrap.publicDomain` | string | `"rydback.net"` | Existing nginx vhost that serves the blob |
| `controller.bootstrap.urlPath` | string | `"/.well-known/tailnet-bootstrap.age"` | Path under that vhost |
| `controller.bootstrap.rotateInterval` | string | `"15min"` | How often the blob is regenerated |
| `controller.bootstrap.keyTtl` | string | `"1h"` | Lifetime of each issued preauth key |

## Onboarding a new host

The procedure assumes the new host has already been built once (in `mode = "bootstrap"`) and is running NixOS. The live-installer path is not supported — `nixos-install` first, then bootstrap.

The whole flow is **seven steps**, and steps 3 and 4 are the only ones that need fresh state on the new host or controller. Everything else is local file edits.

### 1. Build the host once

In `nix-home`, declare the host with:

```nix
my.home-network = {
  enable = true;
  mode = "bootstrap";
};
```

Boot it. Insert the YubiKey.

### 2. Publish the host's SSH keys

On the new host, grab `/etc/ssh/ssh_host_ed25519_key.pub` (the `services.openssh.enable` flipped on by bootstrap mode created it at activation). Add the host to `lib/default.nix`:

```nix
<host> = {
  # hostName = "<name>";      # only if it differs from the attribute name; it is both the
  #                            # system hostname and the tailnet name
  addresses = [ "<host>" ];
  ssh = {
    host = "ssh-ed25519 AAAA… root@<host>";   # from /etc/ssh/ssh_host_ed25519_key.pub
    users = {
      betongsuggan = {
        id_rsa = "ssh-rsa AAAA… betongsuggan@<host>";  # your personal user pubkey
      };
    };
  };
};
```

Commit and push `nix-home`. (Controller hasn't been rebuilt yet, so these keys aren't trusted yet — that happens in step 4.)

**`ssh.host` is mandatory, not decorative.** `lib.allSshKeys` feeds controller's `my.git-server.authorizedKeys`, and `modules/home-network` gives root a `Match localuser root user git host controller.ts.rydback.net` block that authenticates with `/etc/ssh/ssh_host_ed25519_key`. That is the identity the nix-daemon/root uses when `sudo nixos-rebuild` has to fetch the `nix-vault` flake input. (`localuser` is the criterion for the local account running ssh; a plain `Match user root` matches the *remote* login name — the fetch logs in as `git@controller`, so such a block never applies and root offers no key at all. This bug shipped for a while, masked on hosts where the locked input was already fetched as a normal user and served from the store cache.) Omit `ssh.host` and every root-side fetch fails with `Permission denied (publickey)`, even though the same fetch works as your user.

### 3. Run `home-network-bootstrap` on the new host

```bash
home-network-bootstrap
```

Idempotently:
- joins the tailnet via the YubiKey-decrypted rotated blob (as a temporary, ephemeral node under the OS hostname), and leaves the marker `/var/lib/home-network/bootstrap-node` behind,
- materializes the FIDO resident SSH key with `ssh-keygen -K`,
- `exec`s into an interactive SSH session on `controller` using that FIDO key.

Re-running the command after an early exit is safe — it skips the already-done steps and re-opens the SSH session. The FIDO key is hard-coded to be authorized in controller's `users.users.betongsuggan.openssh.authorizedKeys.keys`, so this always works.

### 4. On controller — rebuild, mint preauth key, prune

Inside the SSH session opened by step 3:

```bash
cd ~/nix-home && git pull && sudo nixos-rebuild switch --flake .#controller
sudo headscale preauthkeys create --user birger --reusable --expiration 8760h
```

The rebuild pulls in the lib changes from step 2 — controller now trusts the new host's user keys for SSH (admin accounts accept every admin identity by default, `lib.sshFrom`) and for git access to `nix-vault.git` (via `git-server.authorizedKeys = lib.allSshKeys`). Copy the printed preauth key string. **One-time cleanup** of any zombie `installer-…` nodes, left over from before the rotator switched to ephemeral keys and before the bootstrap joined under the real hostname:

```bash
sudo headscale nodes list --output json \
  | jq -r '.[] | select(.name | startswith("installer-")) | .id' \
  | xargs -r -n1 sudo headscale nodes expire -i
```

Exit the SSH session.

### 5. Clone `nix-vault`

Controller now trusts your user key, so:

```bash
cd ~ && git clone git@controller.ts.rydback.net:nix-vault.git
```

Use the tailnet FQDN (`controller.ts.rydback.net`), not the short `controller` alias. Controller's sshd listens only on `tailscale0`, and on hosts far from home the short alias may resolve via `lib/default.nix` addresses (or a stale `~/.ssh/config` block) to controller's LAN IP `192.168.50.5`, which is unreachable from off-LAN and gives `No route to host`. The FQDN resolves via MagicDNS to controller's tailnet address (`100.64.0.2`) and routes over `tailscale0`, which always works from any tailnet peer.

### 6. Register the host in `nix-vault`

```bash
# Age recipient derived from the host SSH key (the same one in lib).
cat /etc/ssh/ssh_host_ed25519_key.pub | ssh-to-age
```

- Add the resulting `age1…` recipient under the appropriate `creation_rules` block in `~/nix-vault/.sops.yaml`.
- Create `~/nix-vault/secrets/<host>.yaml` with the preauth key from step 4:

  ```yaml
  services:
    headscale-preauthkey: <preauth-key-from-step-4>
  ```

  Use `sops secrets/<host>.yaml` to edit (encrypts with the recipients listed in `.sops.yaml`).

- Commit and push:

  ```bash
  cd ~/nix-vault && git add .sops.yaml secrets/<host>.yaml && git commit -m "add <host>" && git push
  ```

  If the push fails with `No route to host`, the clone's `origin` remote was set from a short `controller` alias that resolves to the LAN IP. Retarget it at the tailnet FQDN once and it'll stick:

  ```bash
  git remote set-url origin git@controller.ts.rydback.net:nix-vault.git
  git push
  ```

### 7. Flip to `onboarded` and rebuild

In `nix-home`, update the host's `system.nix`:

```nix
my.home-network = {
  enable = true;
  mode = "onboarded";
};

my.sops = {
  enable = true;
  secretsFile = "${inputs.nix-vault}/secrets/<host>.yaml";
};
```

Commit, push, then on the new host lock the input and rebuild:

```bash
GIT_SSH_COMMAND='ssh -i ~/.ssh/id_ed25519_sk_rk_nix-vault -o IdentitiesOnly=yes' \
  nix flake update nix-vault
sudo nixos-rebuild switch --flake .#<host>
```

**Why the `GIT_SSH_COMMAND` prefix.** This step is the one circular dependency left in the flow: `nix-vault` is fetched over SSH as *your user*, whose `~/.ssh/id_rsa` is a symlink to `/run/secrets/ssh-id-rsa` — a path that does not exist until the very rebuild you are trying to run. A plain `nix flake update nix-vault` therefore has no usable identity and dies with `Permission denied (publickey,keyboard-interactive)`. The FIDO resident key from step 3 is authorized for `git@controller` inline in controller's `my.git-server.authorizedKeys`, so it breaks the cycle (YubiKey must be inserted; touch when it blinks). From the second rebuild onward `~/.ssh/id_rsa` resolves and the prefix is unnecessary.

If the YubiKey isn't at hand, the alternative is to skip the fetch entirely and build against the clone from step 5:

```bash
sudo nixos-rebuild switch --flake .#<host> \
  --override-input nix-vault git+file:///home/<you>/nix-vault
```

The host now joins the tailnet permanently under its real hostname using the sops-decrypted preauth key. tailscaled's state still holds the ephemeral node from step 3, so `tailscaled-autoconnect` logs it out first and then registers a permanent node (see *Member wiring*). Headscale keeps the name the machine got at its first join, which is why the bootstrap joins under the real hostname. Check with `tailscale status`: the host should be listed under its own name.

## Headless remote-managed hosts (no bootstrap mode)

Bootstrap mode exists to break one cycle: a new host that evaluates the flake *itself* cannot fetch `nix-vault` before joining the tailnet. A host that is only ever deployed with `nixos-rebuild --target-host` from an already-onboarded machine never has that problem — the *deployer* fetches `nix-vault`; the target only needs its host SSH key registered as an age recipient so sops can decrypt at activation.

Such hosts skip `mode = "bootstrap"` (and the YubiKey-on-host dance of steps 3–5) entirely:

1. Get the host running with plain LAN ssh (e.g. flashed from a flake-built image) and grab `/etc/ssh/ssh_host_ed25519_key.pub`.
2. Steps 2, 4 (rebuild controller + mint preauth key) and 6 (register recipient + `secrets/<host>.yaml`) from the runbook above, all driven from an existing machine.
3. Flip the host straight to `mode = "onboarded"` + `my.sops` and deploy with `--target-host`.

`island-pi` is the example — see `hosts/island-pi/SPEC.md`.

## Server-side rotator (controller mode)

What `controller` mode wires up beyond regular tailnet membership:

- `systemd.services.home-network-rotate-preauth` (oneshot): runs `headscale preauthkeys create --user <headscaleUser> --ephemeral --expiration <keyTtl> --output json`, pipes the result through `jq -r .key`, then through `age -r <yubikeyAgeRecipient>`, and atomically renames the output to `/var/lib/home-network/preauth.age` (0644, root).
- `systemd.timers.home-network-rotate-preauth`: triggers the rotator every `controller.bootstrap.rotateInterval` (default 15 min), plus 30s after boot.
- Adds a `location` block to the existing nginx virtual host named by `controller.bootstrap.publicDomain` (default `rydback.net`) that serves the blob over HTTPS as `application/octet-stream` with `Cache-Control: no-store` and `GET`-only access.

The `--ephemeral` flag is what makes bootstrap nodes auto-clean: headscale removes ephemeral nodes a few minutes after they go offline. A host that rebuilds into `onboarded` mode (step 7) replaces its bootstrap node with a permanent one, and one that never gets there doesn't linger in `headscale nodes list`.

### Threat model

**Public ciphertext is the design.** The encrypted blob is meant to be fetchable by anyone on the internet. Security comes from the cryptographic key (the YubiKey), not from access control on the URL. This mirrors the sops trust model already used elsewhere in this fleet.

- **Compromised YubiKey + captured blobs.** Anyone with the physical YubiKey and any previously captured blob can decrypt it — but the preauth key inside is single-use, ephemeral, and expires after `keyTtl`. The window where a captured blob is useful equals the TTL.
- **Replay of a captured blob.** The preauth key inside is `--reusable=false`. Once consumed by a single `tailscale up`, headscale rejects further attempts. And the resulting node is ephemeral, so even a successful unauthorized join gets evicted automatically once the attacker stops actively presenting it.
- **DoS via blob GETs.** No per-IP rate limiting at this layer. Acceptable: the file is ~1 KB and serving a few thousand GETs/sec is well within nginx's defaults.
- **Atomic rename.** The rotator writes to a sibling tempfile in the same directory and `mv -f`s into place. A concurrent `curl` either reads the old blob fully or the new one — never a partial.
- The rotator does **not** revoke previously issued keys. Headscale auto-expires them at TTL.

## Failure modes

- **Rotator dies, blob goes stale.** Every blob on disk eventually references an expired key. Onboarding is blocked until the rotator runs again. There is no remote recovery path by design — fix it from controller's physical console. `sudo systemctl status home-network-rotate-preauth.{timer,service}` to investigate; `sudo systemctl start home-network-rotate-preauth.service` writes a fresh blob immediately. Mitigations baked in: 15-min rotation interval keeps freshness loud; the 1h TTL is longer than the rotation interval so a brief outage does not lock onboarding out.
- **YubiKey lost.** All rotated blobs become undecryptable. Stand up a replacement YubiKey, register its age public key in `nix-vault`, set `my.home-network.controller.yubikeyAgeRecipient` to the new value, and rebuild controller.
- **SSH session in step 3 exits early.** Just re-run `home-network-bootstrap` — it's idempotent. Steps 1 and 2 of the script (join, materialize) short-circuit; step 3 re-opens the SSH session.
- **`Permission denied (publickey,keyboard-interactive)` fetching the `nix-vault` input.** Which identity was offered decides the fix. As your user during onboarding: `~/.ssh/id_rsa` is still a dangling symlink into `/run/secrets` — use the `GIT_SSH_COMMAND` FIDO prefix from step 7. As root (`sudo nixos-rebuild`): the host is missing its `ssh.host` entry in `lib/default.nix`, or controller hasn't been rebuilt since it was added — see step 2. Also check that the input URL uses the tailnet FQDN (`controller.ts.rydback.net`); the short `controller` alias resolves to the LAN IP off-LAN.
- **`nixos-rebuild switch` to `onboarded` fails before completing.** The host is stuck without permanent tailnet membership. Recovery: re-run `home-network-bootstrap` to rejoin the tailnet as a new ephemeral installer node, fix the underlying issue, retry the flip.

## Notes

- `controller` mode appends to `my.reverse-proxy.domains` and contributes `my.reverse-proxy.vhosts.headscale`. The host's own `reverse-proxy` block does not need to declare these.
- `bootstrap` mode does **not** join the tailnet automatically. It runs `tailscaled` in kernel mode (so MagicDNS and `tailscale0` are wired into the system resolver) but does not configure an auth key. The operator drives the join via `home-network-bootstrap`.
- The FIDO resident SSH key stub (`~/.ssh/id_ed25519_sk_rk_nix-vault{,.pub}`) is left on disk after onboarding — it's harmless (the actual private material lives on the YubiKey, the file is a slot reference). Remove it manually if you want to, or just leave it.
- Cross-references: `modules/headscale/SPEC.md`, `modules/sops/SPEC.md`.

## Member wiring (controller and onboarded modes)

- tailscaled logs in to `lib.tailnet.loginServer` with `--accept-routes --accept-dns`, using the sops secret `services/headscale-preauthkey` when sops is enabled.
- Accepted subnet routes live in tailscale's routing table 52, which its policy rule consults before the main table. A member that is itself on an advertised LAN would send traffic for its LAN neighbours into `tailscale0` and never get an answer (found 2026-11-22: bits could not reach desktop's `192.168.50.50` from the same switch, so Moonlight fell back to the public IP). `home-network-lan-rules.service` adds one `ip rule` per registry `lan.subnet` at priority 5000: `to <subnet> lookup main suppress_prefixlength 0`. On that LAN the connected route wins; anywhere else the main table only has its default route, which the rule ignores, and the subnet router is used as before. The same rule keeps a foreign network that happens to use one of these ranges working locally. Check with `ip rule` and `ip route get <lan address>`.
- `tailscaled-autoconnect` (which sends that key) is skipped when the node is already registered (`tailscale debug prefs`: not logged out, has a NodeID) and isn't the bootstrap node. That way, boots without network don't wait 90 s for it, and it doesn't leave a failed unit. A logged-out or new node still gets the key.
- While `/var/lib/home-network/bootstrap-node` exists, the node is the bootstrap's ephemeral one. The unit's `ExecStartPre` logs it out (15 s timeout) and removes the marker, so the key registers a permanent node under the same name. Offline, the logout fails, the marker stays and the next boot tries again. Without this, the host keeps the ephemeral node until headscale deletes it after an offline period. The host then sits in `NeedsLogin` while its local prefs still look registered.
- Headscale names a machine (its MagicDNS name, what the fleet dashboard and restic reach) when it first joins, from the hostname it reports then. Registering again with the same machine key keeps that name, so a host whose bootstrap ran under another name keeps it: fix it with `sudo headscale nodes rename -i <id> <host>` on controller.
- The skip trusts local state: a node deleted on the headscale side that still has the right name stays logged out. Recover with `sudo tailscale logout && sudo systemctl start tailscaled-autoconnect`.
- sshd is enabled with the global firewall closed; port 22 is open on `tailscale0` only.
- Each account's `authorized_keys` gets the peer keys its registry entry allows (`lib.sshFrom`: every other host's admin identities for an admin account, unless the account sets an explicit `sshFrom`).
- root (nix-daemon) fetches `nix-vault` from `git@controller` with the host SSH key (`Match localuser root user git`).
