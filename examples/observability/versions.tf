terraform {
  required_version = ">= 1.11.0"

  required_providers {
    seaweedfs = {
      source  = "luiscosta18/seaweedfs"
      version = ">= 0.2.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.17"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.36"
    }
  }
}

provider "seaweedfs" {
  endpoint   = var.seaweedfs_endpoint
  region     = "us-east-1"
  access_key = var.seaweedfs_access_key
  secret_key = var.seaweedfs_secret_key
  insecure   = true
}

provider "kubernetes" {
  config_path    = pathexpand(var.kubeconfig_path)
  config_context = var.kube_context
}

provider "helm" {
  kubernetes {
    config_path    = pathexpand(var.kubeconfig_path)
    config_context = var.kube_context
  }
}
