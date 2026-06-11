#!/usr/bin/env bash
#
# mac_ir.sh — macOS Incident Response toolkit (DEFENSIVE)
#
# Purpose: triage a compromised Mac for tunnel/C2 + persistence, preserve
# evidence for an IR provider (e.g. Huntress), and — only when explicitly
# asked — quarantine findings and harden the box. It never deletes anything
# and never touches the network beyond turning OFF exposed services.
#
# Modes (combine freely):
#   --scan        (default) read-only detection + evidence bundle
#   --quarantine  move suspected-malicious LaunchAgents/Daemons to a quarantine
#                 folder and unload them (reversible; originals preserved)
#   --harden      disable remote login / screen sharing / remote mgmt, enable
#                 the application firewall + stealth mode
#   --watch N     stand guard: re-scan connections + persistence every N sec
#                 and log anything new (Ctrl-C to stop)
#
# Examples:
#   sudo ./mac_ir.sh                 # scan only, write evidence bundle
#   sudo ./mac_ir.sh --harden        # scan + lock down exposed services
#   sudo ./mac_ir.sh --quarantine    # scan + neutralize persistence
#   sudo ./mac_ir.sh --watch 30      # live monitor
#
# SAFETY: quarantine MOVES files into ./ir_evidence_*/quarantine (never rm).
# Run a forensic image first if your IR provider still needs one.

set -u

# ---------- setup ----------
TS="$(date +%Y%m%d_%H%M%S)"
OUTDIR="${IR_OUTDIR:-$HOME/Desktop/ir_evidence_$TS}"
LOG="$OUTDIR/report.txt"
mkdir -p "$OUTDIR/quarantine" 2>/dev/null || { echo "cannot create $OUTDIR"; exit 1; }

DO_QUARANTINE=0; DO_HARDEN=0; WATCH=0; WATCH_SEC=30
for a in "$@"; do
  case "$a" in
    --quarantine) DO_QUARANTINE=1 ;;
    --harden)     DO_HARDEN=1 ;;
    --watch)      WATCH=1 ;;
    --scan)       : ;;
    [0-9]*)       WATCH_SEC="$a" ;;
    *) echo "unknown arg: $a"; exit 2 ;;
  esac
done

c()   { command -v "$1" >/dev/null 2>&1; }       # command exists?
hr()  { printf '\n===== %s =====\n' "$1" | tee -a "$LOG"; }
say() { printf '%s\n' "$*" | tee -a "$LOG"; }
flag(){ printf '  [!] %s\n' "$*" | tee -a "$LOG"; }   # suspicious finding

# Known reverse-tunnel / C2 / pivot tooling to hunt for.
TUNNEL_RE='ngrok|cloudflared|frpc|frps|gost|chisel|socat|sshpass|pagekite|localtunnel|tunnel|reverse'
# An "ssh -R" / "-R" reverse forward is the classic SSH tunnel.
SSHREV_RE='ssh.* -R|ssh -R|-R [0-9]'

FINDINGS=0
note_finding(){ FINDINGS=$((FINDINGS+1)); }

# ---------- detection ----------
scan() {
  hr "HOST"
  { c scutil && scutil --get ComputerName; sw_vers 2>/dev/null; date; whoami; } | tee -a "$LOG"

  hr "REMOTE ACCESS SERVICES (should be OFF)"
  if c systemsetup; then
    rl="$(systemsetup -getremotelogin 2>/dev/null)"; say "$rl"
    echo "$rl" | grep -qi 'On' && { flag "SSH Remote Login is ON"; note_finding; }
  fi
  if c launchctl; then
    for s in ssh screensharing RemoteManagement ARDAgent; do
      launchctl list 2>/dev/null | grep -i "$s" | while read -r l; do flag "service active: $l"; done
    done
  fi

  hr "REVERSE TUNNEL / C2 PROCESSES"
  if c ps; then
    ps axo pid,ppid,user,lstart,command 2>/dev/null \
      | grep -iE "$TUNNEL_RE|$SSHREV_RE" | grep -v 'grep' | while read -r l; do
        flag "tunnel-ish process: $l"; done
    ps axo pid,ppid,user,lstart,command 2>/dev/null | grep -iE "$TUNNEL_RE|$SSHREV_RE" | grep -qv grep && note_finding
  fi

  hr "TUNNEL BINARIES ON DISK"
  for b in ngrok cloudflared frpc frps gost chisel socat pagekite; do
    p="$(command -v "$b" 2>/dev/null)" && { flag "installed: $b -> $p"; note_finding; }
  done

  hr "LISTENING SOCKETS + ESTABLISHED CONNECTIONS"
  if c lsof; then
    lsof -nP -i 2>/dev/null | grep -E 'LISTEN|ESTABLISHED' | tee -a "$LOG" >/dev/null
    lsof -nP -i 2>/dev/null | grep 'LISTEN'      | tee "$OUTDIR/listeners.txt"   >/dev/null
    lsof -nP -i 2>/dev/null | grep 'ESTABLISHED' | tee "$OUTDIR/connections.txt" >/dev/null
    say "saved: listeners.txt, connections.txt"
  fi

  hr "PERSISTENCE — LaunchAgents / LaunchDaemons (non-Apple)"
  PLISTS=()
  for d in "$HOME/Library/LaunchAgents" /Library/LaunchAgents /Library/LaunchDaemons; do
    [ -d "$d" ] || continue
    for f in "$d"/*.plist; do
      [ -e "$f" ] || continue
      # Apple's own live in /System/... (SIP-protected) — these dirs are 3rd-party.
      label="$(c defaults && defaults read "$f" Label 2>/dev/null)"
      prog="$(c defaults && { defaults read "$f" Program 2>/dev/null || defaults read "$f" ProgramArguments 2>/dev/null; } )"
      say "PLIST: $f"
      [ -n "$prog" ] && say "       runs: $(printf '%s' "$prog" | tr '\n' ' ')"
      if printf '%s' "$prog $label" | grep -iqE "$TUNNEL_RE|curl|/tmp/|python|/Users/Shared/|base64|/var/tmp/"; then
        flag "SUSPICIOUS persistence: $f"; PLISTS+=("$f"); note_finding
      fi
      cp "$f" "$OUTDIR/" 2>/dev/null
    done
  done

  hr "CRON + PERIODIC"
  { crontab -l 2>/dev/null; sudo crontab -l 2>/dev/null; } | tee -a "$LOG" >/dev/null

  hr "SSH BACKDOOR KEYS / CONFIG"
  if [ -f "$HOME/.ssh/authorized_keys" ]; then
    say "authorized_keys present:"; cat "$HOME/.ssh/authorized_keys" | tee -a "$LOG"
    cp "$HOME/.ssh/authorized_keys" "$OUTDIR/" 2>/dev/null
    flag "review every key above — unknown keys = backdoor"; note_finding
  else
    say "no ~/.ssh/authorized_keys (good)"
  fi
  [ -f "$HOME/.ssh/config" ] && { cp "$HOME/.ssh/config" "$OUTDIR/"; grep -iE 'RemoteForward|ProxyCommand' "$HOME/.ssh/config" 2>/dev/null && { flag "ssh config has forwarding/proxy"; note_finding; }; }

  hr "ACCOUNTS — users + admins"
  if c dscl; then
    dscl . list /Users 2>/dev/null | grep -v '^_' | tee -a "$LOG" >/dev/null
    say "admins: $(dscl . read /Groups/admin GroupMembership 2>/dev/null)"
  fi

  hr "CONFIGURATION PROFILES / MDM"
  if c profiles; then
    profiles list 2>/dev/null | tee -a "$LOG" >/dev/null
    profiles list 2>/dev/null | grep -qi 'attribute' && { flag "configuration profile installed — review (MDM can be persistence)"; note_finding; }
  fi

  hr "LOGIN HISTORY"
  c last && last 2>/dev/null | head -40 | tee -a "$LOG" >/dev/null

  hr "SHELL HISTORY (attacker commands?)"
  for h in "$HOME/.zsh_history" "$HOME/.bash_history"; do
    [ -f "$h" ] && { cp "$h" "$OUTDIR/"; tail -50 "$h" 2>/dev/null | tee -a "$LOG" >/dev/null; }
  done

  # export the active-tunnel view of the unified log (best-effort)
  if c log; then
    log show --last 3d --predicate 'process == "sshd" OR process == "ngrok" OR process == "cloudflared"' --info \
      > "$OUTDIR/unified_log_tunnel.txt" 2>/dev/null && say "saved: unified_log_tunnel.txt"
  fi

  # capture the suspicious-plist list for quarantine mode
  printf '%s\n' "${PLISTS[@]:-}" > "$OUTDIR/.suspect_plists" 2>/dev/null
}

# ---------- quarantine (reversible) ----------
quarantine() {
  hr "QUARANTINE (reversible — files MOVED, never deleted)"
  [ -s "$OUTDIR/.suspect_plists" ] || { say "nothing flagged to quarantine"; return; }
  while IFS= read -r f; do
    [ -n "$f" ] && [ -e "$f" ] || continue
    label="$(c defaults && defaults read "$f" Label 2>/dev/null)"
    [ -n "$label" ] && c launchctl && { launchctl unload "$f" 2>/dev/null; launchctl bootout "system/$label" 2>/dev/null; }
    dest="$OUTDIR/quarantine/$(echo "$f" | tr '/' '_')"
    if mv "$f" "$dest" 2>/dev/null; then
      flag "quarantined: $f  ->  $dest  (unloaded)"
    else
      say "could not move $f (need sudo?)"
    fi
  done < "$OUTDIR/.suspect_plists"
  say "To restore any item: move it back to its original path and 'launchctl load' it."
}

# ---------- harden ----------
harden() {
  hr "HARDEN — closing exposed doors"
  if c systemsetup; then systemsetup -setremotelogin off 2>/dev/null && say "SSH Remote Login -> OFF"; fi
  # Screen Sharing / ARD
  launchctl disable system/com.apple.screensharing 2>/dev/null && say "Screen Sharing -> disabled"
  if [ -x /System/Library/CoreServices/RemoteManagement/ARDAgent.app/Contents/Resources/kickstart ]; then
    /System/Library/CoreServices/RemoteManagement/ARDAgent.app/Contents/Resources/kickstart \
      -deactivate -stop 2>/dev/null && say "Remote Management -> off"
  fi
  # Application firewall + stealth
  FW=/usr/libexec/ApplicationFirewall/socketfilterfw
  if [ -x "$FW" ]; then
    "$FW" --setglobalstate on >/dev/null 2>&1 && say "Application Firewall -> ON"
    "$FW" --setstealthmode on >/dev/null 2>&1 && say "Stealth mode -> ON"
  fi
  say "Reminder: this does NOT remove malware — pair with --quarantine and a clean reinstall."
}

# ---------- watch ----------
watch_loop() {
  hr "WATCH — guarding every ${WATCH_SEC}s (Ctrl-C to stop)"
  prev_conn=""; prev_persist=""
  while true; do
    conn="$(lsof -nP -i 2>/dev/null | grep ESTABLISHED | awk '{print $1,$9}' | sort -u)"
    persist="$(ls -1 "$HOME/Library/LaunchAgents" /Library/LaunchAgents /Library/LaunchDaemons 2>/dev/null | sort -u)"
    if [ -n "$prev_conn" ]; then
      diff <(printf '%s\n' "$prev_conn") <(printf '%s\n' "$conn") | grep '^>' \
        | while read -r _ l; do flag "NEW connection: $l"; done
    fi
    if [ -n "$prev_persist" ]; then
      diff <(printf '%s\n' "$prev_persist") <(printf '%s\n' "$persist") | grep '^>' \
        | while read -r _ l; do flag "NEW persistence file: $l"; done
    fi
    prev_conn="$conn"; prev_persist="$persist"
    sleep "$WATCH_SEC"
  done
}

# ---------- run ----------
say "mac_ir.sh — evidence -> $OUTDIR"
[ "$(id -u)" -eq 0 ] || say "(tip: run with sudo for full visibility)"
scan
[ "$DO_QUARANTINE" -eq 1 ] && quarantine
[ "$DO_HARDEN" -eq 1 ] && harden

hr "SUMMARY"
if [ "$FINDINGS" -gt 0 ]; then
  say "[!] $FINDINGS suspicious item(s) flagged above. Evidence saved to: $OUTDIR"
  say "    Hand $OUTDIR to your IR provider. Re-run with --quarantine to neutralize."
else
  say "No high-confidence findings. Evidence still saved to $OUTDIR for review."
fi

[ "$WATCH" -eq 1 ] && watch_loop
exit 0
