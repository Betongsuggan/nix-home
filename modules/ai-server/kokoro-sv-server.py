"""Wyoming text-to-speech with a Swedish Kokoro voice (kokoro-sv).

    kokoro-sv-server --uri tcp://0.0.0.0:10210 --name Klara
                     --model Klara.pth --voicepack Klara.pt --config config.json
                     --g2p DIR [--threads N] [--speed 1.0]

Kokoro-82M fine-tuned for Swedish, with a neural Swedish pronunciation model
(trained on the NST lexicon) in front of it. The model, the voice and the
pronunciation files are given as paths: nothing is downloaded. `--g2p` is
the directory with the package's `g2p_sv.py`, `nst_g2p.py` and `g2p/`.

Speech is produced sentence by sentence, so a long answer starts after its
first sentence, both for a text sent whole and for one that arrives as a
stream (from a language model that is still writing).
"""

import argparse
import asyncio
import logging
import re
import sys
import time
from functools import partial

import numpy as np
import torch
from num2words import num2words
from scipy.signal import filtfilt, iirnotch
from sentence_stream import SentenceBoundaryDetector
from wyoming.audio import AudioChunk, AudioStart, AudioStop
from wyoming.error import Error
from wyoming.info import Attribution, Describe, Info, TtsProgram, TtsVoice
from wyoming.server import AsyncEventHandler, AsyncServer
from wyoming.tts import (
    Synthesize,
    SynthesizeChunk,
    SynthesizeStart,
    SynthesizeStop,
    SynthesizeStopped,
)

LOG = logging.getLogger("kokoro-sv")

RATE = 24000
# Tones the fine-tune's upsampler leaves in the audio (the package removes
# the same ones)
NOTCHES = [iirnotch(hz, Q=35, fs=RATE) for hz in (2400, 4800, 7200, 9600)]
# The model takes 510 symbols at a time; longer sentences are cut at a
# comma or a word
MAX_SYMBOLS = 480

CLOCK = re.compile(r"\b([01]?\d|2[0-3]):([0-5]\d)\b")
# Written short, said in full. These are replaced before the text is cut
# into sentences as well: "kl. 10" must not end one
ABBREVIATIONS = [
    (re.compile(r"\bkl\.?\s*(?=\d)", re.IGNORECASE), "klockan "),
    (re.compile(r"\bt\.\s?ex\.", re.IGNORECASE), "till exempel"),
    (re.compile(r"\bbl\.\s?a\.", re.IGNORECASE), "bland annat"),
    (re.compile(r"\bo\.\s?s\.\s?v\.", re.IGNORECASE), "och så vidare"),
    (re.compile(r"\bosv\.", re.IGNORECASE), "och så vidare"),
    (re.compile(r"\bca\.?\s*(?=\d)", re.IGNORECASE), "cirka "),
    # A list written for the eye: its dashes and numbering
    # (first after a colon or at the start, then the items that follow)
    (re.compile(r"(^|:)\s*(?:[-–•*]|\d+[.)])\s+(?=\S)"), r"\1 "),
    (re.compile(r"\s*\n\s*(?:[-–•*]|\d+[.)])\s+(?=\S)"), ", "),
    # From one time to another, and from one number to another
    (re.compile(r"(\d{1,2}:\d{2})\s*[-–]\s*(\d{1,2}:\d{2})"), r"\1 till \2"),
    # (not a telephone number: those start with a zero and go on)
    (re.compile(r"(?<![\d-])([1-9]\d{0,3})\s*[–-]\s*(\d{1,4})(?![\d-]|\s\d{2})"), r"\1 till \2"),
    (re.compile(r"(?<![\w.,])[-−](?=\d)"), "minus "),
]
SPOKEN = [
    (re.compile(r"\s*°\s*C\b"), " grader"),
    (re.compile(r"\s*°"), " grader"),
    (re.compile(r"\s*%"), " procent"),
    (re.compile(r"\bkWh\b"), "kilowattimmar"),
    (re.compile(r"\s*&\s*"), " och "),
    # What a language model writes for the eye
    (re.compile(r"[*_#`]+"), ""),
]


def swedish(number):
    return num2words(number, lang="sv")


def unabbreviated(text):
    for pattern, replacement in ABBREVIATIONS:
        text = pattern.sub(replacement, text)
    return text


def spoken(text):
    """The text as it is said. Plain numbers are spelled out further on, by
    the pronunciation model's own front end; a time of day is not a number
    ("19:45" would become "nitton, förtiofem" with a pause)."""

    def clock(match):
        hour, minute = int(match.group(1)), int(match.group(2))
        if minute == 0:
            return swedish(hour)
        if minute < 10:
            return f"{swedish(hour)} noll {swedish(minute)}"
        return f"{swedish(hour)} {swedish(minute)}"

    text = CLOCK.sub(clock, unabbreviated(text))
    for pattern, replacement in SPOKEN:
        text = pattern.sub(replacement, text)
    return " ".join(text.split())


class Voice:
    def __init__(self, args):
        # The files are model weights from the internet: read them as data
        # only, never as pickled code (the package's own loader does)
        load = torch.load
        torch.load = lambda *a, **k: load(*a, **{**k, "weights_only": True})

        sys.path.insert(0, args.g2p)
        from g2p_sv import SwedishG2P
        from kokoro import KModel

        self.speed = args.speed
        self.model = KModel(
            repo_id="hexgrad/Kokoro-82M", config=args.config, model=args.model
        ).eval()
        self.pack = torch.load(args.voicepack, map_location="cpu")
        self.g2p = SwedishG2P(backend="neural")

    def symbols(self, text):
        phonemes = self.g2p(text).replace("ʏ", "y")
        return [i for i in (self.model.vocab.get(p) for p in phonemes) if i is not None]

    def pieces(self, text):
        """The text in parts the model can take."""
        ids = self.symbols(text)
        if len(ids) <= MAX_SYMBOLS:
            return [ids] if ids else []
        for separator in (", ", " "):
            parts = text.split(separator)
            if len(parts) > 1:
                half = len(parts) // 2
                return self.pieces(separator.join(parts[:half])) + self.pieces(
                    separator.join(parts[half:])
                )
        return [ids[:MAX_SYMBOLS]]

    def synthesize(self, text):
        """16-bit mono audio at RATE for one sentence."""
        audio = []
        for ids in self.pieces(spoken(text)):
            with torch.no_grad():
                wave = self.model.forward_with_tokens(
                    torch.LongTensor([[0] + ids + [0]]),
                    self.pack[len(ids) - 1],
                    speed=self.speed,
                )[0]
            wave = wave.squeeze().cpu().numpy()
            for b, a in NOTCHES:
                wave = filtfilt(b, a, wave)
            audio.append(wave)
        if not audio:
            return b""
        wave = np.clip(np.concatenate(audio), -1.0, 1.0)
        return (wave * 32767).astype("<i2").tobytes()


class Handler(AsyncEventHandler):
    def __init__(self, info, voice, lock, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.info = info
        self.voice = voice
        # One sentence at a time: the model uses all its threads
        self.lock = lock
        self.streaming = False
        self.sentences = SentenceBoundaryDetector()

    async def say(self, text, start=True, stop=True):
        text = " ".join(text.strip().splitlines())
        began = time.monotonic()
        async with self.lock:
            audio = await asyncio.get_running_loop().run_in_executor(
                None, self.voice.synthesize, text
            )
        LOG.info(
            "%.2f s for %.1f s of speech: %s",
            time.monotonic() - began,
            len(audio) / 2 / RATE,
            text,
        )
        if start:
            await self.write_event(AudioStart(rate=RATE, width=2, channels=1).event())
        for at in range(0, len(audio), 4096):
            await self.write_event(
                AudioChunk(audio=audio[at : at + 4096], rate=RATE, width=2, channels=1).event()
            )
        if stop:
            await self.write_event(AudioStop().event())

    async def handle_event(self, event):
        if Describe.is_type(event.type):
            await self.write_event(self.info)
            return True
        try:
            if Synthesize.is_type(event.type):
                if self.streaming:
                    # Sent along with a stream for servers that cannot stream
                    return True
                sentences = SentenceBoundaryDetector()
                parts = list(sentences.add_chunk(unabbreviated(Synthesize.from_event(event).text)))
                last = sentences.finish()
                if last:
                    parts.append(last)
                if not parts:
                    await self.write_event(AudioStart(rate=RATE, width=2, channels=1).event())
                    await self.write_event(AudioStop().event())
                for number, sentence in enumerate(parts):
                    await self.say(
                        sentence, start=number == 0, stop=number == len(parts) - 1
                    )
            elif SynthesizeStart.is_type(event.type):
                self.streaming = True
                self.sentences = SentenceBoundaryDetector()
            elif SynthesizeChunk.is_type(event.type):
                # A piece at a time: an abbreviation cut in two by the
                # stream is not caught here, only in `spoken`
                for sentence in self.sentences.add_chunk(
                    unabbreviated(SynthesizeChunk.from_event(event).text)
                ):
                    await self.say(sentence)
            elif SynthesizeStop.is_type(event.type):
                last = self.sentences.finish()
                if last:
                    await self.say(last)
                await self.write_event(SynthesizeStopped().event())
        except Exception as error:
            await self.write_event(Error(text=str(error), code=type(error).__name__).event())
            raise
        return True


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--uri", required=True)
    parser.add_argument("--name", required=True, help="The voice's name, as announced")
    parser.add_argument("--model", required=True)
    parser.add_argument("--voicepack", required=True)
    parser.add_argument("--config", required=True)
    parser.add_argument("--g2p", required=True)
    parser.add_argument("--threads", type=int, default=0, help="0: all cores")
    parser.add_argument("--speed", type=float, default=1.0)
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")

    if args.threads:
        torch.set_num_threads(args.threads)
    began = time.monotonic()
    voice = Voice(args)
    # The first sentence is slow otherwise
    voice.synthesize("Hej.")
    LOG.info("%s is ready after %.1f s", args.name, time.monotonic() - began)

    source = Attribution(
        name="kokoro-sv", url="https://huggingface.co/Joakim/kokoro-sv-voices"
    )
    info = Info(
        tts=[
            TtsProgram(
                name="kokoro-sv",
                description="Kokoro with Swedish voices",
                attribution=source,
                installed=True,
                version=None,
                voices=[
                    TtsVoice(
                        name=args.name,
                        description=f"{args.name} (Swedish)",
                        attribution=source,
                        installed=True,
                        version=None,
                        languages=["sv_SE"],
                    )
                ],
                supports_synthesize_streaming=True,
            )
        ]
    ).event()
    server = AsyncServer.from_uri(args.uri)
    await server.run(partial(Handler, info, voice, asyncio.Lock()))


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
