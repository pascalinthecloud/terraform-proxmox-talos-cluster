# terraform-proxmox-talos-cluster

A Terraform module that runs a Kubernetes cluster on Proxmox VE with Talos Linux. It downloads the Talos image, creates the VMs, configures and bootstraps the cluster, and upgrades Talos and Kubernetes later on.

- **Upgrades:** raise a version and run [one script](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/upgrade_talos/). It drains and upgrades one node at a time and stops at the first problem.
- **Security:** no SSH access to Proxmox needed. SecureBoot with a virtual TPM, disk encryption and firewalls are [one setting each](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/security/).
- **Observability:** [metrics of the control plane, log shipping and a serial console](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/observability/).

Start with the [documentation](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/setup/). If you use version 1 of this module, read the [migration guide](https://pascalinthecloud.github.io/terraform-proxmox-talos-cluster/guides/migrate_v2/) before you update.

Feel free to contact me, open an issue, or contribute to the project. Your feedback and contributions are always welcome! 🤓
