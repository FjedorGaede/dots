#!/usr/bin/env python3
"""Thoughts: open-ended voice recordings → transcripts (README.md in this folder).

  thoughts.py record <dir>     record the default mic into <dir>/raw.pcm
                               stdout: "<seconds> <level 0..1>" every 80 ms
                               SIGINT/SIGTERM = stop, SIGUSR2 = pause/resume,
                               SIGUSR1 = discard (removes the recording)
  thoughts.py process <root>   transcribe every recording that still has a
                               raw.pcm; stdout: one JSON line per recording
  thoughts.py list <root>      all transcripts as JSON lines, oldest first

raw.pcm is headerless on purpose: it stays readable if the recorder is killed.
It is only deleted once transcript.md is written, so a failed transcription is
picked up again by the next `process`.
"""
import array
import fcntl
import json
import math
import os
import re
import signal
import subprocess
import sys
import time
import tomllib
import urllib.request
import uuid
import wave
from io import BytesIO
from pathlib import Path

RATE = 16000
FRAME = RATE * 80 // 1000          # samples per 80 ms frame
FRAME_SECS = FRAME / RATE
RAW, TRANSCRIPT, AUDIO = "raw.pcm", "transcript.md", "audio.opus"

# Silence removal
MIN_SILENCE = 0.8                  # seconds; shorter pauses stay untouched
PAD = 0.24                         # kept on both sides of speech
# Chunks for the speech model, always cut inside a pause where possible
MAX_CHUNK = 60.0
PARAGRAPH_PAUSE = 3.0              # a pause this long starts a new paragraph

WHISPY_CONFIG = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "whispy/config.toml"


def db(samples) -> float:
    if not len(samples):
        return -80.0
    rms = math.sqrt(math.sumprod(samples, samples) / len(samples)) / 32768
    return max(-80.0, 20 * math.log10(rms)) if rms > 0 else -80.0


def samples_of(data: bytes) -> array.array:
    out = array.array("h")
    out.frombytes(data[: len(data) // 2 * 2])
    return out


# ── record ───────────────────────────────────────────────────────────────────

def record(folder: Path) -> int:
    folder.mkdir(parents=True)
    raw_path = folder / RAW
    state = {"paused": False, "stop": False, "discard": False}
    child = None

    def stop(signum, _frame):
        state["stop"] = True
        state["discard"] = state["discard"] or signum == signal.SIGUSR1
        if child:
            child.terminate()      # ends the blocking read below

    def pause(_signum, _frame):
        state["paused"] = not state["paused"]

    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGUSR1):
        signal.signal(sig, stop)
    signal.signal(signal.SIGUSR2, pause)

    frames = 0
    floor = -42.0                  # learned noise floor, as in DictationPill
    with open(raw_path, "wb") as raw:
        fcntl.flock(raw, fcntl.LOCK_EX)     # `process` skips us while we record
        child = subprocess.Popen(
            ["pw-record", "--raw", "--rate", str(RATE), "--channels", "1", "--format", "s16",
             "-P", '{ media.role = "Communication" application.name = "Thoughts" }', "-"],
            stdout=subprocess.PIPE, stdin=subprocess.DEVNULL, start_new_session=True)
        if state["stop"]:
            child.terminate()
        while data := child.stdout.read(FRAME * 2):
            if state["paused"]:
                continue
            raw.write(data)
            raw.flush()
            frames += 1
            loud = db(samples_of(data))
            level = max(0.0, min(1.0, (loud - floor - 10) / 18))
            if loud < floor:
                floor += (loud - floor) * 0.3
            elif level <= 0.1:
                floor += 0.04
            try:
                print(f"{frames * FRAME_SECS:.2f} {level:.3f}", flush=True)
            except BrokenPipeError:        # the shell is gone → stop cleanly
                sys.stdout = open(os.devnull, "w")
                state["stop"] = True
                child.terminate()
        code = child.wait()

        if state["discard"] or frames == 0:
            raw_path.unlink()
            folder.rmdir()
    if state["stop"]:
        return 0
    print(f"pw-record ended unexpectedly (exit {code})", file=sys.stderr)
    return 1


# ── silence removal ──────────────────────────────────────────────────────────

def speech_ranges(pcm: array.array) -> list[tuple[int, int]]:
    """[(start, end)] in samples: everything except pauses ≥ MIN_SILENCE.

    The threshold adapts to the recording: microphones differ by 30 dB.
    """
    levels = [db(pcm[i:i + FRAME]) for i in range(0, len(pcm), FRAME)]
    if not levels:
        return []
    ranked = sorted(levels)
    quiet, loud = ranked[len(ranked) // 10], ranked[int(len(ranked) * 0.95)]
    threshold = quiet + min(10.0, (loud - quiet) * 0.35)

    ranges: list[list[int]] = []
    for i, level in enumerate(levels):
        if level < threshold:
            continue
        if ranges and (i - ranges[-1][1]) * FRAME_SECS < MIN_SILENCE:
            ranges[-1][1] = i + 1
        else:
            ranges.append([i, i + 1])
    pad = int(PAD * RATE)
    return [(max(0, a * FRAME - pad), min(len(pcm), b * FRAME + pad)) for a, b in ranges]


def chunks_of(ranges: list[tuple[int, int]]) -> list[tuple[bool, list[tuple[int, int]]]]:
    """Group ranges into chunks ≤ MAX_CHUNK: [(starts a paragraph, ranges)]."""
    limit = int(MAX_CHUNK * RATE)
    chunks, size, last_end = [], 0, None
    for start, end in ranges:
        paragraph = last_end is not None and start - last_end >= PARAGRAPH_PAUSE * RATE
        last_end = end
        # Talking for longer than a chunk without any pause → hard cut
        while start < end:
            piece = (start, min(end, start + limit))
            length = piece[1] - piece[0]
            if not chunks or paragraph or size + length > limit:
                chunks.append((paragraph, []))
                size = 0
            chunks[-1][1].append(piece)
            size += length
            start = piece[1]
            paragraph = False
    return chunks


# ── transcription (whispy's local servers) ───────────────────────────────────

def post(url: str, body: bytes, content_type: str, timeout: int) -> dict:
    req = urllib.request.Request(url, body, {"Content-Type": content_type})
    with urllib.request.urlopen(req, timeout=timeout) as res:
        return json.load(res)


def transcribe(pcm: array.array, config: dict) -> str:
    wav = BytesIO()
    with wave.open(wav, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())
    stt = config.get("stt", {})
    boundary = uuid.uuid4().hex
    fields = {"response_format": "json", "language": stt.get("language", "auto")}
    body = b"".join(
        f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode()
        for k, v in fields.items())
    body += (f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="audio.wav"\r\n'
             "Content-Type: audio/wav\r\n\r\n").encode() + wav.getvalue() + f"\r\n--{boundary}--\r\n".encode()
    url = f"http://{stt.get('host', '127.0.0.1')}:{stt.get('port', 8181)}/inference"
    answer = post(url, body, f"multipart/form-data; boundary={boundary}", 180)
    if "text" not in answer:
        raise RuntimeError(f"speech model: {answer.get('error', 'no text in the answer')}")
    return re.sub(r"\s+", " ", answer["text"]).strip()


def polish(text: str, config: dict) -> str:
    """Same fixes as dictation: exact corrections + fuzzy glossary."""
    for wrong, right in config.get("dictionary", {}).get("corrections", {}).items():
        text = re.sub(rf"(?<!\w){re.escape(wrong)}(?!\w)", lambda _m: right, text, flags=re.IGNORECASE)
    base = config.get("llm", {}).get("base_url")
    if not base:
        return text
    try:
        body = json.dumps({"model": "fuzzy", "messages": [{"role": "user", "content": text}]}).encode()
        answer = post(base + "/chat/completions", body, "application/json", 60)
        return answer["choices"][0]["message"]["content"] or text
    except (OSError, ValueError, LookupError) as e:
        print(f"glossary skipped: {e}", file=sys.stderr)    # nice to have only
        return text


def process_one(folder: Path, data: bytes, config: dict) -> str:
    pcm = samples_of(data)
    ranges = speech_ranges(pcm)
    text = ""
    for paragraph, parts in chunks_of(ranges):
        piece = array.array("h")
        for start, end in parts:
            piece.extend(pcm[start:end])
        part = transcribe(piece, config)
        if part:
            text += ("\n\n" if paragraph else " ") * bool(text) + part
    if text:
        text = polish(text, config)

    # Nothing recognized → keep the audio uncut, it's all there is
    kept = array.array("h")
    for start, end in ranges if text else [(0, len(pcm))]:
        kept.extend(pcm[start:end])
    subprocess.run(
        ["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-f", "s16le", "-ar", str(RATE), "-ac", "1",
         "-i", "-", "-c:a", "libopus", "-b:a", "24k", str(folder / AUDIO)],
        input=kept.tobytes(), check=True)

    tmp = folder / (TRANSCRIPT + ".tmp")
    tmp.write_text(text + "\n" if text else "", encoding="utf-8")
    tmp.replace(folder / TRANSCRIPT)
    (folder / RAW).unlink()
    return text


def process(root: Path) -> int:
    try:
        config = tomllib.loads(WHISPY_CONFIG.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        config = {}
    for raw_path in sorted(root.glob(f"*/{RAW}")):
        folder = raw_path.parent
        result = {"dir": str(folder), "text": "", "error": ""}
        try:
            with open(raw_path, "rb") as raw:
                try:
                    fcntl.flock(raw, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    continue                # still recording / already in work
                result["text"] = process_one(folder, raw.read(), config)
        except subprocess.CalledProcessError as e:
            result["error"] = f"ffmpeg exited with {e.returncode}"
        except Exception as e:              # one broken recording must not block the rest
            result["error"] = str(e) or type(e).__name__
        print(json.dumps(result), flush=True)
    return 0


# ── list ─────────────────────────────────────────────────────────────────────

def list_all(root: Path) -> int:
    for path in sorted(root.glob(f"*/{TRANSCRIPT}")):
        try:
            stamp = time.mktime(time.strptime(path.parent.name, "%Y-%m-%d_%H-%M-%S"))
        except ValueError:
            stamp = path.stat().st_mtime    # renamed folder
        text = path.read_text(encoding="utf-8", errors="replace").strip()
        if text:
            print(json.dumps({"timestamp": stamp, "text": text, "dir": str(path.parent)}))
    return 0


if __name__ == "__main__":
    commands = {"record": record, "process": process, "list": list_all}
    if len(sys.argv) != 3 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    sys.exit(commands[sys.argv[1]](Path(sys.argv[2])))
