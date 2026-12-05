# SSH keys

## PVE, PBS, and jumphost access

PVE and PBS SSH is published on `2222`; the host's own sshd owns `22`. From the
host:

```bash
ssh -p 2222 root@pve1.lab.home.arpa
ssh -p 2222 root@pbs.lab.home.arpa
```

Inside the lab, nodes reach each other directly on port `22`:
`ssh root@pve1.lab.home.arpa`.

The jumphost is the gateway to VMs on `vmbr1`:

```bash
ssh -J jump@jump.lab.home.arpa:2222 root@vm-name.lab.home.arpa
```

`ProxyJump` resolves the VM name on the jumphost and uses the key from the
machine where you run the command.

SSH is enabled by default. The default key file is:

```bash
$HOME/.ssh/authorized_keys
```

Override it in `.env`:

```bash
PROXMOX_AUTHORIZED_KEY=$HOME/.ssh/id_ed25519.pub
# or a repo-local file:
PROXMOX_AUTHORIZED_KEY=./authorized_keys
```

The path may be absolute or relative to the project root. The file may contain
multiple public keys, one per line.

`PROXMOX_AUTHORIZED_KEY` is mounted read-only into PVE and PBS for root SSH
access. The jumphost uses `JUMPHOST_AUTHORIZED_KEY`, which defaults to
`PROXMOX_AUTHORIZED_KEY`, through `PUBLIC_KEY_FILE`. Set it to keep guest access
separate from PVE/PBS root access:

```bash
JUMPHOST_AUTHORIZED_KEY=./jumphost_keys
```

`SSH_AUTHORIZED_KEY` is still accepted as a fallback for older `.env` files.

The repo-local `./authorized_keys` file is ignored by Git. Never put private
keys in the repository.

To disable SSH:

```bash
SSH_ENABLE=N
```

## VM SSH keys

VM keys are separate from `PROXMOX_AUTHORIZED_KEY`. Set them through the VM's
cloud-init `sshkeys`, `qm set <vmid> --sshkeys <file>`, or by adding them to the
guest's `~/.ssh/authorized_keys`.

## Ansible

Keep the Ansible private key outside the repository and reference it from the
Ansible configuration or inventory.

## ProxyJump

`ProxyJump` uses the key from the machine where you run the SSH command. The
jumphost does not need a copy of the PVE or VM private key.

SSHing directly from inside the jumphost requires a private key on the jumphost
or SSH agent forwarding.
