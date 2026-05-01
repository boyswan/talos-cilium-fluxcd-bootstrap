# flux-operator-bootstrap: CNI prerequisite fails on kube-proxy-free clusters

## Summary

The `controlplaneio-fluxcd/flux-operator-bootstrap/kubernetes` module cannot install a CNI (e.g. Cilium) as a prerequisite on clusters where kube-proxy is disabled — the bootstrap Job cannot reach the Kubernetes API.

## Environment

- Talos Linux with `cluster.proxy.disabled: true`
- Cilium CNI with `kubeProxyReplacement: true`
- Module version: latest (chart v0.5.0)

## The Problem

The bootstrap Job runs with `host_network = true` (required — no CNI exists yet). The kubelet automatically injects `KUBERNETES_SERVICE_HOST=10.96.0.1` (the ClusterIP) into every pod. Without kube-proxy or a CNI, the ClusterIP is completely unroutable. The Job's internal kubectl/helm commands fail with:

```
Error: kubernetes cluster unreachable: Get "https://10.96.0.1:443/version": dial tcp 10.96.0.1:443: i/o timeout
```

On the host network, the API server IS reachable at `localhost:6443`, but there is no way to override `KUBERNETES_SERVICE_HOST` on the Job pod.

This is a chicken-and-egg problem: Cilium is the thing being bootstrapped, so it can't provide ClusterIP routing yet. On clusters with kube-proxy this works fine because kube-proxy provides the iptables rules for the ClusterIP independently of the CNI.

## Additional Issues

### Tolerations

A NotReady node (no CNI) has a `node.kubernetes.io/not-ready:NoSchedule` taint. The Job needs a toleration to schedule. The `job.tolerations` field already exists in the module, so this is solvable today:

```hcl
job = {
  host_network = true
  tolerations = [
    { key = "node.kubernetes.io/not-ready", operator = "Exists", effect = "NoSchedule" },
  ]
}
```

### PodSecurity

Talos enforces PodSecurity `baseline` by default, which rejects `hostNetwork: true`. The `flux-operator-bootstrap` namespace needs to be exempted via a Talos machine config patch on `cluster.apiServer.admissionControl`.

## Relation to #53

Issue #53 proposes `common_metadata.{annotations|labels}` for the bootstrap namespace and Job. This would help with the PodSecurity issue (labelling the namespace as `pod-security.kubernetes.io/enforce=privileged`), but does not address the core problem — the Job still cannot reach the API server because `KUBERNETES_SERVICE_HOST` points to an unroutable ClusterIP. There is no label or annotation that can fix this.

## Workaround

The only current workaround is a custom bootstrap image that wraps the entrypoint to override `KUBERNETES_SERVICE_HOST`. This is fragile as it must be rebuilt on every module version bump. The `job.image.repository` field allows pointing to a custom image.

## Proposed Fix

Add a `job.env` field to allow setting extra environment variables on the bootstrap Job:

```hcl
job = {
  host_network = true
  tolerations  = [...]
  env = {
    KUBERNETES_SERVICE_HOST = "localhost"
    KUBERNETES_SERVICE_PORT = "6443"
  }
}
```

This is the minimal change needed. It's general-purpose (not specific to this use case) and consistent with how other Kubernetes tooling handles API server overrides.

## Affected Configurations

This affects any cluster where kube-proxy is not running during bootstrap:

- Talos Linux (`cluster.proxy.disabled: true`)
- Cilium with `kubeProxyReplacement: true`
- Calico in eBPF mode
- Any distribution that disables kube-proxy in favour of CNI-based service routing

## Reproduction

This directory contains a minimal Terraform configuration to reproduce the issue.

### Prerequisites

A single-node Talos cluster with kube-proxy disabled and no CNI. Create one with:

```bash
# Generate configs with the included patch
talosctl gen config test-cluster https://<node-ip>:6443 \
  --config-patch @talos-patch.yaml

# Apply to a node (VM, bare metal, cloud instance)
talosctl apply-config --insecure -n <node-ip> --file controlplane.yaml

# Bootstrap etcd
talosctl bootstrap -n <node-ip>

# Get kubeconfig
talosctl kubeconfig -n <node-ip>
```

The `talos-patch.yaml` configures:
- `cluster.network.cni.name: none` (no CNI — Cilium will be the prerequisite)
- `cluster.proxy.disabled: true` (no kube-proxy — Cilium replaces it)
- PodSecurity exemption for `flux-operator-bootstrap` namespace

### Reproduce

```bash
# Export credentials from talosctl kubeconfig output
export TF_VAR_kube_host="https://<node-ip>:6443"
export TF_VAR_kube_client_certificate="<base64>"
export TF_VAR_kube_client_key="<base64>"
export TF_VAR_kube_cluster_ca_certificate="<base64>"

terraform init
terraform apply
```

### Expected Result

The bootstrap Job installs Cilium, then Flux Operator.

### Actual Result

The Job schedules (tolerations work) but hangs, then the Helm release times out. Job logs show:

```
Install chart cilium
Error: kubernetes cluster unreachable: Get "https://10.96.0.1:443/version": dial tcp 10.96.0.1:443: i/o timeout
```

The Job is on the host network and can reach `localhost:6443`, but kubectl/helm use the injected `KUBERNETES_SERVICE_HOST=10.96.0.1` which has no iptables rules without kube-proxy.

### Files

| File | Description |
|------|-------------|
| `main.tf` | Minimal bootstrap module config with Cilium as prerequisite |
| `variables.tf` | Kubernetes connection variables |
| `flux-instance.yaml` | Minimal FluxInstance manifest |
| `talos-patch.yaml` | Talos machine config patch (no CNI, no kube-proxy) |

## References

- [flux-operator-bootstrap module](https://github.com/controlplaneio-fluxcd/terraform-kubernetes-flux-operator-bootstrap)
- [Blog post: Bootstrapping Flux with Terraform](https://fluxcd.io/blog/2026/04/terraform-flux-operator-bootstrap/)
- [Talos PodSecurity docs](https://www.talos.dev/v1.10/kubernetes-guides/configuration/pod-security/)
