# reel-to-skill

Turn any public Instagram reel, TikTok, or YouTube Short into a working Claude
Code skill.

**yt-dlp** fetches the video and caption anonymously → **Whisper** transcribes
the audio locally → **skill-creator** builds a skill from the transcript.

No API keys, no Instagram login, no paid accounts. The audio never leaves your
machine.

## Install

```bash
git clone https://github.com/taylor392/fastingskooltoolss-2.git
cd fastingskooltoolss-2/reel-to-skill
./install.sh --install-deps
```

That installs to `~/.claude/skills/reel-to-skill/`, which Claude Code loads in
**every workspace on the machine** — user-level skills are global, so there is
nothing to repeat per project.

| Command | Effect |
| --- | --- |
| `./install.sh` | user level — all workspaces |
| `./install.sh --check` | report dependencies, change nothing |
| `./install.sh --install-deps` | install yt-dlp, ffmpeg, and faster-whisper first |
| `./install.sh --projects ~/code` | *also* drop a copy in each git repo under `~/code` |

Use `--projects` only when you want the skill committed into a specific repo so
teammates get it on clone. For your own machine the default is enough.

Re-running is safe: an existing install is moved to `reel-to-skill.bak.<timestamp>`
before the new one is written.

## Use

Paste a link into Claude Code:

> turn https://www.instagram.com/reel/XXXXXXXX/ into a skill

Or drive the stages by hand:

```bash
python3 scripts/fetch_reel.py "<url>" --out ./.reel-work/demo
python3 scripts/transcribe.py ./.reel-work/demo/audio.mp3 --model small
```

You get `audio.mp3`, `meta.json` (caption, author, duration), `transcript.txt`,
and `transcript.json` (timestamped segments).

## Requirements

- `yt-dlp`
- `ffmpeg` — needed by both yt-dlp's audio extraction and Whisper
- a Whisper backend — `faster-whisper` (fastest on CPU) or `openai-whisper`

`./install.sh --check` tells you which are missing.

## Known limits

- **Private or age-gated posts can't be fetched.** There's no workaround; use a
  public link or the video file itself.
- **Music-only reels transcribe to nothing.** Re-run `fetch_reel.py` with
  `--keep-video` and read the on-screen text.
- **Instagram rate-limits bursts.** Space out repeated fetches.
- A skill generated from a transcript is a draft. Run it once before trusting it
  — reels skip setup steps constantly.

## Credit

The technique is from [this reel](https://www.instagram.com/reel/DbOcjY7RAz7/)
by Jens AI ("Turn Reels into Claude Skills"). This repo is an implementation of
it, not the creator's own code.
