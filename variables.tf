variable "kube_host" {
  description = "Kubernetes API server URL (e.g. https://<node-ip>:6443)"
  type        = string
}

variable "kube_client_certificate" {
  description = "Base64-encoded client certificate"
  type        = string
}

variable "kube_client_key" {
  description = "Base64-encoded client key"
  type        = string
  sensitive   = true
}

variable "kube_cluster_ca_certificate" {
  description = "Base64-encoded cluster CA certificate"
  type        = string
}
