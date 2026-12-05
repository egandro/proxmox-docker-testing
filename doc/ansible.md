# Ansible API token

Create or refresh the token:

```bash
./scripts/create-token.sh pve1
```

The script creates the `ansible@pve` user if needed, assigns the
`Administrator` role, and creates an API token named `ansible` with
`privsep 0`.

It prints values in this form:

```yaml
api_host: pve1.lab.home.arpa
api_user: ansible@pve
api_token_id: ansible
api_token_secret: ...
```

Rerunning the script removes and recreates the token, so the previous secret
stops working.

- In a cluster, run it on one node; the user and token are cluster-wide.
- Without a cluster, each node has its own user and token.

The generated output does not set `validate_certs`. Set it to `false` only if
the Ansible host does not trust the lab CA.

Optional overrides:

```bash
PVE_USER=ansible@pve TOKEN_ID=ansible ROLE=Administrator \
  ./scripts/create-token.sh pve1
```

## Reaching VMs

There are two ways to reach an internal VM from the host.

**1. Through the PVE node.** A VM attached to a node's `vmbr0` (for example a
VM exclusive to `pve1`) is local to that PVE container. SSH to the node first:

```bash
ssh -p 2222 root@pve1.lab.home.arpa
ssh root@<vm-ip>
```

**2. Through the jumphost.** A VM with an interface on `vmbr1` is reachable
through the jumphost by the name assigned by the `vmbr1` DHCP server, provided
the VM's DHCP client sends a hostname. `vmbr1` is not a gateway; see
[network.md](network.md#dhcp-and-dns).

```bash
ssh -J jump@jump.lab.home.arpa:2222 root@vm-name.lab.home.arpa
```

This avoids root access on `pve1`.

For Ansible:

```yaml
ansible_host: vm-name.lab.home.arpa
ansible_ssh_common_args: "-J jump@jump.lab.home.arpa:2222"
```
