# Cluster

Cluster creation is enabled by default. To skip it, set:

```bash
CLUSTER_MODE=false
```

Defaults:

```bash
CLUSTER_NAME=lab
PVE_NODES="pve1 pve2 pve3"
```

Run:

```bash
make pve-cluster
```

or let `make up` run the cluster step after `make network`.

The script:

- waits for the PVE API on each node,
- exchanges the nodes' root SSH keys,
- creates the cluster on `pve1` over `vmbr1`,
- joins the remaining `PVE_NODES` over `vmbr1`,
- waits for pmxcfs quorum before joining,
- verifies that every node is a member,
- prints `pvecm status` and `pvecm nodes`.

Re-running is safe: nodes that already have a corosync configuration are
skipped. The script fails if a join does not complete.

Cluster mode matters for shared PVE configuration:

- With a cluster, `/etc/pve/storage.cfg` is shared; PBS storage is added once.
- Without a cluster, each node has its own storage configuration; PBS storage is
  added on every node in `PVE_NODES`.
