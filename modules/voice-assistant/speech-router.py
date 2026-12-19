"""Speech-to-text router (Wyoming protocol).

usage: speech-router --uri tcp://HOST:PORT --local tcp://HOST:PORT
                     --remote http://HOST:PORT/inference --language LANG
                     [--speaker-model FILE --speakers-dir DIR
                      [--speaker-webhook URL] [--speaker-threshold N]]
                     [--wake COMMAND...]

Listens as a Wyoming speech-to-text service. A request goes to the remote
whisper.cpp server (`whisper-server`, on a machine with a graphics card)
when that answers, and to the local Wyoming service otherwise. When the
remote does not answer, the wake command is run in the background, so that
the next request finds it up.

With a speaker model, each request's voice is also compared with the
voiceprints people have enrolled, and Home Assistant is told who spoke.
"""

import argparse
import array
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
from pathlib import Path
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


def describe_audio(start, chunks):
    """How long a request's audio is and where the last loud tenth of a
    second in it ends, e.g. "2.4 s, speech until 2.1 s". A request the node
    cut off ends in speech; one heard whole ends in silence."""
    audio = b"".join(chunk.audio for chunk in chunks)
    seconds = len(audio) / (start.rate * start.width * start.channels)
    if start.width != 2 or not audio:
        return f"{seconds:.1f} s"
    samples = array.array("h", audio)
    frame = start.rate * start.channels // 10
    peaks = [max(map(abs, samples[i : i + frame])) for i in range(0, len(samples), frame)]
    loud = [i for i, peak in enumerate(peaks) if peak >= 0.1 * max(peaks)]
    return f"{seconds:.1f} s, speech until {(loud[-1] + 1) / 10 if loud else 0:.1f} s"


class Speakers:
    """Who is speaking: a voiceprint of each request, compared with the
    ones people have enrolled. A convenience (whose calendar, whose music),
    never a proof of identity.

    The directory holds one `<name>.json` per person (a list of voiceprints)
    and, while someone is enrolling, `enrol` ("<name> <requests left>")."""

    # Below this much speech a voiceprint says little
    MIN_SECONDS = 1.0
    # What the model was trained on, and what Home Assistant sends
    SAMPLE_RATE = 16000

    def __init__(self, model, directory, threshold):
        import numpy
        import sherpa_onnx

        self.numpy = numpy
        self.directory = Path(directory)
        self.directory.mkdir(parents=True, exist_ok=True)
        self.threshold = threshold
        self.extractor = sherpa_onnx.SpeakerEmbeddingExtractor(
            sherpa_onnx.SpeakerEmbeddingExtractorConfig(model=model, num_threads=2)
        )

    def voiceprint(self, start, chunks):
        """The voiceprint of a request (a unit vector), or None when there
        is too little of it or its format is not the model's."""
        numpy = self.numpy
        if start is None or start.width != 2 or start.rate != self.SAMPLE_RATE:
            return None
        samples = numpy.frombuffer(b"".join(chunk.audio for chunk in chunks), dtype=numpy.int16)
        if start.channels > 1:
            samples = samples.reshape(-1, start.channels).mean(axis=1)
        if len(samples) < self.MIN_SECONDS * start.rate:
            return None
        stream = self.extractor.create_stream()
        stream.accept_waveform(sample_rate=start.rate, waveform=samples.astype(numpy.float32) / 32768)
        stream.input_finished()
        vector = numpy.array(self.extractor.compute(stream), dtype=numpy.float32)
        return vector / (numpy.linalg.norm(vector) or 1.0)

    def enrolled(self):
        """{name: [voiceprint..]}, read each time: enrolling changes it
        while the router runs, and there are a handful of small files."""
        people = {}
        for path in sorted(self.directory.glob("*.json")):
            people[path.stem] = [
                self.numpy.array(vector, dtype=self.numpy.float32) for vector in json.loads(path.read_text())
            ]
        return people

    def enrol(self, vector):
        """Add the voiceprint to the person who is enrolling, if anyone;
        that person's name then."""
        ticket = self.directory / "enrol"
        if not ticket.exists():
            return None
        name, left = ticket.read_text().split()
        path = self.directory / f"{name}.json"
        vectors = json.loads(path.read_text()) if path.exists() else []
        vectors.append([float(value) for value in vector])
        path.write_text(json.dumps(vectors))
        if int(left) > 1:
            ticket.write_text(f"{name} {int(left) - 1}")
        else:
            ticket.unlink()
        LOG.info("speaker: enrolled a voiceprint for %s (%d now, %d to go)", name, len(vectors), int(left) - 1)
        return name

    def identify(self, start, chunks):
        """(name or None, score, {name: score}) for a request. The score of
        a person is the similarity to the closest of their voiceprints."""
        vector = self.voiceprint(start, chunks)
        if vector is None:
            return None, 0.0, {}
        enrolling = self.enrol(vector)
        if enrolling:
            return enrolling, 1.0, {enrolling: 1.0}
        scores = {
            name: max(float(vector @ known) for known in vectors)
            for name, vectors in self.enrolled().items()
            if vectors
        }
        if not scores:
            return None, 0.0, {}
        best = max(scores, key=scores.get)
        return (best if scores[best] >= self.threshold else None), scores[best], scores


class Router:
    def __init__(self, args):
        self.speakers = (
            Speakers(args.speaker_model, args.speakers_dir, args.speaker_threshold)
            if args.speaker_model
            else None
        )
        self.speaker_webhook = args.speaker_webhook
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
        LOG.info("audio: %s", describe_audio(start, chunks))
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

    def publish(self, name, score):
        """Tell Home Assistant who spoke (blocking; a local webhook)."""
        request = urllib.request.Request(
            self.speaker_webhook,
            data=json.dumps({"speaker": name or "unknown", "score": round(score, 2)}).encode(),
            headers={"Content-Type": "application/json"},
        )
        urllib.request.urlopen(request, timeout=2).close()

    async def who(self, start, chunks):
        """Who is speaking, published before the request's text goes back,
        so that whatever acts on the text can know. Never in the way of the
        request: any failure here is only logged."""
        if self.speakers is None:
            return
        try:
            began = time.monotonic()
            name, score, scores = await asyncio.to_thread(self.speakers.identify, start, chunks)
            LOG.info(
                "speaker: %s (%s), %.2f s",
                name or "unknown",
                ", ".join(f"{person} {value:.2f}" for person, value in sorted(scores.items())) or "nobody enrolled",
                time.monotonic() - began,
            )
            if self.speaker_webhook:
                await asyncio.to_thread(self.publish, name, score)
        except Exception as error:  # noqa: BLE001
            LOG.warning("speaker: not identified (%s)", error)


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
            text, _ = await asyncio.gather(
                self.router.transcribe(self.start, self.chunks, self.language),
                self.router.who(self.start, self.chunks),
            )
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
    parser.add_argument("--speaker-model", help="speaker-embedding model (ONNX); with it, who is speaking is worked out")
    parser.add_argument("--speakers-dir", help="where the enrolled voiceprints are")
    parser.add_argument("--speaker-threshold", type=float, default=0.6, help="similarity from which a voice counts as that person's")
    parser.add_argument("--speaker-webhook", help="Home Assistant webhook URL that is told who spoke")
    parser.add_argument("--wake", nargs=argparse.REMAINDER, default=[], help="command that wakes the remote")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    asyncio.run(serve(args))


if __name__ == "__main__":
    main()
