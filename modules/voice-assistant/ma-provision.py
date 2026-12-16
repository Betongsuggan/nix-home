"""Make a running Music Assistant match a declaration.

usage: ma-provision DECLARATION.json [--dry-run]

Music Assistant keeps its settings in its own state (and encrypts the
secrets in it with a key of its own), so they are set through the API its
interface uses, as the admin.

DECLARATION.json:
  { url, admin: { username, password_file },
    secrets: { name: file },
    core: { domain: { key: value } },
    providers: [ { domain, values: { key: value } } ] }

`core` settings are kept equal to the declaration. A provider (a music
source or a plugin) is set up when there is none of its kind, by answering
its setup dialogue with `values`; an existing one is left alone. A value
`{"secret": name}` is read from that secret's file. On an instance without
users the admin is created first.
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
        else:
            print(f"provider set up: {domain}")
    # What exists besides the declaration, so that it can be moved into it
    listed = await session.command("config/providers")
    by_hand = sorted(
        config["domain"]
        for config in listed
        if config["type"] in ("music", "plugin")
        and config["domain"] not in wanted
        and config["domain"] not in BUILT_IN
    )
    if by_hand:
        print(f"sources and plugins that are not declared: {', '.join(by_hand)}")


async def provision(declaration, dry):
    password = Path(declaration["admin"]["password_file"]).read_text().strip()
    async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=90)) as http:
        session = Session(http, declaration["url"])
        await session.wait_until_up()
        await session.login(declaration["admin"]["username"], password, dry)
        await core(session, declaration, dry)
        await providers(session, declaration, dry)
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
