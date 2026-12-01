# Immich

Self-hosted photo and video library ([Immich](https://immich.app/)): automatic backup from the phone, timeline, albums, face recognition and semantic search. The replacement for Google Photos. Wraps `services.immich` with a local PostgreSQL (VectorChord) and Redis, and adds its own `my.reverse-proxy` vhost.

## Usage

```nix
my.immich.enable = true;   # photos.<domain>, tailnet only

# the two halves of the backup
my.restic-backup.paths    = config.my.immich.backupPaths;
my.restic-backup.excludes = config.my.immich.backupExcludes;
services.postgresqlBackup.databases = [ config.services.immich.database.name ];

# tailnet members resolve the name to this host's tailnet address
my.home-network.controller.headscale.extraDnsRecords = [
  { name = config.my.immich.domain; type = "A"; value = "<this host's tailnet IP>"; }
];
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| enable | bool | false | Run Immich |
| domain | string | `photos.<lib.domain>` | Public FQDN; `server.externalDomain` and the vhost |
| port | port | 2283 | Loopback port of the server |
| mediaLocation | path | `/var/lib/immich` | Originals, thumbnails, transcodes |
| tailnetOnly | bool | true | The vhost answers tailnet sources only |
| maxUploadSize | string | "50G" | nginx `client_max_body_size` (largest single upload) |
| storageTemplate | string | `{{y}}/{{y}}-{{MM}}/{{filename}}` | Path of each original under `<mediaLocation>/library/<user>/` |
| machineLearning | bool | true | Face recognition and semantic search on this host's CPU |
| settings | attrs | { } | Extra Immich config-file settings, merged over the module's |
| backupPaths | list of string (read-only) | `[ mediaLocation ]` | For the host's backup set |
| backupExcludes | list of string (read-only) | thumbs, encoded-video | Regenerable files to leave out |

## Setup

1. A public A record for `domain` pointing at the host (HTTP-01 certificate), and the MagicDNS override above.
2. Deploy. PostgreSQL restarts once: the module preloads `vchord.so`. Every database on the instance is briefly unavailable.
3. Open `https://<domain>` from a tailnet member. The first account registered is the admin.
4. Phone: the Immich app (F-Droid or Play), server URL `https://<domain>`, tailnet up; enable background backup.
5. Google Takeout: import with [`immich-go`](https://github.com/simulot/immich-go) and an API key from the account settings. It reads the Takeout archives directly and keeps albums and dates from the JSON sidecars.

## Notes

- **Package from nixos-unstable** (`pkgs.unstable.immich`, 3.x). NixOS 26.05 ships 2.7, which is end of life and marked insecure. The release's `services.immich` module drives 3.x unchanged (same options, same VectorChord version). Immich's database only migrates forwards: a later nixpkgs bump may raise the version, never lower it, and read the release notes before a major jump.
- **Settings are declarative.** The module writes Immich's config file, which replaces the admin UI's system settings: anything not set through `settings` stays at Immich's default and is greyed out in the UI. Set by the module: `server.externalDomain`, the storage template (on), Immich's own database dumps (off, see Backup).
- **Storage layout.** Uploads land in `<mediaLocation>/upload` and the storage-template job moves them to `library/<user>/<year>/<year>-<month>/<filename>`, so the originals form a plain, readable tree. Albums, faces, descriptions and edits live only in the database. `thumbs/` and `encoded-video/` are derived and can be regenerated from the Jobs page.
- **Backup.** Two halves, both needed: the originals (`backupPaths`, minus `backupExcludes`) and the database, dumped by the host's `services.postgresqlBackup` like every other database. Immich's built-in nightly dump is switched off so there is one mechanism; restoring means `psql` from that dump, not Immich's restore screen. A library is far larger than anything else in the restic set: check the targets' free space before a bulk import.
- **Machine learning** runs on the CPU. On a small CPU (controller is an Intel N250) a bulk import queues for days; uploads and browsing are not held up by it. `IMMICH_MACHINE_LEARNING_URL` could point at a GPU host later.
- **Tailnet only.** Share links are built on `domain` and so only open for tailnet members. Phones back up only while on the tailnet.
- **No Nextcloud integration yet**: separate storage, separate accounts. Options noted for later: an Immich external library over a Nextcloud folder, OIDC login through [[sso]].
- **SSO** is not wired: local accounts for now. Immich supports OIDC (`oauth.*` settings, with the client secret through `_secret`), to be added on the pattern of the Nextcloud module.
