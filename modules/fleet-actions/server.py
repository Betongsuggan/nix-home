"""MCP server for a set of declared actions (stdio).

usage: actions-mcp ACTIONS.json NAME

ACTIONS.json is the Nix declaration (lib.actionType) as JSON:
  { name: { description, command, parameters: { p: { description, enum } },
            confirm } }
Every action is one tool. A call runs the action's command without a shell,
after its arguments have been checked against the declaration.
"""

import asyncio
import json
import sys

import mcp.types as types
from mcp.server.lowlevel import Server
from mcp.server.stdio import stdio_server


def schema(action):
    properties = {}
    for name, parameter in action["parameters"].items():
        properties[name] = {"type": "string"}
        if parameter["description"]:
            properties[name]["description"] = parameter["description"]
        if parameter["enum"] is not None:
            properties[name]["enum"] = parameter["enum"]
    return {
        "type": "object",
        "properties": properties,
        "required": sorted(properties),
        "additionalProperties": False,
    }


def argv(action, arguments):
    """The command with its parameters filled in; ValueError when the
    arguments are not exactly the declared ones."""
    parameters = action["parameters"]
    unknown = sorted(set(arguments) - set(parameters))
    if unknown:
        raise ValueError(f"unknown argument: {', '.join(unknown)}")
    for name, parameter in parameters.items():
        value = arguments.get(name)
        if not isinstance(value, str):
            raise ValueError(f"missing argument: {name}")
        if parameter["enum"] is not None and value not in parameter["enum"]:
            allowed = ", ".join(parameter["enum"])
            raise ValueError(f"{name} must be one of: {allowed}")
    command = []
    for word in action["command"]:
        for name in parameters:
            word = word.replace("{" + name + "}", arguments[name])
        command.append(word)
    return command


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[1]) as file:
        actions = json.load(file)
    server = Server(sys.argv[2])

    @server.list_tools()
    async def list_tools():
        return [
            types.Tool(
                name=name,
                description=action["description"],
                inputSchema=schema(action),
                # What a client should ask about before calling
                annotations=types.ToolAnnotations(
                    destructiveHint=action["confirm"]
                ),
            )
            for name, action in sorted(actions.items())
        ]

    # Errors raised here reach the client as a result with isError set
    @server.call_tool()
    async def call_tool(name, arguments):
        if name not in actions:
            raise ValueError(f"no such action: {name}")
        command = argv(actions[name], arguments or {})
        process = await asyncio.create_subprocess_exec(
            *command,
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
        )
        output, _ = await process.communicate()
        text = output.decode(errors="replace").strip()
        if process.returncode != 0:
            raise RuntimeError(f"exit status {process.returncode}\n{text}")
        return [types.TextContent(type="text", text=text or "Done")]

    async def serve():
        async with stdio_server() as (read, write):
            await server.run(
                read, write, server.create_initialization_options()
            )

    asyncio.run(serve())


if __name__ == "__main__":
    main()
