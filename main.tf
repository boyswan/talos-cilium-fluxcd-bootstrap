terraform {
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = ">= 2.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.0"
    }
  }
}

provider "helm" {
  kubernetes {
    host                   = var.kube_host
    client_certificate     = base64decode(var.kube_client_certificate)
    client_key             = base64decode(var.kube_client_key)
    cluster_ca_certificate = base64decode(var.kube_cluster_ca_certificate)
  }
}

provider "kubernetes" {
  host                   = var.kube_host
  client_certificate     = base64decode(var.kube_client_certificate)
  client_key             = base64decode(var.kube_client_key)
  cluster_ca_certificate = base64decode(var.kube_cluster_ca_certificate)
}

# This module will fail on kube-proxy-free clusters.
#
# The bootstrap Job runs with host_network=true but the kubelet injects
# KUBERNETES_SERVICE_HOST=10.96.0.1 (ClusterIP) which is unroutable
# without kube-proxy or a CNI. The Job times out with:
#
#   dial tcp 10.96.0.1:443: i/o timeout
#
module "flux_operator_bootstrap" {
  source = "controlplaneio-fluxcd/flux-operator-bootstrap/kubernetes"

  revision = 1

  job = {
    host_network = true
    tolerations = [
      {
        key      = "node.kubernetes.io/not-ready"
        operator = "Exists"
        effect   = "NoSchedule"
      },
    ]
  }

  gitops_resources = {
    instance_yaml = file("${path.module}/flux-instance.yaml")
    prerequisites = {
      charts = [
        {
          name       = "cilium"
          repository = "https://helm.cilium.io/"
          namespace  = "kube-system"
          values_yaml = yamlencode({
            kubeProxyReplacement = true
            k8sServiceHost       = "localhost"
            k8sServicePort       = 7445
            cgroup = {
              autoMount = { enabled = false }
              hostRoot  = "/sys/fs/cgroup"
            }
          })
        }
      ]
    }
  }
}
