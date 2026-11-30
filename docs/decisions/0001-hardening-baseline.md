# 0001: Hardening baseline

Status: accepted (PR 2)

## Context

A new server on a public IP gets SSH brute-force attempts within minutes.
Cloud images ship with reasonable defaults (password login off), but those
defaults differ between images and providers, so we can't rely on them.

## Decision

Every host gets the same baseline from the `base` and `hardening` roles:

- **SSH:** keys only, no root login, `AllowUsers` whitelist, `MaxAuthTries 3`,
  no X11 or agent forwarding. Written as a drop-in
  (`/etc/ssh/sshd_config.d/10-hardening.conf`) so package updates never
  conflict with it. The file is checked with `sshd -t` before it is put in
  place, so a typo can't lock us out.
- **Firewall (ufw):** deny all inbound, allow outbound. Port 22 is opened
  before the firewall is turned on. Only the `app` group opens 80/443.
- **fail2ban:** `sshd` jail, 5 failures in 10 minutes = 1 hour ban.
- **Updates:** `unattended-upgrades` installs security updates daily and
  **never reboots on its own**.
- **Base:** UTC clock with NTP, 1 GB swap with low swappiness.

## Alternatives we rejected

- **Moving SSH off port 22.** Cuts log noise but adds no security when login
  is key-only, and it makes every tool and runbook more awkward.
- **`ufw limit` on port 22.** Rate limiting at the firewall also throttles
  Ansible, which opens many connections. fail2ban covers brute force.
- **Automatic reboots.** A reboot can take the app down at a bad time. The
  monitoring step (PR 5) will alert when `/var/run/reboot-required` exists;
  a person picks the time.
- **Blocking TCP forwarding.** We keep `ssh -L` tunnels for reaching internal
  dashboards (Grafana) without opening more ports.

## Lab vs production

- The lab inventory also allows the `ubuntu` user, because `multipass shell`
  logs in as `ubuntu` and is our way back in if SSH breaks. On a real VPS the
  provider's web console plays that role, and only `deploy` is allowed.
- For production we'd go further: one key per person, SSH reachable only
  over a VPN such as Tailscale (port 22 closed to the internet at the
  provider firewall), and personal accounts for humans with `deploy` kept for
  automation.
