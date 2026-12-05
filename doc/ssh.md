# SSH keys

## PVE, PBS, and jumphost access

SSH is enabled by default. The default key file is:

```bash
$HOME/.ssh/authorized_keys
```

Override it in `.env`:

```bash
SSH_AUTHORIZED_KEY=$HOME/.ssh/id_ed25519.pub
# or a repo-local file:
SSH_AUTHORIZED_KEY=./authorized_keys
```

The path may be absolute or relative to the project root. The file may contain
multiple public keys, one per line.

The same file is mounted read-only into PVE, PBS, and the jumphost:

- PVE/PBS use it for root SSH access.
- The jumphost uses it through `PUBLIC_KEY_FILE`.

The repo-local `./authorized_keys` file is ignored by Git. Never put private
keys in the repository.

To disable SSH:

```bash
SSH_ENABLE=N
```

## VM SSH keys

VM keys are separate from `SSH_AUTHORIZED_KEY`. Set them through the VM's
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
