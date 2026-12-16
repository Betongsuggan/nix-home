"""Speech-to-text router (Wyoming protocol).

usage: speech-router --uri tcp://HOST:PORT --local tcp://HOST:PORT
                     --remote http://HOST:PORT/inference --language LANG
                     [--wake COMMAND...]

Listens as a Wyoming speech-to-text service. A request goes to the remote
whisper.cpp server (`whisper-server`, on a machine with a graphics card)
when that answers, and to the local Wyoming service otherwise. When the
remote does not answer, the wake command is run in the background, so that
the next request finds it up.
"""

import argparse
import asyncio
import io
import json
import logging
import time
import urllib.error
import urllib.request
import uuid
import wave
from functools import partial
from urllib.parse import urlparse

from wyoming.asr import Transcribe, Transcript
from wyoming.audio import AudioChunk, AudioStart, AudioStop
from wyoming.client import AsyncClient
from wyoming.event import Event
from wyoming.info import Describe, Info
from wyoming.server import AsyncEventHandler, AsyncServer

LOG = logging.getLogger("speech-router")

# How long the remote may take to accept a connection, and to transcribe
CONNECT_TIMEOUT = 0.4
REMOTE_TIMEOUT = 10
WAKE_EVERY = 120


class Router:
    def __init__(self, args):
        self.local = args.local
        self.remote = args.remote
        self.language = args.language
        self.wake = args.wake
        self.woken = 0.0
        self.info = None
        endpoint = urlparse(args.remote)
        self.remote_address = (endpoint.hostname, endpoint.port or 80)

    async def describe(self):
        """What the local service says about itself; the router answers
        the same, since it offers the same languages."""
        if self.info is None:
            async with AsyncClient.from_uri(self.local) as client:
                await client.write_event(Describe().event())
                while True:
                    event = await client.read_event()
                    if event is None:
                        raise ConnectionError("the local service closed the connection")
                    if Info.is_type(event.type):
                        self.info = event
                        break
        return self.info

    async def remote_answers(self):
        try:
            _, writer = await asyncio.wait_for(
                asyncio.open_connection(*self.remote_address), CONNECT_TIMEOUT
            )
            writer.close()
            return True
        except (OSError, asyncio.TimeoutError):
            return False

    def post(self, audio, language):
        """The remote's transcript of a WAV file (blocking)."""
        boundary = uuid.uuid4().hex
        fields = {"language": language, "response_format": "json", "temperature": "0.0"}
        body = b"".join(
            f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode()
            for name, value in fields.items()
        )
        body += (
            f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="request.wav"\r\n'
            "Content-Type: audio/wav\r\n\r\n"
        ).encode()
        body += audio + f"\r\n--{boundary}--\r\n".encode()
        request = urllib.request.Request(
            self.remote,
            data=body,
            headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
        )
        with urllib.request.urlopen(request, timeout=REMOTE_TIMEOUT) as response:
            # One line: the server separates segments with newlines
            return " ".join(json.load(response)["text"].split())

    async def wake_remote(self):
        if not self.wake or time.monotonic() - self.woken < WAKE_EVERY:
            return
        self.woken = time.monotonic()
        LOG.info("waking the remote")
        process = await asyncio.create_subprocess_exec(
            *self.wake,
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.DEVNULL,
        )
        await process.wait()

    async def transcribe_local(self, start, chunks, language):
        async with AsyncClient.from_uri(self.local) as client:
            await client.write_event(Transcribe(language=language).event())
            await client.write_event(start.event())
            for chunk in chunks:
                await client.write_event(chunk.event())
            await client.write_event(AudioStop().event())
            while True:
                event = await client.read_event()
                if event is None:
                    raise ConnectionError("the local service closed the connection")
                if Transcript.is_type(event.type):
                    return Transcript.from_event(event).text.strip()

    async def transcribe(self, start, chunks, language):
        began = time.monotonic()
        if await self.remote_answers():
            buffer = io.BytesIO()
            with wave.open(buffer, "wb") as file:
                file.setnchannels(start.channels)
                file.setsampwidth(start.width)
                file.setframerate(start.rate)
                file.writeframes(b"".join(chunk.audio for chunk in chunks))
            try:
                text = await asyncio.to_thread(self.post, buffer.getvalue(), language)
                LOG.info("remote, %.1f s: %s", time.monotonic() - began, text)
                return text
            except (OSError, urllib.error.URLError, KeyError, ValueError) as error:
                LOG.warning("the remote failed (%s), using the local service", error)
        else:
            # Not awaited: the answer does not wait for the wake
            asyncio.get_running_loop().create_task(self.wake_remote())
        text = await self.transcribe_local(start, chunks, language)
        LOG.info("local, %.1f s: %s", time.monotonic() - began, text)
        return text


class Handler(AsyncEventHandler):
    def __init__(self, router, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.router = router
        self.language = router.language
        self.start = None
        self.chunks = []

    async def handle_event(self, event: Event) -> bool:
        if Describe.is_type(event.type):
            await self.write_event(await self.router.describe())
        elif Transcribe.is_type(event.type):
            self.language = Transcribe.from_event(event).language or self.router.language
        elif AudioStart.is_type(event.type):
            self.start = AudioStart.from_event(event)
            self.chunks = []
        elif AudioChunk.is_type(event.type):
            chunk = AudioChunk.from_event(event)
            if self.start is None:
                self.start = AudioStart(rate=chunk.rate, width=chunk.width, channels=chunk.channels)
            self.chunks.append(chunk)
        elif AudioStop.is_type(event.type):
            text = await self.router.transcribe(self.start, self.chunks, self.language)
            await self.write_event(Transcript(text=text, language=self.language).event())
            return False
        return True


async def serve(args):
    router = Router(args)
    server = AsyncServer.from_uri(args.uri)
    await server.run(partial(Handler, router))


def main():
    parser = argparse.ArgumentParser(prog="speech-router", description=__doc__.split("\n")[0])
    parser.add_argument("--uri", required=True, help="where to listen (Wyoming)")
    parser.add_argument("--local", required=True, help="the local Wyoming speech-to-text service")
    parser.add_argument("--remote", required=True, help="the remote whisper-server inference URL")
    parser.add_argument("--language", required=True, help="language of requests that name none")
    parser.add_argument("--wake", nargs=argparse.REMAINDER, default=[], help="command that wakes the remote")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    asyncio.run(serve(args))


if __name__ == "__main__":
    main()
