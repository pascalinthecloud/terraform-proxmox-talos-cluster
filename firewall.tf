# One rule set for both firewalls: the Talos ingress firewall on the nodes and
# the Proxmox firewall outside of them. Everything else is dropped.
locals {
  # The virtual IP is included because the node that holds it may use it as source address.
  controlplane_cidrs = [for ip in compact(concat(local.controlplane_ips, [local.ha_vip])) : "${ip}/32"]
  node_cidrs         = concat(local.controlplane_cidrs, [for ip in local.worker_ips : "${ip}/32"])
  cluster_cidrs      = concat(local.node_cidrs, var.security.firewall.pod_cidrs)

  firewall_rules = [
    for rule in concat(
      [
        { name = "talos-api", protocol = "tcp", ports = ["50000"], role = "all", cidrs = concat(var.security.firewall.admin_cidrs, local.cluster_cidrs) },
        { name = "talos-trustd", protocol = "tcp", ports = ["50001"], role = "controlplane", cidrs = local.node_cidrs },
        { name = "kubernetes-api", protocol = "tcp", ports = ["6443"], role = "controlplane", cidrs = concat(var.security.firewall.admin_cidrs, local.cluster_cidrs) },
        { name = "etcd", protocol = "tcp", ports = ["2379-2380"], role = "controlplane", cidrs = local.controlplane_cidrs },
        { name = "kubelet", protocol = "tcp", ports = ["10250"], role = "all", cidrs = local.cluster_cidrs },
        { name = "cni-tcp", protocol = "tcp", ports = var.security.firewall.cni_ports.tcp, role = "all", cidrs = local.node_cidrs },
        { name = "cni-udp", protocol = "udp", ports = var.security.firewall.cni_ports.udp, role = "all", cidrs = local.node_cidrs },
      ],
      var.observability.control_plane_metrics ? [
        { name = "metrics-controlplane", protocol = "tcp", ports = ["2381", "10257", "10259"], role = "controlplane", cidrs = concat(var.observability.metrics_cidrs, local.cluster_cidrs) },
        { name = "metrics-kube-proxy", protocol = "tcp", ports = ["10249"], role = "all", cidrs = concat(var.observability.metrics_cidrs, local.cluster_cidrs) },
      ] : [],
      [for rule in var.security.firewall.extra_rules : merge(rule, { name = "extra-${rule.name}" })],
    ) : merge(rule, { cidrs = distinct(rule.cidrs) }) if length(rule.ports) > 0
  ]

  role_firewall_rules = {
    for role in ["controlplane", "worker"] : role => [for rule in local.firewall_rules : rule if contains(["all", role], rule.role)]
  }

  talos_firewall_patches = {
    for role, rules in local.role_firewall_rules : role => var.security.firewall.talos ? concat(
      [yamlencode({
        apiVersion = "v1alpha1"
        kind       = "NetworkDefaultActionConfig"
        ingress    = "block"
      })],
      [for rule in rules : yamlencode({
        apiVersion = "v1alpha1"
        kind       = "NetworkRuleConfig"
        name       = rule.name
        portSelector = {
          # Single ports are numbers in the Talos config format, ranges are strings.
          ports    = [for port in rule.ports : try(tonumber(port), port)]
          protocol = rule.protocol
        }
        ingress = [for cidr in rule.cidrs : { subnet = cidr }]
      })]
    ) : []
  }

  proxmox_firewall_rules = {
    for role, rules in local.role_firewall_rules : role => var.security.firewall.proxmox ? concat(
      [{ comment = "ping", proto = "icmp", dport = null, source = null }],
      # CNIs without encapsulation send pod traffic between nodes as is.
      [{ comment = "pod-network", proto = null, dport = null, source = join(",", var.security.firewall.pod_cidrs) }],
      flatten([
        for rule in rules : [
          # Proxmox limits the length of the source field, so long lists become several rules.
          for cidrs in chunklist(rule.cidrs, 20) : {
            comment = rule.name
            proto   = rule.protocol
            dport   = join(",", [for port in rule.ports : replace(port, "-", ":")])
            source  = join(",", cidrs)
          }
        ]
      ])
    ) : []
  }
}
