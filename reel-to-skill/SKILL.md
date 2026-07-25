---
name: reel-to-skill
description: Turn any public Instagram reel, TikTok, or YouTube Short into a working Claude Code skill or agent. Downloads the video and caption with yt-dlp, transcribes the audio locally with Whisper (speech-to-text), then builds a skill from the transcript. Use when the user pastes a reel/TikTok/Shorts link and wants the technique in it installed, saved, turned into a skill or agent, or "do what this video says".
---

# Reel to Skill

Take a short-form video link and turn the technique it teaches into a real,
reusable skill. Three stages: **fetch → transcribe → build**.

Nothing is uploaded anywhere. `yt-dlp` reads the public page anonymously (no
login, no Instagram API, no keys) and Whisper transcribes on the local machine.

## When to use this

The user pastes a link to a public Instagram reel, TikTok, or YouTube Short and
wants what's in it — "install what he suggests", "turn this into a skill", "save
this technique", "do what this video says".

Not for long-form YouTube videos with existing captions — for those just pull
the transcript directly, no download needed.

## Stage 1 — Fetch

```bash
python3 scripts/fetch_reel.py "<url>" --out ./.reel-work/<slug>
```

Writes into the output directory:

| File | Contents |
| --- | --- |
| `audio.mp3` | extracted audio, the input to Whisper |
| `meta.json` | caption/description, author, title, duration, upload date, canonical URL |
| `raw.info.json` | full yt-dlp metadata, kept for anything `meta.json` drops |

Pass `--keep-video` if you need the frames too (on-screen text, UI walkthroughs,
anything spoken audio alone won't capture).

## Stage 2 — Transcribe

```bash
python3 scripts/transcribe.py ./.reel-work/<slug>/audio.mp3 --model small
```

Writes `transcript.txt` (plain text) and `transcript.json` (timestamped
segments) next to the audio.

Backends are tried in order — `faster-whisper`, then `openai-whisper`, then the
`whisper` CLI. Models: `tiny` `base` `small` `medium` `large-v3`. `small` is the
default and is the right tradeoff for a 30–90 second reel; go to `medium` only
when the audio is genuinely rough.

## Stage 3 — Build the skill

Read `transcript.txt` **and** `meta.json` together. The caption routinely names
the tool the audio only gestures at, and vice versa.

Then pull out, before writing anything:

- **The concrete artifact.** What does the viewer end up with — a script, a
  config file, a workflow, a prompt? If you can't name it, the video was
  motivational, not instructional. Say so instead of inventing a skill.
- **Named tools, with versions or install commands** as stated.
- **The actual steps**, in order, including ones the creator waved through.
- **What's missing.** Reels skip setup constantly. List the gaps rather than
  papering over them with plausible-sounding filler.

Hand that to `skill-creator` to scaffold the skill. Keep the transcript around
while iterating — it's the source of truth, and creators contradict their own
captions more often than you'd expect.

### Attribution

Record the creator and canonical URL in the generated skill's README. The
technique came from somebody.

## Verify before claiming it works

A skill built from a transcript is a hypothesis until it runs. Execute the thing
end to end at least once and report what actually happened. If a step in the
video doesn't work as described, say that plainly — do not quietly repair it and
present the result as the creator's method.

## Requirements

- `yt-dlp` — `pipx install yt-dlp` (or `brew install yt-dlp`)
- `ffmpeg` — required by both yt-dlp's audio extraction and Whisper
- one Whisper backend — `pipx install faster-whisper` (fastest on CPU) or
  `pip install openai-whisper`

`install.sh` checks all three and tells you exactly what's missing.

## Failure modes worth knowing

- **Private or age-gated post** — yt-dlp exits with a login error. There is no
  workaround here; ask the user for a public link or the video file itself.
- **No speech** — a music-only reel transcribes to noise or nothing. Re-fetch
  with `--keep-video` and read the on-screen text instead.
- **Rate limiting** — Instagram throttles bursts. Space out repeated fetches.
- **`ffmpeg` missing** — surfaces as a confusing yt-dlp postprocessing error.
  Check `ffmpeg -version` first.
