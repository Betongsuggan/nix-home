"""MCP client for the fleet's action servers.

usage: fleet tools [SERVER] [--refresh] [--json | --ollama]
       fleet call SERVER TOOL [JSON | name=value...]
       fleet info FUNCTION
       fleet run FUNCTION [JSON]

Servers come from /etc/fleet/servers.json (the other hosts, reached with
`ssh fleet@<host>`) and $XDG_CONFIG_HOME/fleet/servers.json (a user's own):
  { name: { command: [..], address?, wake?: [..], local?: bool } }

Each server's tool list is remembered in $XDG_CACHE_HOME/fleet, so the tools
of a host that sleeps are still known; a call wakes it first.

FUNCTION is a tool's name as `tools --ollama` gives it to a model: the tool
name for a local server, `<server>_<tool>` otherwise.
"""

import argparse
import asyncio
import json
import os
import subprocess
import sys
from contextlib import asynccontextmanager
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

CONNECT_TIMEOUT = 15
WAKE_TIMEOUT = 90

HOME = Path.home()
CONFIGS = [
    Path("/etc/fleet/servers.json"),
    Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config"))
    / "fleet/servers.json",
]
CACHE = Path(os.environ.get("XDG_CACHE_HOME", HOME / ".cache")) / "fleet"


class Unreachable(Exception):
    pass


def servers():
    found = {}
    for path in CONFIGS:
        if path.exists():
            found.update(json.loads(path.read_text()))
    return found


def cached(name):
    path = CACHE / f"{name}.json"
    return json.loads(path.read_text()) if path.exists() else None


def remember(name, tools):
    CACHE.mkdir(parents=True, exist_ok=True)
    (CACHE / f"{name}.json").write_text(json.dumps(tools))


@asynccontextmanager
async def session(server, quiet):
    """An initialized session with the server; Unreachable when it cannot
    be started or does not answer."""
    command = server["command"]
    parameters = StdioServerParameters(
        command=command[0], args=command[1:], env=dict(os.environ)
    )
    errlog = open(os.devnull, "w") if quiet else sys.stderr
    try:
        async with stdio_client(parameters, errlog=errlog) as (read, write):
            async with ClientSession(read, write) as client:
                try:
                    await asyncio.wait_for(
                        client.initialize(), CONNECT_TIMEOUT
                    )
                except Exception as error:
                    raise Unreachable(str(error)) from error
                yield client
    except Unreachable:
        raise
    except BaseExceptionGroup as group:
        # The transport's task group wraps what went wrong inside it
        if group.subgroup(Unreachable):
            raise Unreachable(str(group)) from group
        raise


async def answers(address):
    """Whether sshd answers at the address."""
    try:
        _, writer = await asyncio.wait_for(
            asyncio.open_connection(address, 22), 3
        )
        writer.close()
        return True
    except (OSError, asyncio.TimeoutError):
        return False


async def listed(client):
    result = await client.list_tools()
    return [
        {
            "name": tool.name,
            "description": tool.description or "",
            "inputSchema": tool.inputSchema,
            "confirm": bool(
                tool.annotations and tool.annotations.destructiveHint
            ),
        }
        for tool in result.tools
    ]


async def refresh(name, server):
    """The server's tools, asked for now; None when it does not answer.
    Never wakes a host."""
    try:
        async with session(server, quiet=True) as client:
            tools = await listed(client)
    except Unreachable:
        return None
    remember(name, tools)
    return tools


async def tools_of(name, server, fresh):
    if not fresh:
        tools = cached(name)
        if tools is not None:
            return tools
    tools = await refresh(name, server)
    if tools is not None:
        return tools
    tools = cached(name)
    if tools is None:
        # Remembered as empty, so that a host that is down is not waited
        # for on every listing; the next refresh that reaches it fills it
        tools = []
        remember(name, tools)
    return tools


async def all_tools(only, fresh):
    known = servers()
    if only is not None:
        if only not in known:
            sys.exit(f"fleet: no such server: {only}")
        known = {only: known[only]}
    lists = await asyncio.gather(
        *(tools_of(name, server, fresh) for name, server in known.items())
    )
    return [
        {
            "server": name,
            "local": bool(server.get("local")),
            "function": tool["name"]
            if server.get("local")
            else f"{name.replace('-', '_')}_{tool['name']}",
            **tool,
        }
        for (name, server), tools in zip(known.items(), lists)
        for tool in tools
    ]


async def call(name, tool, arguments):
    """Call the tool, waking the server's host first when it sleeps.
    Returns (text, failed)."""
    known = servers()
    if name not in known:
        sys.exit(f"fleet: no such server: {name}")
    server = known[name]

    async def attempt():
        async with session(server, quiet=False) as client:
            remember(name, await listed(client))
            result = await client.call_tool(tool, arguments)
            text = "\n".join(
                part.text for part in result.content if part.type == "text"
            )
            return text, bool(result.isError)

    try:
        return await attempt()
    except Unreachable:
        address = server.get("address")
        if address is None or await answers(address):
            # It is up and refused: no fleet account there, or this key is
            # not accepted
            return f"{name} refused the connection", True
        if not server.get("wake"):
            return f"{name} does not answer and cannot be woken from here", True
    print(f"fleet: {name} does not answer, waking it", file=sys.stderr)
    subprocess.run(server["wake"], stdout=subprocess.DEVNULL, check=False)
    deadline = asyncio.get_event_loop().time() + WAKE_TIMEOUT
    while asyncio.get_event_loop().time() < deadline:
        await asyncio.sleep(3)
        if await answers(server["address"]):
            try:
                return await attempt()
            except Unreachable as error:
                return f"{name}: {error}", True
    return f"{name} did not come up", True


def arguments_from(words):
    if len(words) == 1 and words[0].lstrip().startswith("{"):
        return json.loads(words[0])
    arguments = {}
    for word in words:
        name, separator, value = word.partition("=")
        if not separator:
            sys.exit(f"fleet: expected name=value, got: {word}")
        arguments[name] = value
    return arguments


def function(name):
    """The tool behind a function name, from what is remembered."""
    for tool in asyncio.run(all_tools(None, fresh=False)):
        if tool["function"] == name:
            return tool
    sys.exit(f"fleet: no such function: {name}")


def finish(result):
    text, failed = result
    print(text)
    sys.exit(1 if failed else 0)


def main():
    parser = argparse.ArgumentParser(prog="fleet", description=__doc__.split("\n")[0])
    verbs = parser.add_subparsers(dest="verb", required=True)
    tools = verbs.add_parser("tools", help="the servers' tools")
    tools.add_argument("server", nargs="?")
    tools.add_argument("--refresh", action="store_true", help="ask every server that answers now")
    tools.add_argument("--json", action="store_true")
    tools.add_argument("--ollama", action="store_true", help="as the tools of an Ollama chat request")
    one = verbs.add_parser("call", help="call a server's tool")
    one.add_argument("server")
    one.add_argument("tool")
    one.add_argument("arguments", nargs="*")
    info = verbs.add_parser("info", help="a function's server, tool and description")
    info.add_argument("function")
    run = verbs.add_parser("run", help="call a tool by its function name")
    run.add_argument("function")
    run.add_argument("arguments", nargs="*")
    args = parser.parse_args()

    if args.verb == "tools":
        found = asyncio.run(all_tools(args.server, args.refresh))
        if args.ollama:
            print(
                json.dumps(
                    [
                        {
                            "type": "function",
                            "function": {
                                "name": tool["function"],
                                "description": tool["description"]
                                if tool["local"]
                                else f"On the host {tool['server']}: {tool['description']}",
                                "parameters": tool["inputSchema"],
                            },
                        }
                        for tool in found
                    ]
                )
            )
        elif args.json:
            print(json.dumps(found))
        else:
            for tool in found:
                properties = tool["inputSchema"].get("properties", {})
                parameters = " ".join(
                    f"{name}={'|'.join(p['enum']) if 'enum' in p else 'TEXT'}"
                    for name, p in properties.items()
                )
                print(f"{tool['server']}  {tool['name']}  {parameters}".rstrip())
                print(f"    {tool['description']}")
    elif args.verb == "call":
        finish(asyncio.run(call(args.server, args.tool, arguments_from(args.arguments))))
    elif args.verb == "info":
        print(json.dumps(function(args.function)))
    elif args.verb == "run":
        tool = function(args.function)
        finish(asyncio.run(call(tool["server"], tool["name"], arguments_from(args.arguments))))


if __name__ == "__main__":
    main()
