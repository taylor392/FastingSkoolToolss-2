#!/usr/bin/env python3
"""Fetch a public short-form video's audio and metadata with yt-dlp.

Anonymous read of the public page - no login, no platform API, no keys.
Works on Instagram reels, TikTok, and YouTube Shorts.
"""

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

# Fields worth keeping. The caption lives in "description" on every platform
# yt-dlp normalizes, which is where the tool names usually are.
META_FIELDS = [
    "id",
    "title",
    "description",
    "uploader",
    "uploader_id",
    "channel",
    "duration",
    "upload_date",
    "webpage_url",
    "extractor_key",
    "like_count",
    "view_count",
]


def require(binary, install_hint):
    if shutil.which(binary) is None:
        sys.exit(
            "error: {} not found on PATH.\n  install it with: {}".format(
                binary, install_hint
            )
        )


def download(url, out_dir, keep_video):
    cmd = [
        "yt-dlp",
        "--no-playlist",
        "--no-progress",
        "--write-info-json",
        "--extract-audio",
        "--audio-format", "mp3",
        "--audio-quality", "0",
        "-o", str(out_dir / "media.%(ext)s"),
    ]
    if keep_video:
        cmd.append("--keep-video")
    cmd.append(url)

    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        stderr = result.stderr.strip()
        # The login wall is by far the most common failure; name it clearly
        # instead of dumping yt-dlp's stack.
        lowered = stderr.lower()
        if "login" in lowered or "private" in lowered or "rate-limit" in lowered:
            sys.exit(
                "error: this post is not publicly downloadable (private, "
                "age-gated, or rate-limited).\n"
                "Ask for a public link or the video file directly.\n\n"
                + stderr
            )
        sys.exit("error: yt-dlp failed\n\n" + stderr)


def collect(out_dir, url):
    info_files = sorted(out_dir.glob("*.info.json"))
    if not info_files:
        sys.exit("error: yt-dlp produced no metadata file")

    raw = json.loads(info_files[0].read_text(encoding="utf-8"))
    info_files[0].rename(out_dir / "raw.info.json")
    for leftover in out_dir.glob("*.info.json"):
        leftover.unlink()

    meta = {key: raw.get(key) for key in META_FIELDS}
    meta["source_url"] = url
    (out_dir / "meta.json").write_text(
        json.dumps(meta, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    return meta


def normalize_audio_name(out_dir):
    """yt-dlp names the file media.mp3; settle on audio.mp3 so stage 2 is
    a fixed path regardless of what the source container was."""
    src = out_dir / "media.mp3"
    if src.exists():
        dst = out_dir / "audio.mp3"
        src.replace(dst)
        return dst
    found = sorted(out_dir.glob("media.*"))
    audio = [f for f in found if f.suffix in (".mp3", ".m4a", ".opus", ".wav")]
    if not audio:
        sys.exit("error: no audio track was extracted - is ffmpeg installed?")
    dst = out_dir / ("audio" + audio[0].suffix)
    audio[0].replace(dst)
    return dst


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url", help="public reel / TikTok / Shorts URL")
    parser.add_argument(
        "--out",
        default="./.reel-work/reel",
        help="output directory (default: ./.reel-work/reel)",
    )
    parser.add_argument(
        "--keep-video",
        action="store_true",
        help="keep the video file too, for on-screen text the audio misses",
    )
    args = parser.parse_args()

    require("yt-dlp", "pipx install yt-dlp")
    require("ffmpeg", "brew install ffmpeg  |  apt install ffmpeg")

    out_dir = Path(args.out).expanduser().resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    download(args.url, out_dir, args.keep_video)
    audio = normalize_audio_name(out_dir)
    meta = collect(out_dir, args.url)

    print("audio:    {}".format(audio))
    print("metadata: {}".format(out_dir / "meta.json"))
    print("author:   {}".format(meta.get("uploader") or "unknown"))
    caption = (meta.get("description") or "").strip()
    if caption:
        preview = caption if len(caption) <= 280 else caption[:277] + "..."
        print("caption:  {}".format(preview.replace("\n", " ")))
    else:
        print("caption:  (none found)")
    print("\nnext: python3 transcribe.py {}".format(audio))


if __name__ == "__main__":
    main()
