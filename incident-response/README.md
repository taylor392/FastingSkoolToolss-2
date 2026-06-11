# Incident Response — macOS

Defensive tooling for triaging and remediating a compromised Mac
(confirmed tunnel/C2 + account-takeover incident).

## mac_ir.sh

A read-only-by-default triage script that hunts reverse tunnels, C2 tooling,
launchd/cron/SSH persistence, rogue admin accounts and config profiles, then
preserves an evidence bundle for your IR provider.

```bash
sudo ./mac_ir.sh                # scan only; writes ~/Desktop/ir_evidence_<ts>/
sudo ./mac_ir.sh --harden       # also disable remote login / screen sharing,
                                #   enable firewall + stealth mode
sudo ./mac_ir.sh --quarantine   # also MOVE suspect LaunchAgents to quarantine
                                #   and unload them (reversible; never deleted)
sudo ./mac_ir.sh --watch 30     # stand guard: alert on new connections/persistence
```

Safety guarantees:
- Default mode changes nothing — pure detection + evidence capture.
- `--quarantine` MOVES files into the evidence folder; it never `rm`s anything,
  so originals are preserved for forensics and are restorable.
- `--harden` only turns OFF exposed services and turns ON the firewall.
- Run a forensic image first if your IR provider still needs one.

This tooling is purely defensive: detect, preserve, neutralize-on-host, harden.
It does not attack, trace, or interact with the threat actor's infrastructure.
