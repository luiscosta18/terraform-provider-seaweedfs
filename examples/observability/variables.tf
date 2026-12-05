variable "seaweedfs_endpoint" {
  description = "Host-reachable SeaweedFS S3 endpoint, normally provided by kubectl port-forward."
  type        = string
  default     = "http://127.0.0.1:18333"
}

variable "seaweedfs_access_key" {
  description = "SeaweedFS administrator access key used only by Terraform."
  type        = string
  sensitive   = true
}

variable "seaweedfs_secret_key" {
  description = "SeaweedFS administrator secret key used only by Terraform."
  type        = string
  sensitive   = true
}

variable "kubernetes_oidc_thumbprint" {
  description = "SHA-1 thumbprint of the Kubernetes OIDC issuer CA certificate."
  type        = string
  default     = "7f41f73da611a1c0f149e06a512ba98f4b342115"

  validation {
    condition     = can(regex("^[A-Fa-f0-9]{40}$", var.kubernetes_oidc_thumbprint))
    error_message = "The Kubernetes OIDC thumbprint must be exactly 40 hexadecimal characters."
  }
}

variable "kubeconfig_path" {
  description = "Path to the kubeconfig used by the Kubernetes and Helm providers."
  type        = string
  default     = "~/.kube/config"
}

variable "kube_context" {
  description = "Kubernetes context for the target Minikube cluster."
  type        = string
  default     = "seaweedfs-podman-smoke"
}
