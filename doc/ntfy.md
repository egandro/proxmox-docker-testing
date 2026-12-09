# ntfy notifications

The `ntfy` service runs [ntfy](https://ntfy.sh) (`binwiederhier/ntfy`) and
receives Proxmox notifications through webhook targets.

## Access

| What | Value |
|---|---|
| Name | `ntfy.lab.home.arpa` |
| Web / API | `https://ntfy.lab.home.arpa` (port `443`, HTTPS only) |
| vmbr1 | `NTFY_VMBR1_IP` (default `172.16.173.17`) |
| Host bind fallback | `NTFY_BIND_IP` (default `127.0.0.8`), port `NTFY_HTTPS_PORT` (default `443`) |

Add the host entry once, next to the others (see [network.md](network.md)):

```text
172.16.173.17 ntfy.lab.home.arpa
```

TLS uses the lab wildcard certificate (`*.lab.home.arpa`) from `make certs`;
`make certs` also restarts `ntfy` to load a renewed certificate. Until the host
trusts the lab CA ([ca.md](ca.md)), browsers warn. ntfy has no authentication
configured; it is a lab service on the isolated `vmbr1` network.

## Topics

| Topic | Sender | Set up by |
|---|---|---|
| `pve` | Proxmox VE (cluster-wide) | `make ntfy` |
| `pbs` | Proxmox Backup Server | `make ntfy` |
| `alertmanager` | Prometheus Alertmanager in the Talos cluster | `make monitoring-notifications` in `talos-test` |
| `grafana` | Grafana alerting in the Talos cluster | `make monitoring-notifications` in `talos-test` |

Topics are created on first use; there is nothing to configure in ntfy itself.

## Proxmox integration

Controlled by a feature flag in `.env`, **enabled by default**:

```bash
NTFY_ENABLE=Y        # N skips the webhook setup
NTFY_TOPIC_PVE=pve   # topic for PVE notifications
NTFY_TOPIC_PBS=pbs   # topic for PBS notifications
```

`make ntfy` (also part of `make up`) configures:

| Where | What |
|---|---|
| PVE (cluster-wide, via `pve1`) | webhook target `ntfy` and matcher `ntfy-all` (all notifications) |
| PBS | webhook target `ntfy` and matcher `ntfy-all` (all notifications) |

The webhook POSTs JSON to `https://ntfy.lab.home.arpa/` with the topic, the
notification title and message, and the severity as a tag. The command is
idempotent; rerun it after changing the topics.

PDM is not configured automatically. Add a webhook target in the PDM UI with
URL `https://ntfy.lab.home.arpa/`, header `Content-Type: application/json`, and
a body such as
`{"topic":"pdm","title":{{ json title }},"message":{{ json message }}}`.

## Test

Send a message straight to a topic (works for any topic, no Proxmox needed):

```bash
curl -s -H 'Title: Hello' -d 'it works' https://ntfy.lab.home.arpa/pve
```

Test each sender end to end:

```bash
# PVE (any node; the target is cluster-wide)
docker exec pve1 pvesh create /cluster/notifications/targets/ntfy/test
# PBS
docker exec pbs proxmox-backup-manager notification target test ntfy
# Grafana-style payload rendered by ntfy's built-in template
curl -s -X POST 'https://ntfy.lab.home.arpa/grafana?template=grafana' \
  -H 'Content-Type: application/json' \
  -d '{"title":"[FIRING:1] Test","message":"hello","status":"firing"}'
```

The Alertmanager and Grafana senders are tested from the `talos-test` project
(`docs/ntfy.md` there).

See what ntfy received, without a client (`since=` accepts `10m`, `all`, ...):

```bash
curl -s 'https://ntfy.lab.home.arpa/pve,pbs,alertmanager,grafana/json?poll=1&since=10m'
```

Watch live: `curl -s https://ntfy.lab.home.arpa/pve,pbs,alertmanager,grafana/json`,
or open `https://ntfy.lab.home.arpa/<topic>` in a browser, or use the ntfy app
with the server set to `https://ntfy.lab.home.arpa`.

## GNOME desktop notifications

Run the ntfy CLI as a user service and forward messages to `notify-send`.

```bash
# Debian/Ubuntu (Debian 12 has no ntfy package); add the official apt repo first
# (https://docs.ntfy.sh/install/). Key fingerprint to verify:
# 55BA 774A 6F5E E674 31E4 B6B7 CFDB 962D 4F1E C4AF
sudo mkdir -p /etc/apt/keyrings
sudo curl -L -o /etc/apt/keyrings/ntfy.gpg https://archive.ntfy.sh/apt/keyring.gpg
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/ntfy.gpg] https://archive.ntfy.sh/apt stable main" \
  | sudo tee /etc/apt/sources.list.d/ntfy.list
sudo apt update
sudo apt install ntfy libnotify-bin
```

Arch Linux (the `ntfy` package is in the official repos; check with
`pacman -Si ntfy`):

```bash
sudo pacman -S ntfy libnotify
```

On either distro the package ships a *server* unit; do not enable that one.
The client unit is `ntfy-client`, used with `systemctl --user` (without sudo).

`~/.config/ntfy/client.yml`:

```yaml
default-host: https://ntfy.lab.home.arpa
subscribe:
  - topic: pve
    command: notify-send -a "Proxmox VE" "$NTFY_TITLE" "$NTFY_MESSAGE"
  - topic: pbs
    command: notify-send -a "Proxmox Backup" "$NTFY_TITLE" "$NTFY_MESSAGE"
  - topic: alertmanager
    command: notify-send -a "Alertmanager" "$NTFY_TITLE" "$NTFY_MESSAGE"
  - topic: grafana
    command: notify-send -a "Grafana" "$NTFY_TITLE" "$NTFY_MESSAGE"
```

```bash
systemctl --user enable --now ntfy-client
```

The host must resolve `ntfy.lab.home.arpa` and trust the lab CA ([ca.md](ca.md)),
otherwise the client fails TLS verification. Use `https://` (not `http://` on a
different port): ntfy is HTTPS-only on `443`.

### Nothing shows up in GNOME

- The client reads `client.yml` **only when it starts**. After every edit:
  `systemctl --user restart ntfy-client`.
- It does not replay missed messages; only messages sent while it runs appear.
  Send a fresh one: `curl -s -H 'Title: Desktop test' -d hi https://ntfy.lab.home.arpa/pve`.
- Check it is running and its log: `systemctl --user status ntfy-client`,
  `journalctl --user -u ntfy-client -n 20`.
- Check `notify-send hello world` shows a popup, and that GNOME's Do Not Disturb
  is off.
- TLS errors in the log: the workstation must trust the lab CA ([ca.md](ca.md)).

## Data

The message cache lives in `./storage/ntfy`; `sudo make clean` removes it.
