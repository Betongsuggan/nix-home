"""Make a running Music Assistant match a declaration.

usage: ma-provision DECLARATION.json [--dry-run]

Music Assistant keeps its settings in its own state (and encrypts the
secrets in it with a key of its own), so they are set through the API its
interface uses, as the admin.

DECLARATION.json:
  { url, admin: { username, password_file },
    secrets: { name: file },
    core: { domain: { key: value } },
    providers: [ { domain, values: { key: value } } ],
    provider_settings: { domain: { key: value } },
    player_settings: { player_id: { key: value } },
    only_declared: [ provider domain ],
    public_url: Music Assistant's address as others reach it,
    home_assistant: null | { url, public_url, username, password_file } }

`core` settings are kept equal to the declaration. A provider (a music
source or a plugin) is set up when there is none of its kind, by answering
its setup dialogue with `values`; an existing one is left alone. A value
`{"secret": name}` is read from that secret's file. On an instance without
users the admin is created first.

A player is declared by an id Music Assistant knows the device by. A device
that is not its maker's own kind (a soundbar with Google Cast) is shown as
a player that only wraps it, under an id made up on the spot: it is found
by the device's id among the wrapper's settings, which are named
`<device id>||protocol||<key>`. `enabled` and `name` are the player's own
fields; the rest are its settings, and one it does not offer is reported,
not saved.

A provider that finds its players on the network takes in every device of
its kind. For the providers in `only_declared`, every player that is not
declared is switched off (which also takes it away from Home Assistant).
That can only be done once a device has been seen: until the next run it
is a player.

With `home_assistant`, the two are linked when they are not: Music
Assistant's Home Assistant plugin and Home Assistant's Music Assistant
integration, each with an access token of the other side made for it.
"""

import argparse
import asyncio
import json
import sys
from pathlib import Path

import aiohttp

START_TIMEOUT = 300
# What Music Assistant sets up by itself and nobody declares
BUILT_IN = {"builtin", "radio_playlist", "recommendations", "sendspin_source"}
# A player's own fields, next to its settings
PLAYER_FIELDS = {"enabled", "name"}
# How long a declared player is waited for: a device is found within
# seconds of its provider starting, and wrapped a quarter of a minute later
PLAYER_WAIT = 60


class Session:
    def __init__(self, http, url):
        self.http = http
        self.url = url.rstrip("/")
        self.token = None
        self.failed = False

    async def wait_until_up(self):
        deadline = asyncio.get_running_loop().time() + START_TIMEOUT
        while True:
            try:
                async with self.http.get(f"{self.url}/info") as response:
                    if response.status < 500:
                        return
            except aiohttp.ClientError:
                pass
            if asyncio.get_running_loop().time() > deadline:
                sys.exit("ma-provision: Music Assistant did not come up")
            await asyncio.sleep(3)

    async def login(self, username, password, dry):
        """As the admin; on an instance without users the admin is created."""
        credentials = {"username": username, "password": password}
        body = {"command": "auth/login", "args": credentials}
        async with self.http.post(f"{self.url}/api", json=body) as response:
            # An instance without users answers with a plain "set me up"
            text = await response.text()
            result = json.loads(text) if response.status == 200 else {"error": text.strip()}
        if not result.get("success") and not dry:
            # Only an instance without users takes this
            async with self.http.post(f"{self.url}/setup", json=credentials) as response:
                if response.status == 200:
                    print("ma-provision: empty instance, admin created")
                    self.token = (await response.json())["token"]
                    return
        if not result.get("success"):
            sys.exit(
                f"ma-provision: the admin's login was refused ({result.get('error')}); "
                "does the password in the vault match the one in Music Assistant?"
            )
        self.token = result.get("access_token") or result.get("token")

    async def command(self, command, **args):
        async with self.http.post(
            f"{self.url}/api",
            json={"command": command, "args": args},
            headers={"Authorization": f"Bearer {self.token}"},
        ) as response:
            text = await response.text()
            if response.status != 200:
                raise RuntimeError(f"{command}: {text[:300]}")
            return json.loads(text) if text else None


def resolved(values, secrets):
    return {
        key: Path(secrets[value["secret"]]).read_text().strip()
        if isinstance(value, dict) and "secret" in value
        else value
        for key, value in values.items()
    }


async def core(session, declaration, dry):
    for domain, wanted in declaration["core"].items():
        current = (await session.command("config/core/get", domain=domain))["values"]
        changes = {
            key: value
            for key, value in wanted.items()
            if current.get(key, {}).get("value") != value
        }
        for key, value in changes.items():
            print(f"{domain}.{key}: {json.dumps(current.get(key, {}).get('value'))} -> {json.dumps(value)}")
        if changes and not dry:
            await session.command("config/core/save", domain=domain, values=changes)


async def providers(session, declaration, dry):
    existing = {config["domain"] for config in await session.command("config/providers")}
    wanted = [provider["domain"] for provider in declaration["providers"]]
    for provider in declaration["providers"]:
        domain = provider["domain"]
        if domain in existing:
            continue
        print(f"provider missing: {domain}")
        if dry:
            continue
        try:
            result = await session.command("config/providers/setup", provider_domain=domain)
            if result.get("type") == "form":
                result = await session.command(
                    "config/flows/submit",
                    flow_id=result["flow_id"],
                    values=resolved(provider["values"], declaration["secrets"]),
                )
        except RuntimeError as error:
            print(f"provider NOT set up: {domain}: {error}")
            session.failed = True
            continue
        if result.get("type") == "form":
            # The dialogue came back: it did not take the answers
            await session.command("config/flows/abort", flow_id=result["flow_id"])
            reason = result.get("errors") or result.get("error") or result.get("description")
            print(f"provider NOT set up: {domain}: {reason}")
            session.failed = True
        elif domain in {c["domain"] for c in await session.command("config/providers")}:
            print(f"provider set up: {domain}")
        else:
            # It said yes and is not there: something it depends on is missing
            print(f"provider NOT set up: {domain}: it did not appear after its setup")
            session.failed = True
    # What exists besides the declaration, so that it can be moved into it
    listed = await session.command("config/providers")
    by_hand = sorted(
        config["domain"]
        for config in listed
        if config["type"] in ("music", "plugin")
        and config["domain"] not in wanted
        and not (config["domain"] == "hass" and declaration.get("home_assistant"))
        and config["domain"] not in BUILT_IN
    )
    if by_hand:
        print(f"sources and plugins that are not declared: {', '.join(by_hand)}")


async def settings(session, declaration, dry):
    """Settings of providers that exist and of players that have shown up,
    kept equal to the declaration: which of Home Assistant's players Music
    Assistant takes in, which of its own it passes on to Home Assistant."""
    configs = {config["domain"]: config for config in await session.command("config/providers")}
    for domain, wanted in declaration["provider_settings"].items():
        if domain not in configs:
            print(f"settings of {domain}: no such provider (yet), skipped")
            continue
        instance = configs[domain]["instance_id"]
        current = (await session.command("config/providers/get", instance_id=instance))["values"]
        changes = {
            key: value
            for key, value in wanted.items()
            if current.get(key, {}).get("value") != value
        }
        for key, value in changes.items():
            print(f"{domain}.{key}: {json.dumps(current.get(key, {}).get('value'))} -> {json.dumps(value)}")
        if changes and not dry:
            await session.command(
                "config/providers/save",
                provider_domain=domain,
                values=changes,
                instance_id=instance,
            )

    async def configs():
        return {
            config["player_id"]: config
            for config in await session.command("config/players", include_values=True)
        }

    def find(players, declared):
        """The player declared by that id: itself, or the one wrapping it."""
        if declared in players:
            return players[declared]
        for config in players.values():
            if any(key.startswith(f"{declared}||protocol||") for key in config.get("values", {})):
                return config
        return None

    players = await configs()
    deadline = asyncio.get_running_loop().time() + PLAYER_WAIT
    while (
        any(find(players, declared) is None for declared in declaration["player_settings"])
        and asyncio.get_running_loop().time() < deadline
    ):
        await asyncio.sleep(5)
        players = await configs()

    declared_players = set()
    for declared, wanted in declaration["player_settings"].items():
        config = find(players, declared)
        if config is None:
            print(f"settings of player {declared}: not there (yet), skipped")
            continue
        player = config["player_id"]
        declared_players.add(player)
        label = declared if player == declared else f"{declared} (as {player})"
        values = config.get("values", {})
        changes = {}
        for key, value in wanted.items():
            if key in PLAYER_FIELDS:
                current = config.get(key)
            elif key not in values:
                print(f"player {label}.{key}: not offered (yet), skipped")
                continue
            else:
                current = values[key].get("value") if isinstance(values[key], dict) else values[key]
            if current != value:
                print(f"player {label}.{key}: {json.dumps(current)} -> {json.dumps(value)}")
                changes[key] = value
        if changes and not dry:
            await session.command("config/players/save", player_id=player, values=changes)

    # Of the providers that take in whatever they find, only what is
    # declared stays a player
    only = declaration.get("only_declared", [])
    if only:
        declared_ids = set(declaration["player_settings"]) | declared_players
        for player in await session.command("players/all"):
            kinds = {str(player.get("provider", "")).split("--")[0]} | {
                output.get("protocol_domain") for output in player.get("output_protocols") or []
            }
            ids = {player["player_id"]} | {
                output.get("output_protocol_id") for output in player.get("output_protocols") or []
            }
            if not kinds & set(only) or ids & declared_ids:
                continue
            if players.get(player["player_id"], {}).get("enabled") is False:
                continue
            print(f"player not declared, switched off: {player.get('name')} ({player['player_id']}, {', '.join(sorted(k for k in kinds & set(only)))})")
            if not dry:
                await session.command(
                    "config/players/save", player_id=player["player_id"], values={"enabled": False}
                )
            declared_players.add(player["player_id"])

    undeclared = sorted(
        player
        for player, config in players.items()
        if player not in declared_players
        and player not in declaration["player_settings"]
        and config.get("enabled") is not False
    )
    if undeclared:
        print(f"players without declared settings: {', '.join(undeclared)}")


class HomeAssistant:
    """Just enough of Home Assistant's API to link the two: log in as the
    owner, list and create what the link needs."""

    def __init__(self, http, url):
        self.http = http
        self.url = url.rstrip("/")
        self.client_id = self.url + "/"
        self.token = None
        self.socket = None
        self.counter = 0

    async def login(self, username, password):
        body = {
            "client_id": self.client_id,
            "handler": ["homeassistant", None],
            "redirect_uri": self.client_id,
        }
        async with self.http.post(f"{self.url}/auth/login_flow", json=body) as response:
            response.raise_for_status()
            flow = (await response.json())["flow_id"]
        body = {"client_id": self.client_id, "username": username, "password": password}
        async with self.http.post(f"{self.url}/auth/login_flow/{flow}", json=body) as response:
            result = await response.json()
        if result.get("type") != "create_entry":
            raise RuntimeError(f"Home Assistant refused the owner's login: {result.get('errors')}")
        data = {
            "grant_type": "authorization_code",
            "code": result["result"],
            "client_id": self.client_id,
        }
        async with self.http.post(f"{self.url}/auth/token", data=data) as response:
            response.raise_for_status()
            self.token = (await response.json())["access_token"]
        self.socket = await self.http.ws_connect(f"{self.url}/api/websocket")
        await self.socket.receive_json()
        await self.socket.send_json({"type": "auth", "access_token": self.token})
        await self.socket.receive_json()

    async def command(self, kind, **fields):
        self.counter += 1
        await self.socket.send_json({"id": self.counter, "type": kind, **fields})
        while True:
            answer = await self.socket.receive_json()
            if answer.get("id") == self.counter and answer.get("type") == "result":
                if not answer["success"]:
                    raise RuntimeError(f"{kind}: {answer['error']['message']}")
                return answer["result"]

    async def long_lived_token(self, name):
        """A new access token of that name; one that exists is replaced,
        since its value cannot be read back."""
        for token in await self.command("auth/refresh_tokens"):
            if token.get("client_name") == name:
                await self.command("auth/delete_refresh_token", refresh_token_id=token["id"])
        return await self.command(
            "auth/long_lived_access_token", client_name=name, lifespan=3650
        )


async def link(session, declaration, dry):
    """Music Assistant and Home Assistant know each other: the plugin that
    lets Music Assistant use Home Assistant's players, and the integration
    that lets Home Assistant control Music Assistant. Each side gets an
    access token of the other, made here when the side is not set up."""
    wanted = declaration.get("home_assistant")
    if not wanted:
        return
    existing = {config["domain"] for config in await session.command("config/providers")}
    hass = HomeAssistant(session.http, wanted["url"])
    try:
        await hass.login(wanted["username"], Path(wanted["password_file"]).read_text().strip())
    except (RuntimeError, aiohttp.ClientError) as error:
        print(f"link NOT checked: {error}")
        session.failed = True
        return
    headers = {"Authorization": f"Bearer {hass.token}"}

    if "hass" not in existing:
        print("link missing: the Home Assistant plugin in Music Assistant")
        if not dry:
            token = await hass.long_lived_token("Music Assistant")
            result = await session.command("config/providers/setup", provider_domain="hass")
            if result.get("type") == "form":
                result = await session.command(
                    "config/flows/submit",
                    flow_id=result["flow_id"],
                    values={"url": wanted["public_url"], "verify_ssl": True, "token": token},
                )
            if result.get("type") == "form":
                await session.command("config/flows/abort", flow_id=result["flow_id"])
                print(f"link NOT made (plugin): {result.get('errors') or result.get('description')}")
                session.failed = True
            else:
                print("link made: the Home Assistant plugin")

    entries = await hass.command("config_entries/get", domain="music_assistant")
    if not entries:
        print("link missing: the Music Assistant integration in Home Assistant")
        if not dry:
            token = await session.command("auth/token/create", name="Home Assistant")
            flows = f"{hass.url}/api/config/config_entries/flow"
            async with session.http.post(
                flows, json={"handler": "music_assistant"}, headers=headers
            ) as response:
                result = await response.json()
            # First its address, then (asked for because no browser is
            # there to log in with) the token
            for answer in ({"url": declaration["public_url"]}, {"token": token}):
                if result.get("type") != "form":
                    break
                async with session.http.post(
                    f"{flows}/{result['flow_id']}", json=answer, headers=headers
                ) as response:
                    result = await response.json()
            if result.get("type") == "create_entry":
                print("link made: the Music Assistant integration")
            else:
                if result.get("type") == "form":
                    await session.http.delete(f"{flows}/{result['flow_id']}", headers=headers)
                print(f"link NOT made (integration): {result.get('errors') or result.get('reason') or result}")
                session.failed = True
    await hass.socket.close()


async def provision(declaration, dry):
    password = Path(declaration["admin"]["password_file"]).read_text().strip()
    async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=90)) as http:
        session = Session(http, declaration["url"])
        await session.wait_until_up()
        await session.login(declaration["admin"]["username"], password, dry)
        await core(session, declaration, dry)
        # The link first: a provider may need the other side to be there
        await link(session, declaration, dry)
        await providers(session, declaration, dry)
        await settings(session, declaration, dry)
        failed = session.failed
    print("ma-provision: done" + (" (dry run, nothing changed)" if dry else ""))
    if failed:
        sys.exit("ma-provision: not everything could be set up, see above")


def main():
    parser = argparse.ArgumentParser(prog="ma-provision", description=__doc__.split("\n")[0])
    parser.add_argument("declaration")
    parser.add_argument("--dry-run", action="store_true", help="say what would change, change nothing")
    args = parser.parse_args()
    asyncio.run(provision(json.loads(Path(args.declaration).read_text()), args.dry_run))


if __name__ == "__main__":
    main()
