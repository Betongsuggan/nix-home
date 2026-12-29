"""Make a running Home Assistant match a declaration.

usage: ha-provision DECLARATION.json [--dry-run]

Home Assistant keeps what is set up in its interface (who the owner is, what
the assistant may see, names) in its own state. This logs in as the owner
and sets those things from a declaration, through the same API the interface
uses, so that an empty instance ends up like the old one.

DECLARATION.json:
  { url, owner: { name, username, password_file, language },
    storage: path of Home Assistant's .storage directory (read only),
    secrets: { name: file },
    create_entries: bool (false: missing entries are only reported),
    entries: [ { domain, match: { key: value }, steps: [ { field: value } ], optional? } ],
    removed_entries: [ { domain, match } ],
    selects: { entity_id: option },
    agents: [ { name, entry: { domain, match }, tools: [name..], settings: {..} } ],
    assistants: [ { name, preferred, stt: { domain, match }, tts: { domain, match },
                    agent: { name, entry } | null, settings: {..} } ],
    expose_new: bool, exposed: [glob..], never_exposed: [glob..],
    aliases: { entity_id: [alias..] } }

An entry is an integration set up in the interface (a "config entry"). One
is created by answering the integration's own setup dialogue with `steps`,
unless an entry of that domain whose stored data contains `match` exists.
A value `{"secret": name}` in a step is read from that secret's file.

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
        self.failed = False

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


def stored_entries(declaration):
    """The config entries as Home Assistant has them on disk. The API tells
    an entry's title but not its data, and a title is not an identity: two
    services of one kind have the same."""
    path = Path(declaration["storage"]) / "core.config_entries"
    if not path.exists():
        return []
    return json.loads(path.read_text())["data"]["entries"]


def resolved(step, secrets):
    """A step with its secrets filled in."""
    return {
        field: Path(secrets[value["secret"]]).read_text().strip()
        if isinstance(value, dict) and "secret" in value
        else value
        for field, value in step.items()
    }


async def entries(session, declaration, dry):
    """Integrations that are declared and missing are set up by answering
    their setup dialogue."""
    existing = stored_entries(declaration)
    headers = {"Authorization": f"Bearer {session.token}"}
    flows = f"{session.url}/api/config/config_entries/flow"
    for entry in declaration["entries"]:
        label = f"{entry['domain']} {json.dumps(entry['match'], sort_keys=True)}"
        if any(
            stored["domain"] == entry["domain"]
            and all(stored["data"].get(key) == value for key, value in entry["match"].items())
            for stored in existing
        ):
            continue
        print(f"entry missing: {label}")
        if dry or not declaration["create_entries"]:
            continue
        async with session.http.post(
            flows, json={"handler": entry["domain"]}, headers=headers
        ) as response:
            result = await response.json()
        # The answers are a list, given in order, or a set by page name, for
        # a dialogue whose pages depend on what it finds (a page that lists
        # discovered devices only when there are any)
        steps = entry["steps"]
        answered = 0
        # A menu page is answered like a form, with `next_step_id`
        while result.get("type") in ("form", "menu") and not result.get("errors") and answered < 10:
            page = result.get("step_id")
            if isinstance(steps, dict):
                if page not in steps:
                    result = {"type": "form", "flow_id": result["flow_id"], "errors": f"no answer declared for the page {page!r}"}
                    break
                step = steps[page]
            elif answered < len(steps):
                step = steps[answered]
            else:
                break
            answered += 1
            async with session.http.post(
                f"{flows}/{result['flow_id']}",
                json=resolved(step, declaration["secrets"]),
                headers=headers,
            ) as response:
                result = await response.json()
        if result.get("type") == "create_entry":
            print(f"entry created: {label} ({result.get('title')})")
        else:
            # Left unfinished dialogues would pile up in the interface
            if result.get("type") in ("form", "menu"):
                await session.http.delete(f"{flows}/{result['flow_id']}", headers=headers)
            reason = result.get("errors") or result.get("reason") or result.get("message") or result
            print(f"entry NOT created: {label}: {reason}")
            # A device that is often switched off is not a failure of the
            # setup; the next run finds it
            if not entry.get("optional"):
                session.failed = True


def find_entry(stored, wanted):
    """The stored config entry a declaration's `{domain, match}` names."""
    for entry in stored:
        if entry["domain"] == wanted["domain"] and all(
            entry["data"].get(key) == value for key, value in wanted["match"].items()
        ):
            return entry
    return None


def options_of(form, field):
    """A select field's choices in a setup dialogue: {label: value}."""
    for item in form.get("data_schema") or []:
        if item.get("name") == field:
            choices = item.get("selector", {}).get("select", {}).get("options", [])
            return {choice["label"]: choice["value"] for choice in choices}
    return {}


async def agents(session, declaration, dry):
    """The language model's conversation agents: model, instructions and
    which tools they get. Unlike entries these are kept equal to the
    declaration, since their settings are the point."""
    stored = stored_entries(declaration)
    headers = {"Authorization": f"Bearer {session.token}"}
    flows = f"{session.url}/api/config/config_entries/subentries/flow"
    for agent in declaration["agents"]:
        entry = find_entry(stored, agent["entry"])
        if entry is None:
            print(f"agent {agent['name']}: its server's entry does not exist (yet), skipped")
            continue
        current = next(
            (
                sub
                for sub in entry.get("subentries", [])
                if sub["subentry_type"] == "conversation" and sub["title"] == agent["name"]
            ),
            None,
        )
        if not current:
            others = [
                sub["title"]
                for sub in entry.get("subentries", [])
                if sub["subentry_type"] == "conversation"
            ]
            if others:
                print(f"agent {agent['name']}: not there; this server has: {', '.join(others)}")
        body = {"handler": [entry["entry_id"], "conversation"]}
        if current:
            body["subentry_id"] = current["subentry_id"]
        # Tools are declared by the name the interface shows; the dialogue
        # tells which id each has here. A tool set whose integration is
        # still loading (just after a start or a reload) is not offered yet:
        # wait for it, and never save without it, which would take a tool
        # set away from the agent
        for attempt in range(13):
            async with session.http.post(flows, json=body, headers=headers) as response:
                form = await response.json()
            if form.get("reason") == "entry_not_loaded" and attempt < 6:
                # Just after a start the entry may still be loading
                await asyncio.sleep(5)
                continue
            if form.get("type") != "form":
                break
            apis = options_of(form, "llm_hass_api")
            unknown = [name for name in agent["tools"] if name not in apis]
            if not unknown or attempt == 12:
                break
            await session.http.delete(f"{flows}/{form['flow_id']}", headers=headers)
            await asyncio.sleep(5)
        if form.get("reason") == "entry_not_loaded":
            # The model's server is asleep or off, an ordinary state: Home
            # Assistant loads the entry when it answers again, and the agent
            # keeps the settings it has until the next run
            print(f"agent {agent['name']}: its server does not answer now; settings not checked")
            continue
        if form.get("type") != "form":
            print(f"agent {agent['name']}: cannot open its settings: {form.get('reason') or form}")
            session.failed = True
            continue
        if unknown:
            print(
                f"agent {agent['name']}: no such tools: {', '.join(unknown)} "
                f"(there are: {', '.join(apis) or 'none'}); left as it is"
            )
            await session.http.delete(f"{flows}/{form['flow_id']}", headers=headers)
            session.failed = True
            continue
        wanted = {
            **agent["settings"],
            "llm_hass_api": [apis[name] for name in agent["tools"] if name in apis],
        }
        changes = [
            f"{key}: {json.dumps((current or {}).get('data', {}).get(key))} -> {json.dumps(value)}"
            for key, value in wanted.items()
            if not current
            or (
                sorted(current["data"].get(key) or [])
                if key == "llm_hass_api"
                else current["data"].get(key)
            )
            != (sorted(value) if key == "llm_hass_api" else value)
        ]
        if not changes:
            await session.http.delete(f"{flows}/{form['flow_id']}", headers=headers)
            continue
        print(f"agent {agent['name']}: {'create' if not current else 'update'}")
        for change in changes:
            print(f"  {change}")
        if dry:
            await session.http.delete(f"{flows}/{form['flow_id']}", headers=headers)
            continue
        answer = dict(wanted)
        if not current:
            answer["name"] = agent["name"]
        async with session.http.post(
            f"{flows}/{form['flow_id']}", json=answer, headers=headers
        ) as response:
            result = await response.json()
        # A model that is not on the server yet is fetched first
        for _ in range(120):
            if result.get("type") not in ("progress", "show_progress"):
                break
            await asyncio.sleep(5)
            async with session.http.get(
                f"{flows}/{form['flow_id']}", headers=headers
            ) as response:
                result = await response.json()
        if result.get("type") == "create_entry" or result.get("reason") == "reconfigure_successful":
            continue
        if result.get("type") == "form":
            await session.http.delete(f"{flows}/{form['flow_id']}", headers=headers)
        print(f"agent {agent['name']}: NOT applied: {result.get('errors') or result.get('reason') or result}")
        session.failed = True


async def assistants(session, declaration, dry):
    """The voice assistants ("pipelines"): which speech services, which
    agent, which language. Matched by name and kept equal to the
    declaration."""
    stored = stored_entries(declaration)
    registry = await session.command("config/entity_registry/list")

    def entity(domain, entry=None, subentry=None):
        for item in registry:
            if not item["entity_id"].startswith(domain + "."):
                continue
            if entry and item.get("config_entry_id") == entry:
                return item["entity_id"]
            if subentry and item.get("config_subentry_id") == subentry:
                return item["entity_id"]
        return None

    listed = await session.command("assist_pipeline/pipeline/list")
    existing = {pipeline["name"]: pipeline for pipeline in listed["pipelines"]}
    for assistant in declaration["assistants"]:
        name = assistant["name"]
        wanted = dict(assistant["settings"])
        wanted["name"] = name
        missing = []
        for kind in ("stt", "tts"):
            entry = find_entry(stored, assistant[kind])
            wanted[f"{kind}_engine"] = entry and entity(kind, entry=entry["entry_id"])
            if not wanted[f"{kind}_engine"]:
                missing.append(f"the {kind} service {json.dumps(assistant[kind]['match'])}")
        if assistant.get("agent"):
            entry = find_entry(stored, assistant["agent"]["entry"])
            sub = entry and next(
                (
                    s
                    for s in entry.get("subentries", [])
                    if s["subentry_type"] == "conversation"
                    and s["title"] == assistant["agent"]["name"]
                ),
                None,
            )
            wanted["conversation_engine"] = sub and entity(
                "conversation", subentry=sub["subentry_id"]
            )
            if not wanted["conversation_engine"]:
                missing.append(f"the agent {assistant['agent']['name']}")
        else:
            wanted["conversation_engine"] = "conversation.home_assistant"
        if missing:
            print(f"assistant {name}: {', '.join(missing)} not there (yet), skipped")
            continue
        if name not in existing and existing:
            print(f"assistant {name}: not there; there are: {', '.join(existing)}")
        current = existing.get(name)
        changes = [
            f"{key}: {json.dumps((current or {}).get(key))} -> {json.dumps(value)}"
            for key, value in wanted.items()
            if not current or current.get(key) != value
        ]
        if changes:
            print(f"assistant {name}: {'create' if not current else 'update'}")
            for change in changes:
                print(f"  {change}")
            if not dry:
                if current:
                    fields = {
                        key: value
                        for key, value in {**current, **wanted}.items()
                        if key != "id"
                    }
                    await session.command(
                        "assist_pipeline/pipeline/update", pipeline_id=current["id"], **fields
                    )
                else:
                    created = await session.command(
                        "assist_pipeline/pipeline/create",
                        **{"wake_word_entity": None, "wake_word_id": None, **wanted},
                    )
                    current = created
        if assistant.get("preferred") and current and listed.get("preferred_pipeline") != current["id"]:
            print(f"assistant {name}: preferred")
            if not dry:
                await session.command(
                    "assist_pipeline/pipeline/set_preferred", pipeline_id=current["id"]
                )


async def selects(session, declaration, dry):
    """Choices a device offers as a dropdown (which assistant a room node
    uses, its wake word): kept at the declared option."""
    states = {state["entity_id"]: state for state in await session.command("get_states")}
    for entity, option in declaration["selects"].items():
        state = states.get(entity)
        if state is None:
            print(f"choice {entity}: does not exist (yet), skipped")
            continue
        if state["state"] == option:
            continue
        offered = state["attributes"].get("options", [])
        if option not in offered:
            print(f"choice {entity}: no option {option!r}; there are: {', '.join(offered)}")
            session.failed = True
            continue
        print(f"choice {entity}: {state['state']!r} -> {option!r}")
        if not dry:
            await session.command(
                "call_service",
                domain=entity.split(".")[0],
                service="select_option",
                service_data={"option": option},
                target={"entity_id": entity},
            )


async def removals(session, declaration, dry):
    """Entries declared as removed are deleted: the way an entry is
    replaced (a new address) without the old one staying behind. Only when
    everything before went through, so that nothing is taken away whose
    replacement could not be set up."""
    headers = {"Authorization": f"Bearer {session.token}"}
    for wanted in declaration["removed_entries"]:
        entry = find_entry(stored_entries(declaration), wanted)
        if entry is None:
            continue
        label = f"{wanted['domain']} {json.dumps(wanted['match'], sort_keys=True)}"
        if session.failed:
            print(f"entry NOT removed, because of the failures above: {label}")
            continue
        print(f"entry removed: {label} ({entry['title']})")
        if not dry:
            async with session.http.delete(
                f"{session.url}/api/config/config_entries/entry/{entry['entry_id']}",
                headers=headers,
            ) as response:
                response.raise_for_status()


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
    # What the declared integrations brought that the assistant cannot see:
    # nothing is exposed by itself, so this is the list to choose from
    registry = await session.command("config/entity_registry/list")
    stored = stored_entries(declaration)
    for wanted in declaration["entries"]:
        entry = find_entry(stored, wanted)
        if entry is None:
            continue
        hidden = sorted(
            item["entity_id"]
            for item in registry
            if item.get("config_entry_id") == entry["entry_id"]
            and item["entity_id"] not in final
            and not item.get("disabled_by")
            and item["entity_id"].split(".")[0] not in ("stt", "tts", "conversation", "ai_task")
            and not matches(item["entity_id"], declaration["never_exposed"])
        )
        if hidden:
            print(f"not exposed, of {entry['domain']} ({entry['title']}): {', '.join(hidden)}")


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
        await entries(session, declaration, dry)
        # Home Assistant writes its state a moment after a change; what
        # follows reads it
        await asyncio.sleep(3)
        await agents(session, declaration, dry)
        await asyncio.sleep(3)
        await assistants(session, declaration, dry)
        await selects(session, declaration, dry)
        await removals(session, declaration, dry)
        await exposure(session, declaration, dry)
        await aliases(session, declaration, dry)
        await session.socket.close()
        failed = session.failed
    print("ha-provision: done" + (" (dry run, nothing changed)" if dry else ""))
    if failed:
        sys.exit("ha-provision: not everything could be set up, see above")


def main():
    parser = argparse.ArgumentParser(prog="ha-provision", description=__doc__.split("\n")[0])
    parser.add_argument("declaration")
    parser.add_argument("--dry-run", action="store_true", help="say what would change, change nothing")
    args = parser.parse_args()
    declaration = json.loads(Path(args.declaration).read_text())
    asyncio.run(provision(declaration, args.dry_run))


if __name__ == "__main__":
    main()
