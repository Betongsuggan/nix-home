"""Make a running Home Assistant match a declaration.

usage: ha-provision DECLARATION.json [--dry-run]

Home Assistant keeps what is set up in its interface (who the owner is, what
the assistant may see, names) in its own state. This logs in as the owner
and sets those things from a declaration, through the same API the interface
uses, so that an empty instance ends up like the old one.

DECLARATION.json:
  { url, owner: { name, username, password_file, language },
    expose_new: bool, exposed: [glob..], never_exposed: [glob..],
    aliases: { entity_id: [alias..] } }

What the declaration does not name is left alone. On an instance that has
never been set up, the owner account is created first (the onboarding).
"""

import argparse
import asyncio
import fnmatch
import json
import sys
from pathlib import Path

import aiohttp

ASSISTANT = "conversation"
START_TIMEOUT = 300


class Session:
    """REST and websocket access as the owner."""

    def __init__(self, http, url):
        self.http = http
        self.url = url.rstrip("/")
        self.client_id = self.url + "/"
        self.token = None
        self.socket = None
        self.counter = 0

    async def wait_until_up(self):
        deadline = asyncio.get_running_loop().time() + START_TIMEOUT
        while True:
            try:
                async with self.http.get(f"{self.url}/manifest.json") as response:
                    if response.status == 200:
                        return
            except aiohttp.ClientError:
                pass
            if asyncio.get_running_loop().time() > deadline:
                sys.exit("ha-provision: Home Assistant did not come up")
            await asyncio.sleep(3)

    async def exchange(self, code):
        data = {"grant_type": "authorization_code", "code": code, "client_id": self.client_id}
        async with self.http.post(f"{self.url}/auth/token", data=data) as response:
            response.raise_for_status()
            self.token = (await response.json())["access_token"]

    async def onboard(self, owner, password):
        """Create the owner on an instance that has none; False when there
        is one already."""
        async with self.http.get(f"{self.url}/api/onboarding") as response:
            if response.status != 200:
                return False
            steps = {step["step"]: step["done"] for step in await response.json()}
        if steps.get("user", True):
            return False
        print("ha-provision: empty instance, creating the owner")
        body = {
            "client_id": self.client_id,
            "name": owner["name"],
            "username": owner["username"],
            "password": password,
            "language": owner["language"],
        }
        async with self.http.post(f"{self.url}/api/onboarding/users", json=body) as response:
            response.raise_for_status()
            await self.exchange((await response.json())["auth_code"])
        headers = {"Authorization": f"Bearer {self.token}"}
        for step, body in (
            ("core_config", {}),
            ("analytics", {}),
            ("integration", {"client_id": self.client_id, "redirect_uri": self.client_id}),
        ):
            async with self.http.post(
                f"{self.url}/api/onboarding/{step}", json=body, headers=headers
            ) as response:
                response.raise_for_status()
        return True

    async def login(self, owner, password):
        body = {
            "client_id": self.client_id,
            "handler": ["homeassistant", None],
            "redirect_uri": self.client_id,
        }
        async with self.http.post(f"{self.url}/auth/login_flow", json=body) as response:
            response.raise_for_status()
            flow = (await response.json())["flow_id"]
        body = {"client_id": self.client_id, "username": owner["username"], "password": password}
        async with self.http.post(f"{self.url}/auth/login_flow/{flow}", json=body) as response:
            response.raise_for_status()
            result = await response.json()
        if result.get("type") != "create_entry":
            sys.exit(
                "ha-provision: the owner's login was refused "
                f"({result.get('errors') or result.get('type')}); "
                "does the password in the vault match the one in Home Assistant?"
            )
        await self.exchange(result["result"])

    async def connect(self):
        self.socket = await self.http.ws_connect(f"{self.url}/api/websocket")
        await self.socket.receive_json()
        await self.socket.send_json({"type": "auth", "access_token": self.token})
        answer = await self.socket.receive_json()
        if answer.get("type") != "auth_ok":
            sys.exit(f"ha-provision: websocket login failed: {answer}")

    async def command(self, kind, **fields):
        self.counter += 1
        await self.socket.send_json({"id": self.counter, "type": kind, **fields})
        while True:
            answer = await self.socket.receive_json()
            if answer.get("id") == self.counter and answer.get("type") == "result":
                if not answer["success"]:
                    raise RuntimeError(f"{kind}: {answer['error']['message']}")
                return answer["result"]


def matches(entity, patterns):
    return any(fnmatch.fnmatchcase(entity, pattern) for pattern in patterns)


async def exposure(session, declaration, dry):
    """New entities are not handed to the assistant by themselves; what is
    declared as exposed is, what is declared as never is not."""
    wanted = declaration["expose_new"]
    current = await session.command("homeassistant/expose_new_entities/get", assistant=ASSISTANT)
    if current["expose_new"] != wanted:
        print(f"expose new entities: {current['expose_new']} -> {wanted}")
        if not dry:
            await session.command(
                "homeassistant/expose_new_entities/set", assistant=ASSISTANT, expose_new=wanted
            )

    listed = await session.command("homeassistant/expose_entity/list")
    exposed = {
        entity
        for entity, assistants in listed["exposed_entities"].items()
        if assistants.get(ASSISTANT)
    }
    entities = {state["entity_id"] for state in await session.command("get_states")}
    on, off = [], []
    for entity in sorted(entities | exposed):
        if matches(entity, declaration["never_exposed"]):
            if entity in exposed:
                off.append(entity)
        elif matches(entity, declaration["exposed"]) and entity not in exposed:
            on.append(entity)
    for entities, should in ((on, True), (off, False)):
        if entities:
            print(f"{'expose' if should else 'hide'}: {', '.join(entities)}")
            if not dry:
                await session.command(
                    "homeassistant/expose_entity",
                    assistants=[ASSISTANT],
                    entity_ids=entities,
                    should_expose=should,
                )
    # The whole picture after this run: what the assistant can see, and which
    # of it no rule here asks for (exposed in the interface)
    final = (exposed | set(on)) - set(off)
    by_hand = sorted(entity for entity in final if not matches(entity, declaration["exposed"]))
    print(f"exposed to the assistant: {', '.join(sorted(final)) or 'nothing'}")
    if by_hand:
        print(f"exposed but not declared: {', '.join(by_hand)}")


async def aliases(session, declaration, dry):
    """The names people say for an entity, next to its own."""
    registry = {
        entry["entity_id"]: entry
        for entry in await session.command("config/entity_registry/list")
    }
    for entity, wanted in declaration["aliases"].items():
        if entity not in registry:
            print(f"aliases: {entity} does not exist (yet), skipped")
            continue
        entry = await session.command("config/entity_registry/get", entity_id=entity)
        # Kept as it is and added to: the list may hold a placeholder (null)
        # that stands for the entity's own name
        current = entry.get("aliases") or []
        named = {alias for alias in current if isinstance(alias, str)}
        # Home Assistant matches aliases without regard to case; so does this
        lower = {alias.lower() for alias in named}
        missing = sorted(alias for alias in set(wanted) if alias.lower() not in lower)
        # Aliases given in the interface are kept; saying so is what lets
        # them be moved into the declaration
        declared = {alias.lower() for alias in wanted}
        undeclared = sorted(alias for alias in named if alias.lower() not in declared)
        if undeclared:
            print(f"aliases of {entity} that are not declared: {', '.join(undeclared)}")
        if missing:
            print(f"aliases of {entity}: + {', '.join(missing)}")
            if not dry:
                await session.command(
                    "config/entity_registry/update",
                    entity_id=entity,
                    aliases=current + missing,
                )


async def provision(declaration, dry):
    owner = declaration["owner"]
    password = Path(owner["password_file"]).read_text().strip()
    async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=60)) as http:
        session = Session(http, declaration["url"])
        await session.wait_until_up()
        if not await session.onboard(owner, password):
            await session.login(owner, password)
        await session.connect()
        await exposure(session, declaration, dry)
        await aliases(session, declaration, dry)
        await session.socket.close()
    print("ha-provision: done" + (" (dry run, nothing changed)" if dry else ""))


def main():
    parser = argparse.ArgumentParser(prog="ha-provision", description=__doc__.split("\n")[0])
    parser.add_argument("declaration")
    parser.add_argument("--dry-run", action="store_true", help="say what would change, change nothing")
    args = parser.parse_args()
    declaration = json.loads(Path(args.declaration).read_text())
    asyncio.run(provision(declaration, args.dry_run))


if __name__ == "__main__":
    main()
