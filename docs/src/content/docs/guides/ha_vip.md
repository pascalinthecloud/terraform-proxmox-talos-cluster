---
title: High availability
description: Several controlplanes behind one virtual IP.
---

With more than one controlplane, the Kubernetes API gets a virtual IP. One controlplane holds it at a time. If that node fails, another one takes over, and `kubectl` and the workers keep using the same address.

```hcl
controlplane = {
  count = 3
  # ...
  overrides = {
    "controlplane-2" = { node = "pve02" }
    "controlplane-3" = { node = "pve03" }
  }
}
```

## How many controlplanes?

etcd needs a majority of its members to work:

| Controlplanes | May fail |
|---|---|
| 1 | 0 |
| 3 | 1 |
| 5 | 2 |

Two or four controlplanes don't survive more failures than one or three. The module accepts them, so that you can scale in steps, but shows a warning.

Put the controlplanes on different Proxmox nodes. On a single one, they all fail together.

## Choose the address

By default, the virtual IP is the last address before the workers, `10.10.100.19` in the [example](../setup/#addresses-and-vm-ids). Set your own with `cluster.ha_vip`:

```hcl
cluster = {
  # ...
  ha_vip = "10.10.100.9"
}
```

The address must be unused and in the same network as the controlplanes, because it moves between them with ARP. `cluster.ha_vip_interface` is the network interface of the nodes. `eth0` is right unless you changed the kernel arguments.

## Good to know

- The nodes elect the holder of the virtual IP through etcd. When etcd has lost its majority, the address is gone too. Use the address of a node for `talosctl`, which is what the `talosconfig` output does.
- Going from one controlplane to several changes the API address from the first node to the virtual IP. Fetch a new kubeconfig afterwards.

The outputs `cluster_endpoint`, `ha_vip` and `ha_vip_enabled` tell you what is used.
