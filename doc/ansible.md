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
