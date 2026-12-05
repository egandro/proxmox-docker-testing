# Jump host

The `jumphost` service runs `lscr.io/linuxserver/openssh-server` on the default
Docker network and on `vmbr1`.

- Container/FQDN: `jumphost` / `jump.lab.home.arpa`
- `vmbr1`: `10.50.0.20` (outside the DHCP range)
- SSH from the host: `ssh -p 10522 jump@127.0.0.1`
- User: `JUMPHOST_USER` (default `jump`)
- SSH port: `JUMPHOST_SSH_PORT` (default `10522`)
- vmbr1 address: `JUMPHOST_VMBR1_IP` (default `10.50.0.20`)
- Config: `./storage/jumphost`
- Authentication: `SSH_AUTHORIZED_KEY` mounted at
  `/run/ssh-imports/authorized_keys.in` and read through `PUBLIC_KEY_FILE`

`jumphost/Dockerfile` is a thin wrapper around the official image. It only
enables `AllowTcpForwarding` so `ProxyJump` works.

Use it from the host without storing a PVE key on the jumphost:

```bash
ssh -J jump@127.0.0.1:10522 root@10.50.0.11
```

The jumphost can resolve the PVE FQDNs and reach the `10.50.0.0/24` network.

SSH from inside the jumphost to another machine requires a private key on the
jumphost or SSH agent forwarding. `ProxyJump` uses the key from the machine
where you run the command. See [ssh.md](ssh.md).
