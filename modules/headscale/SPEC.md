# Headscale

Self-hosted [headscale](https://github.com/juanfont/headscale) coordination server (open-source Tailscale control plane). Wraps `services.headscale` with practical defaults, declarative user provisioning, and an embedded DERP relay region.

## Usage

```nix
my.reverse-proxy = {
  enable = true;
  acmeEmail = "you@example.com";
  vhosts.headscale = {
    domain = "headscale.example.com";
    upstream = "http://127.0.0.1:8080";
  };
};

my.headscale = {
  enable = true;
  domain = "headscale.example.com";
  baseDomain = "tailnet.example.com";
  users = [ "alice" "bob" ];
};
```

After deploy, clients connect with:

```
sudo tailscale up --login-server=https://headscale.example.com --auth-key=<preauth>
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Enable headscale |
| domain | string | (required) | Public domain for `server_url` (clients connect to `https://<domain>`) |
| baseDomain | string | (required) | MagicDNS base domain; MUST differ from `domain` |
| listenPort | port | 8080 | Loopback port headscale listens on |
| metricsPort | port | 9090 | Loopback port for Prometheus metrics |
| users | list of string | [ ] | Users to provision idempotently via `headscale users create` |
| nameservers | list of string | `[ "1.1.1.1" "9.9.9.9" ]` | Global nameservers pushed to every client (`dns.nameservers.global`). Headscale overrides clients' local DNS, so these are the only resolvers a member uses; tailscale races all of them, so list one filtering resolver alone (see `modules/dns-filter`) or none of the answers are reliably filtered |
| autoApprovedRoutes | attrs of list of string | { } | Subnet routes to auto-approve, keyed by CIDR, each listing trusted advertisers — users (`name@`, trailing `@` required by policy v2), `group:x`, or `tag:x` |
| derp.enable | bool | true | Run an embedded DERP relay region |
| derp.stunPort | port | 3478 | UDP STUN port for the embedded DERP server |
| derp.regionCode | string | "controller" | Short region code |
| derp.regionName | string | "Controller embedded DERP" | Human-readable region name |
| derp.ipv4 | null or string | null | Public IPv4 of the embedded DERP server, added to the DERP map so clients dial it without a DNS lookup. Set it when `nameservers` is a tailnet address; static addresses only |

## Prerequisites

1. **Reverse proxy with TLS** — headscale's control protocol requires HTTPS. Pair this module with `reverse-proxy` (or any nginx config) that terminates TLS for `domain` and proxies to `http://127.0.0.1:<listenPort>` with WebSocket upgrade support.
2. **DNS** — an A/AAAA record for `domain` must point at this host.
3. **Ports** — TCP 80/443 (Let's Encrypt + HTTPS) and UDP `derp.stunPort` (default 3478) must be reachable from clients.

## Provisioning users and preauth keys

Users are declarative (via the `users` option). **Preauth keys are not** — headscale issues them, you can't choose their value. Workflow:

```bash
# On the controller, once per client:
sudo headscale preauthkeys create -u <user> --reusable -e 8760h
#   -> tskey-auth-XXXXXXXX...
```

The resulting key is what a client passes to `tailscale up --auth-key=...`. For a fully declarative pipeline, encrypt it into the `nix-vault` flake and consume it on the client via `my.home-network` (it reads the sops secret `services/headscale-preauthkey`).

## Notes

- The embedded DERP region is added on top of Tailscale's public DERP map (`derp.urls` is left at upstream default). Clients can use either as a fallback when direct connections fail.
- Without `derp.ipv4` the DERP map names the embedded relay by hostname only (`domain`). With a tailnet resolver in `nameservers` that is a deadlock for a client away from home: resolving `domain` needs the resolver, the resolver needs the relay, the relay needs `domain` resolved. It shows after a wake from suspend on another network or a `tailscale up` (a fresh boot connects the relay before tailscale takes over DNS): nothing resolves, and the journal repeats `derphttp.Client.Send connect to region 999 (controller): context deadline exceeded` and `dns udp query: waiting for response or error from [100.64.0.2]`. Check what clients got with `tailscale debug netmap | jq '.DERPMap.Regions["999"]'`.
- Headscale auto-generates its noise and DERP private keys under `/var/lib/headscale/` on first start. No secrets are needed in Nix for the server itself.
- `autoApprovedRoutes` (non-empty) installs a declarative ACL policy file (`policy.mode = "file"`). Headscale enforces ACLs whenever a policy exists, so the generated policy includes an explicit allow-all rule (`src: *, dst: *:*`) to preserve the module's default open-tailnet behavior. If you later want real ACLs, extend the policy generation in this module rather than approving routes manually.
- Removing a name from `users` does not delete the headscale user; use `sudo headscale users destroy <name>` to do that.
- This module assigns to `networking.firewall.allowedUDPPorts` directly. List-typed options merge, so hosts can add their own `allowedUDPPorts` and the STUN port stays open.
