#!/usr/bin/env python3
"""Transcribe an audio file locally with Whisper.

Tries faster-whisper, then openai-whisper, then the whisper CLI. Runs entirely
on this machine - the audio is never uploaded.

Writes transcript.txt and transcript.json beside the input file.
"""

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path


def write_outputs(audio, segments, text, backend, model):
    out_dir = audio.parent
    txt = out_dir / "transcript.txt"
    txt.write_text(text.strip() + "\n", encoding="utf-8")

    payload = {
        "backend": backend,
        "model": model,
        "source_audio": str(audio),
        "text": text.strip(),
        "segments": segments,
    }
    (out_dir / "transcript.json").write_text(
        json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    return txt


def try_faster_whisper(audio, model, language):
    try:
        from faster_whisper import WhisperModel
    except ImportError:
        return None

    # int8 keeps this usable on a CPU-only laptop, which is where reels get
    # transcribed in practice.
    whisper = WhisperModel(model, device="auto", compute_type="int8")
    raw_segments, _info = whisper.transcribe(str(audio), language=language)

    segments = []
    parts = []
    for seg in raw_segments:
        segments.append(
            {"start": round(seg.start, 2), "end": round(seg.end, 2), "text": seg.text.strip()}
        )
        parts.append(seg.text.strip())
    return segments, " ".join(parts), "faster-whisper"


def try_openai_whisper(audio, model, language):
    try:
        import whisper
    except ImportError:
        return None

    loaded = whisper.load_model(model)
    result = loaded.transcribe(str(audio), language=language)
    segments = [
        {
            "start": round(seg["start"], 2),
            "end": round(seg["end"], 2),
            "text": seg["text"].strip(),
        }
        for seg in result.get("segments", [])
    ]
    return segments, result.get("text", ""), "openai-whisper"


def try_whisper_cli(audio, model, language):
    if shutil.which("whisper") is None:
        return None

    out_dir = audio.parent
    cmd = [
        "whisper", str(audio),
        "--model", model,
        "--output_format", "json",
        "--output_dir", str(out_dir),
    ]
    if language:
        cmd += ["--language", language]

    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit("error: whisper CLI failed\n\n" + result.stderr.strip())

    produced = out_dir / (audio.stem + ".json")
    if not produced.exists():
        sys.exit("error: whisper CLI produced no JSON output")

    data = json.loads(produced.read_text(encoding="utf-8"))
    segments = [
        {
            "start": round(seg["start"], 2),
            "end": round(seg["end"], 2),
            "text": seg["text"].strip(),
        }
        for seg in data.get("segments", [])
    ]
    produced.unlink()
    return segments, data.get("text", ""), "whisper-cli"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("audio", help="audio file from fetch_reel.py")
    parser.add_argument(
        "--model",
        default="small",
        help="tiny | base | small | medium | large-v3 (default: small)",
    )
    parser.add_argument(
        "--language",
        default=None,
        help="ISO code such as 'en'. Omit to auto-detect.",
    )
    args = parser.parse_args()

    audio = Path(args.audio).expanduser().resolve()
    if not audio.exists():
        sys.exit("error: no such file: {}".format(audio))

    for backend in (try_faster_whisper, try_openai_whisper, try_whisper_cli):
        outcome = backend(audio, args.model, args.language)
        if outcome is not None:
            segments, text, name = outcome
            break
    else:
        sys.exit(
            "error: no Whisper backend available.\n"
            "  install one of:\n"
            "    pipx install faster-whisper   (fastest on CPU)\n"
            "    pip install openai-whisper"
        )

    if not text.strip():
        sys.exit(
            "error: transcript is empty - this reel probably has no speech.\n"
            "Re-fetch with --keep-video and read the on-screen text instead."
        )

    written = write_outputs(audio, segments, text, name, args.model)
    words = len(text.split())
    print("backend:    {} ({})".format(name, args.model))
    print("segments:   {}".format(len(segments)))
    print("words:      {}".format(words))
    print("transcript: {}".format(written))


if __name__ == "__main__":
    main()
