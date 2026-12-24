---
title: Observability
description: Metrics, logs and consoles of the cluster.
---

Everything here is off by default.

```hcl
observability = {
  control_plane_metrics = true
  log_endpoints         = ["tcp://10.0.10.5:6051"]
  kubelet_server_certs  = true
  serial_console        = true
}
```

## Control plane metrics

By default, etcd, the scheduler and the controller manager only answer on localhost, so Prometheus can't reach them. `control_plane_metrics` opens them on the node network:

| Component | Port | Protection |
|---|---|---|
| etcd | 2381 | none, only metrics |
| kube-proxy | 10249 | none, only metrics |
| controller manager | 10257 | TLS and a Kubernetes token |
| scheduler | 10259 | TLS and a Kubernetes token |

Turn on a [firewall](../security/#firewalls) as well if others can reach the node network. The rules for these ports are added automatically. Add Prometheus to `metrics_cidrs` if it runs outside of the cluster.

These are the matching values for kube-prometheus-stack:

```yaml
kubeEtcd:
  endpoints: &controlplanes [10.10.100.10, 10.10.100.11, 10.10.100.12]
  service: { port: 2381, targetPort: 2381 }
kubeControllerManager:
  endpoints: *controlplanes
  service: { port: 10257, targetPort: 10257 }
  serviceMonitor: { https: true, insecureSkipVerify: true }
kubeScheduler:
  endpoints: *controlplanes
  service: { port: 10259, targetPort: 10259 }
  serviceMonitor: { https: true, insecureSkipVerify: true }
```

## Logs

Talos has no SSH and no log files to collect. `log_endpoints` sends the logs of the Talos services, such as etcd and the kubelet, and the kernel to a server, one JSON object per line. Logs of your pods are not included.

Service logs have the tags `cluster` and `node`. Kernel logs have no tags, so use the sender's address.

This is a receiver with [Vector](https://vector.dev):

```yaml
sources:
  talos:
    type: socket
    mode: tcp
    address: 0.0.0.0:6051
    decoding: { codec: json }
```

The logs are not encrypted on the way. Keep the receiver in a network you trust.

## Kubelet certificates

By default, kubelets use certificates that nobody signed. metrics-server then only works with `--kubelet-insecure-tls`. With `kubelet_server_certs`, kubelets request a signed certificate instead.

Somebody has to approve these requests. **Install an approver first**, for example [kubelet-serving-cert-approver](https://github.com/alex1989hu/kubelet-serving-cert-approver) or the [Talos cloud controller manager](https://github.com/siderolabs/talos-cloud-controller-manager). Until a request is approved, `kubectl logs` and `kubectl exec` don't work on that node.

```sh
kubectl get csr
```

## Serial console

`serial_console` adds a serial port to the VMs. You can then follow the boot of a node from a shell on the Proxmox node, even when its network is down:

```sh
qm terminal 710
```

Existing VMs need a [cold restart](../operations/#changes-that-need-a-restart) first.

## Health

Every plan checks that the Kubernetes API answers. It waits up to five minutes and then fails with an error. Set `cluster.api_health_check = false` to plan while the API is down.

Other resources can wait for the API with the `talos_health` output:

```hcl
resource "helm_release" "cilium" {
  depends_on = [module.k8s_cluster.talos_health]
  # ...
}
```

The `nodes` and `versions` outputs list every node with its address, VM ID and Proxmox node, for example to generate monitoring targets.
