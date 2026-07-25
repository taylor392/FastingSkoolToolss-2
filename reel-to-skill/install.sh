#!/usr/bin/env bash
#
# Install the reel-to-skill skill.
#
# Default installs to ~/.claude/skills/, which Claude Code loads in EVERY
# workspace on this machine. That is the whole "install it everywhere" job -
# per-project copies are only needed when you want the skill committed to a
# specific repo so teammates get it too.
#
#   ./install.sh                          # user level - all workspaces
#   ./install.sh --projects ~/code        # ALSO copy into each git repo under ~/code
#   ./install.sh --check                  # report dependencies, install nothing
#   ./install.sh --install-deps           # attempt to install yt-dlp/ffmpeg/whisper
#
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_NAME="reel-to-skill"
USER_SKILLS="${HOME}/.claude/skills"

PROJECTS_ROOT=""
CHECK_ONLY=0
INSTALL_DEPS=0
DEPS_MISSING=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --projects)      PROJECTS_ROOT="${2:-}"; shift 2 ;;
    --check)         CHECK_ONLY=1; shift ;;
    --install-deps)  INSTALL_DEPS=1; shift ;;
    -h|--help)       sed -n '3,14p' "${BASH_SOURCE[0]}" | sed 's/^#\{1,\} \{0,1\}//'; exit 0 ;;
    *)               echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

say()  { printf '%s\n' "$*"; }
ok()   { printf '  ok      %s\n' "$*"; }
miss() { printf '  MISSING %s\n' "$*"; }

have() { command -v "$1" >/dev/null 2>&1; }

# A backend counts as present if the CLI is on PATH or either python package
# imports. Written with explicit ifs so `set -e` never sees a failing AND-list.
have_whisper_backend() {
  if have whisper; then
    return 0
  fi
  local py
  for py in python3 python; do
    if have "$py"; then
      if "$py" - <<'PY' >/dev/null 2>&1
import importlib.util as u, sys
sys.exit(0 if (u.find_spec("faster_whisper") or u.find_spec("whisper")) else 1)
PY
      then
        return 0
      fi
    fi
  done
  return 1
}

check_deps() {
  local missing=0
  say "Dependencies:"
  if have yt-dlp; then ok "yt-dlp"; else miss "yt-dlp   -> pipx install yt-dlp"; missing=1; fi
  if have ffmpeg; then ok "ffmpeg"; else miss "ffmpeg   -> brew install ffmpeg | apt install ffmpeg"; missing=1; fi
  if have_whisper_backend; then ok "whisper"; else miss "whisper  -> pipx install faster-whisper"; missing=1; fi
  return "$missing"
}

pip_install() {
  local pkg="$1"
  if have pipx; then
    pipx install "$pkg"
  else
    python3 -m pip install --user "$pkg"
  fi
}

install_deps() {
  say "Installing dependencies..."
  if have brew; then
    if ! have yt-dlp; then brew install yt-dlp; fi
    if ! have ffmpeg; then brew install ffmpeg; fi
  elif have apt-get; then
    if ! have ffmpeg; then
      sudo apt-get update
      sudo apt-get install -y ffmpeg
    fi
    if ! have yt-dlp; then pip_install yt-dlp; fi
  else
    say "  no brew or apt found - install ffmpeg and yt-dlp manually"
  fi

  if ! have_whisper_backend; then
    pip_install faster-whisper
  fi
}

install_to() {
  local dest_root="$1" label="$2"
  local dest="${dest_root}/${SKILL_NAME}"
  mkdir -p "$dest_root"

  if [[ -e "$dest" ]]; then
    local backup
    backup="${dest}.bak.$(date +%Y%m%d%H%M%S)"
    mv "$dest" "$backup"
    say "  replaced (previous version saved to ${backup})"
  fi

  mkdir -p "${dest}/scripts"
  cp "${SRC}/SKILL.md" "${dest}/SKILL.md"
  cp "${SRC}/scripts/fetch_reel.py" "${SRC}/scripts/transcribe.py" "${dest}/scripts/"
  chmod +x "${dest}/scripts/"*.py
  say "  installed -> ${dest}   (${label})"
}

if [[ $INSTALL_DEPS -eq 1 ]]; then
  install_deps
  say ""
fi

if ! check_deps; then
  DEPS_MISSING=1
fi
say ""

if [[ $CHECK_ONLY -eq 1 ]]; then
  exit 0
fi

say "Installing ${SKILL_NAME}:"
install_to "$USER_SKILLS" "active in every workspace on this machine"

if [[ -n "$PROJECTS_ROOT" ]]; then
  if [[ ! -d "$PROJECTS_ROOT" ]]; then
    say "  note: --projects path does not exist: ${PROJECTS_ROOT}"
  else
    say ""
    say "Also installing into git repos under ${PROJECTS_ROOT}:"
    found=0
    # -prune keeps find out of the .git directories themselves
    while IFS= read -r gitdir; do
      repo="$(dirname "$gitdir")"
      install_to "${repo}/.claude/skills" "$(basename "$repo")"
      found=$((found + 1))
    done < <(find "$PROJECTS_ROOT" -maxdepth 4 -type d -name .git -prune 2>/dev/null)
    if [[ $found -eq 0 ]]; then
      say "  no git repos found under ${PROJECTS_ROOT}"
    fi
  fi
fi

say ""
if [[ $DEPS_MISSING -eq 1 ]]; then
  say "Skill installed, but the dependencies above are missing - install them,"
  say "or re-run with --install-deps, before the skill will run end to end."
else
  say "Done. Paste a reel link into Claude Code and ask it to turn it into a skill."
fi
