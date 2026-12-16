"""MCP gateway for the fleet's action servers (streamable HTTP).

usage: fleet-gateway [--host HOST] [--port PORT]

One MCP server at http://HOST:PORT/mcp whose tools are every tool the
`fleet` client knows: the other hosts' servers, reached with `ssh fleet@<host>`
and woken when they sleep. For clients that cannot start a process per
server, such as a voice assistant.

Tools that ask for a confirmation (destructiveHint) are left out: a client
here has nobody to ask.
"""

import argparse
import asyncio
import contextlib
import json
import time

import mcp.types as types
import uvicorn
from mcp.server.lowlevel import Server
from mcp.server.streamable_http_manager import StreamableHTTPSessionManager
from starlette.applications import Starlette
from starlette.routing import Route

REFRESH_EVERY = 300


async def fleet(*arguments):
    """Run the `fleet` client; (exit status, output). What it writes to
    stderr is the output when there is nothing else."""
    process = await asyncio.create_subprocess_exec(
        "fleet",
        *arguments,
        stdin=asyncio.subprocess.DEVNULL,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
    )
    output, errors = await process.communicate()
    text = output.decode(errors="replace").strip()
    return process.returncode, text or errors.decode(errors="replace").strip()


async def offered():
    """The tools a client may see, from what the client remembers."""
    status, output = await fleet("tools", "--json")
    if status != 0:
        raise RuntimeError(output)
    return [tool for tool in json.loads(output) if not tool["confirm"]]


def main():
    parser = argparse.ArgumentParser(prog="fleet-gateway", description=__doc__.split("\n")[0])
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8767)
    args = parser.parse_args()

    server = Server("fleet")
    refreshed = 0.0
    background = set()

    def refresh():
        """Ask the hosts that answer for their tools, without making a
        listing wait for the ones that do not."""
        nonlocal refreshed
        if time.monotonic() - refreshed < REFRESH_EVERY:
            return
        refreshed = time.monotonic()
        task = asyncio.create_task(fleet("tools", "--refresh", "--json"))
        background.add(task)
        task.add_done_callback(background.discard)

    @server.list_tools()
    async def list_tools():
        refresh()
        return [
            types.Tool(
                name=tool["function"],
                description=tool["description"]
                if tool["local"]
                else f"On the host {tool['server']}: {tool['description']}",
                inputSchema=tool["inputSchema"],
            )
            for tool in await offered()
        ]

    # Errors raised here reach the client as a result with isError set
    @server.call_tool()
    async def call_tool(name, arguments):
        if name not in {tool["function"] for tool in await offered()}:
            raise ValueError(f"no such tool: {name}")
        status, output = await fleet("run", name, json.dumps(arguments or {}))
        if status != 0:
            raise RuntimeError(output)
        return [types.TextContent(type="text", text=output or "Done")]

    sessions = StreamableHTTPSessionManager(app=server, stateless=True)

    @contextlib.asynccontextmanager
    async def lifespan(_):
        async with sessions.run():
            yield

    class Endpoint:
        """The session manager as an ASGI app at exactly /mcp (a mount
        would redirect to /mcp/)."""

        async def __call__(self, scope, receive, send):
            await sessions.handle_request(scope, receive, send)

    app = Starlette(routes=[Route("/mcp", endpoint=Endpoint())], lifespan=lifespan)
    uvicorn.run(app, host=args.host, port=args.port, log_level="warning")


if __name__ == "__main__":
    main()
