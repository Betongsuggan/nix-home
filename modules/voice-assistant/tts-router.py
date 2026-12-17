"""A text-to-speech service (Wyoming) that prefers a remote voice.

    tts-router --listen 127.0.0.1:10200 --local 127.0.0.1:10210
               --remote desktop.example.net:10210 [--cache DIR]

Each request goes to the remote service when it answers (a better voice on
a machine that may be asleep), and to this host's own otherwise.

Short answers that the remote voice has spoken are kept (`--cache`) and
played from there the next time the same words are asked for: at once,
and in the same voice also while the remote is away. They are kept per
voice, so another voice on the remote starts from nothing; what the local
service says is never kept. Home Assistant's own cache cannot do this: it
knows one service and one voice name, and would keep whoever spoke first.

Questions about what the service is and which voices it has are always
answered by the local one: Home Assistant keeps that answer, and the voice
it then asks for by name must exist when the remote is away. The remote
speaks with its own voice whatever name is asked for.

A text that arrives as a stream (a long answer, still being written) is
passed through as it is, in both directions, and not kept. If the remote
takes a request and closes without having answered, the request is given
to the local service from its beginning.
"""

import argparse
import asyncio
import hashlib
import json
import logging
import time
from pathlib import Path

LOG = logging.getLogger("tts-router")

# Longer answers are not the ones that repeat
KEEP_SECONDS = 20
KEEP_FILES = 1000


def address(text):
    host, _, port = text.rpartition(":")
    return host, int(port)


async def read_event(reader):
    """One Wyoming event: its bytes as sent, its type, data and payload."""
    line = await reader.readline()
    if not line:
        return None
    header = json.loads(line)
    data = header.get("data") or {}
    raw = line
    if length := header.get("data_length"):
        more = await reader.readexactly(length)
        raw += more
        data = {**data, **json.loads(more)}
    payload = b""
    if length := header.get("payload_length"):
        payload = await reader.readexactly(length)
        raw += payload
    return raw, header.get("type"), data, payload


def event(kind, data=None, payload=b""):
    body = json.dumps(data or {}).encode()
    header = {"type": kind, "data_length": len(body)}
    if payload:
        header["payload_length"] = len(payload)
    return json.dumps(header).encode() + b"\n" + body + payload


class Cache:
    """What the remote voice has said, by voice and text."""

    def __init__(self, directory):
        self.directory = Path(directory) if directory else None
        self.voice = None
        if self.directory and (self.directory / "voice").exists():
            # The voice last seen: still the one to play while it is away
            self.voice = (self.directory / "voice").read_text().strip() or None

    def known(self, voice):
        if self.directory and voice != self.voice:
            LOG.info("the remote voice is %s", voice)
            self.voice = voice
            self.directory.mkdir(parents=True, exist_ok=True)
            (self.directory / "voice").write_text(voice)

    def path(self, text):
        if not (self.directory and self.voice):
            return None
        name = "".join(c if c.isalnum() else "_" for c in self.voice)
        return self.directory / name / hashlib.sha256(text.encode()).hexdigest()

    def get(self, text):
        path = self.path(text)
        if path is None or not path.with_suffix(".json").exists():
            return None
        try:
            path.with_suffix(".pcm").touch()
            return json.loads(path.with_suffix(".json").read_text()), path.with_suffix(".pcm").read_bytes()
        except (OSError, ValueError):
            return None

    def put(self, text, form, audio):
        path = self.path(text)
        seconds = len(audio) / (form["rate"] * form["width"] * form["channels"])
        if path is None or not audio or seconds > KEEP_SECONDS:
            return
        path.parent.mkdir(parents=True, exist_ok=True)
        path.with_suffix(".pcm").write_bytes(audio)
        path.with_suffix(".json").write_text(json.dumps(form))
        kept = sorted(path.parent.glob("*.pcm"), key=lambda p: p.stat().st_mtime)
        for old in kept[:-KEEP_FILES]:
            old.unlink(missing_ok=True)
            old.with_suffix(".json").unlink(missing_ok=True)


class Router:
    def __init__(self, args):
        self.local = address(args.local)
        self.remote = address(args.remote)
        self.timeout = args.connect_timeout
        self.retry = args.retry
        self.away_until = 0.0
        self.cache = Cache(args.cache)
        self.asked = 0.0

    async def connect_remote(self):
        if time.monotonic() < self.away_until:
            return None
        try:
            return await asyncio.wait_for(asyncio.open_connection(*self.remote), self.timeout)
        except (OSError, asyncio.TimeoutError):
            # Not asked again for a while: a sleeping host does not refuse,
            # it lets every request wait for the timeout
            self.away_until = time.monotonic() + self.retry
            LOG.info("remote does not answer; without it for the next %d s", self.retry)
            return None

    async def remote_voice(self):
        """Ask the remote, now and then, which voice it has: it may have
        been given another."""
        if not self.cache.directory or time.monotonic() - self.asked < 60:
            return
        self.asked = time.monotonic()
        connection = await self.connect_remote()
        if connection is None:
            return
        reader, writer = connection
        try:
            writer.write(event("describe"))
            answer = await asyncio.wait_for(read_event(reader), 3)
            self.cache.known(answer[2]["tts"][0]["voices"][0]["name"])
        except (OSError, asyncio.TimeoutError, KeyError, IndexError, TypeError, ValueError):
            pass
        finally:
            writer.close()

    async def backend(self, kind):
        """A connection to the service this request goes to, and its name."""
        if kind != "describe":
            connection = await self.connect_remote()
            if connection is not None:
                return "remote", connection
        return "local", await asyncio.open_connection(*self.local)

    async def say(self, raw, text, writer, began):
        """A whole text: from what is kept, else spoken by a service (and
        kept if that was the remote one)."""
        await self.remote_voice()
        if kept := self.cache.get(text):
            form, audio = kept
            writer.write(event("audio-start", form))
            for at in range(0, len(audio), 4096):
                writer.write(event("audio-chunk", form, audio[at:at + 4096]))
            writer.write(event("audio-stop"))
            await writer.drain()
            LOG.info("kept (%s), first audio after %.2f s", self.cache.voice, time.monotonic() - began)
            return
        name, (upstream, downstream) = await self.backend("synthesize")
        try:
            while True:
                downstream.write(raw)
                await downstream.drain()
                form, audio, answered = None, [], False
                while (answer := await read_event(upstream)) is not None:
                    if not answered and name == "remote":
                        LOG.info("remote, first audio after %.2f s", time.monotonic() - began)
                    elif not answered:
                        LOG.info("local, first audio after %.2f s", time.monotonic() - began)
                    answered = True
                    writer.write(answer[0])
                    await writer.drain()
                    if answer[1] == "audio-start":
                        form = {k: answer[2][k] for k in ("rate", "width", "channels")}
                    elif answer[1] == "audio-chunk":
                        audio.append(answer[3])
                    elif answer[1] == "audio-stop":
                        if name == "remote" and form:
                            self.cache.put(text, form, b"".join(audio))
                        return
                    elif answer[1] == "error":
                        return
                if answered or name == "local":
                    return
                LOG.info("remote closed without an answer; local instead")
                self.away_until = time.monotonic() + self.retry
                downstream.close()
                name = "local"
                upstream, downstream = await asyncio.open_connection(*self.local)
        finally:
            downstream.close()

    async def pipe(self, kind, raw, reader, writer, began):
        """Everything else: the bytes as they are, in both directions."""
        name, (upstream, downstream) = await self.backend(kind)
        # What the client has sent, kept until the service answers, so that
        # the request can be given to the other one
        sent = [raw]
        answered = False
        downstream.write(raw)

        async def forward():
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
        finally:
            for task in tasks:
                task.cancel()
            downstream.close()

    async def handle(self, reader, writer):
        began = time.monotonic()
        try:
            first = await read_event(reader)
            if first is None:
                return
            raw, kind, data, _ = first
            if kind == "synthesize" and data.get("text"):
                await self.say(raw, data["text"], writer, began)
                # The client closes when it has what it asked for
                await reader.read()
            else:
                await self.pipe(kind, raw, reader, writer, began)
        except (OSError, ValueError, asyncio.IncompleteReadError):
            pass
        finally:
            try:
                writer.close()
            except OSError:
                pass


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--listen", required=True)
    parser.add_argument("--local", required=True)
    parser.add_argument("--remote", required=True)
    parser.add_argument("--cache", help="directory for what the remote voice has said")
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
