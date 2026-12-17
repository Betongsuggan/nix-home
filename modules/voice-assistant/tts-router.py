"""A text-to-speech service (Wyoming) that prefers a remote voice.

    tts-router --listen 127.0.0.1:10200 --local 127.0.0.1:10210
               --remote desktop.example.net:10210

Each request goes to the remote service when it answers (a better voice on
a machine that may be asleep), and to this host's own otherwise. A request
is a connection: its bytes are passed on as they are, in both directions,
so streamed text and streamed audio work as the services do them.

Questions about what the service is and which voices it has are always
answered by the local one: Home Assistant keeps that answer, and the voice
it then asks for by name must exist when the remote is away. The remote
speaks with its own voice whatever name is asked for.

If the remote takes the connection and closes it without having answered,
the request is given to the local service from its beginning.
"""

import argparse
import asyncio
import json
import logging
import time

LOG = logging.getLogger("tts-router")


def address(text):
    host, _, port = text.rpartition(":")
    return host, int(port)


class Router:
    def __init__(self, args):
        self.local = address(args.local)
        self.remote = address(args.remote)
        self.timeout = args.connect_timeout
        self.retry = args.retry
        self.away_until = 0.0

    async def backend(self, kind):
        """A connection to the service this request goes to, and its name."""
        if kind != "describe" and time.monotonic() >= self.away_until:
            try:
                return "remote", await asyncio.wait_for(
                    asyncio.open_connection(*self.remote), self.timeout
                )
            except (OSError, asyncio.TimeoutError):
                # Not asked again for a while: a sleeping host does not
                # refuse, it lets every request wait for the timeout
                self.away_until = time.monotonic() + self.retry
                LOG.info("remote does not answer; local for the next %d s", self.retry)
        return "local", await asyncio.open_connection(*self.local)

    async def handle(self, reader, writer):
        began = time.monotonic()
        first = await reader.readline()
        if not first:
            writer.close()
            return
        try:
            kind = json.loads(first).get("type")
        except ValueError:
            kind = None
        name, (upstream, downstream) = await self.backend(kind)
        # What the client has sent, kept until the service answers, so that
        # the request can be given to the other one
        sent = [first]
        answered = False
        downstream.write(first)

        async def forward():
            nonlocal downstream
            while data := await reader.read(65536):
                if not answered:
                    sent.append(data)
                downstream.write(data)
                await downstream.drain()
            downstream.write_eof()

        async def back():
            nonlocal answered, name, upstream, downstream
            while True:
                data = await upstream.read(65536)
                if not data:
                    if answered or name == "local":
                        break
                    LOG.info("remote closed without an answer; local instead")
                    self.away_until = time.monotonic() + self.retry
                    name = "local"
                    upstream, downstream = await asyncio.open_connection(*self.local)
                    for part in list(sent):
                        downstream.write(part)
                    await downstream.drain()
                    continue
                if not answered:
                    answered = True
                    sent.clear()
                    if kind != "describe":
                        LOG.info("%s, first audio after %.2f s", name, time.monotonic() - began)
                writer.write(data)
                await writer.drain()

        tasks = [asyncio.create_task(forward()), asyncio.create_task(back())]
        try:
            # Done when the service has said everything; the client closing
            # early ends it too
            await tasks[1]
        except (OSError, asyncio.IncompleteReadError):
            pass
        finally:
            for task in tasks:
                task.cancel()
            for stream in (writer, downstream):
                try:
                    stream.close()
                except OSError:
                    pass


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--listen", required=True)
    parser.add_argument("--local", required=True)
    parser.add_argument("--remote", required=True)
    parser.add_argument("--connect-timeout", type=float, default=0.4)
    parser.add_argument("--retry", type=int, default=20, help="seconds before a remote that did not answer is tried again")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    host, port = address(args.listen)
    server = await asyncio.start_server(Router(args).handle, host, port)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
