output "bucket_name" {
  description = "SeaweedFS bucket used for Loki object storage."
  value       = seaweedfs_bucket.loki.bucket
}

output "loki_query_url" {
  description = "In-cluster Loki query endpoint."
  value       = "http://loki.${local.namespace}.svc.cluster.local:3100"
}

output "loki_object_prefix" {
  description = "Prefix used by Loki inside the storage bucket."
  value       = "logs/"
}
