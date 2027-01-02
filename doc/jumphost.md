# Jump host

The `jumphost` service runs `lscr.io/linuxserver/openssh-server` on the default
Docker network and on `vmbr1`.

- Container/FQDN: `jumphost` / `jump.lab.home.arpa`
- `vmbr1`: `172.16.173.20` (outside the DHCP range)
- SSH: `ssh -p 2222 jump@jump.lab.home.arpa` (`172.16.173.20:2222`; the container
  sshd listens on `2222`)
- User: `JUMPHOST_USER` (default `jump`)
- Container user: `PUID`/`PGID` (default `1000:1000`)
- SSH port: `JUMPHOST_SSH_PORT` (default `2222`)
- vmbr1 address: `JUMPHOST_VMBR1_IP` (default `172.16.173.20`)
- vmbr3 address: `JUMPHOST_VMBR3_IP` (default `172.16.175.20`)
- Config: `./storage/jumphost`
- Authentication: `JUMPHOST_AUTHORIZED_KEY` (default `PROXMOX_AUTHORIZED_KEY`)
  mounted at `/run/ssh-imports/authorized_keys.in` and read through
  `PUBLIC_KEY_FILE`

`jumphost/Dockerfile` is a thin wrapper around the official image. It only
enables `AllowTcpForwarding` so `ProxyJump` works.

Use it to reach VMs on `vmbr1` and `vmbr3` without storing a VM key on the jumphost:

```bash
ssh -J jump@jump.lab.home.arpa:2222 root@vm-name.lab.home.arpa
```

The jumphost resolves lab names through Technitium DNS and reaches the
`172.16.173.0/24` network. PVE, PBS, and PDM are reached directly on port `22` (or
the loopback fallback on `2222`); the jumphost is not their entry point.

SSH from inside the jumphost to another machine requires a private key on the
jumphost or SSH agent forwarding. `ProxyJump` uses the key from the machine
where you run the command. See [ssh.md](ssh.md).
