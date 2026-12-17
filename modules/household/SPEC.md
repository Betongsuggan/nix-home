# Household

The people of the home besides the operator, and how they get in. Two tools: one for the operator (`household`, this module), one for the person joining (their personal welcome page; not built yet). Plan: Deck, Projects "A front door for the household".

## The data

`lib/household.json` (read by `lib/default.nix` as `lib.household`) holds the people and what is shared:

```json
{
  "people": {
    "luisa": { "name": "…", "email": "…", "devices": ["iphone", "mac"], "shared": ["family", "shopping", "tasks"] }
  },
  "shared": {
    "calendars": { "family": "Family" },
    "lists": { "shopping": "Shopping", "tasks": "Tasks" }
  }
}
```

It is data and not Nix because a command writes it. Everything else about a person follows from it at the next rebuild.

## The operator's tool

```nix
my.household.enable = true;   # Home Manager, for the operator (on bits)
```

```
household add               # asks: login name, full name, email, devices, which shared things
household list
household remove <login>    # out of the file; accounts are not deleted by that
```

`household add` only edits `lib/household.json` in the repository (the one the current directory is in, else `repository`). The operator reviews the change, commits, pushes and rebuilds the host that runs the home's services. It never commits by itself. The answers can also be given as flags (`--login --name --email --devices a,b --shared a,b`).

## What a rebuild makes of a person (NixOS half, no option: it follows the data)

- Where the identity provider runs (`my.sso`): a person of that login name, with name and email. They have no credential yet; they get a passkey from a reset link (see `modules/sso/SPEC.md`, "First login")
- Where Nextcloud runs (`my.nextcloud`): an account of the same name (`nextcloud-household.service`, created once with a random password that is never used). It exists before the person has logged in, so things can be shared with them, and a login through the identity provider lands on it

## Options (Home Manager)

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| enable | bool | false | Install the `household` command |
| repository | string | `~/nix-home` | The checkout it edits when not run inside one |
| operator | string | `lib.operator.login` | The operator's login, which cannot be added as a member |

## Not here yet

- `household welcome <login>`: approve the person's device on the home network, hand out their login link, make their one-tap Apple settings file, and put it on their personal welcome page
- The welcome page itself (English; iPhone and Mac)
- The shared calendar and lists created and shared from the declaration (`shared` is recorded, nothing acts on it yet)
- Removing a person's login and accounts when they are taken out of the file
