locals {
  namespace              = "observability"
  seaweedfs_s3_host      = "seaweedfs-oidc-s3-s3.seaweedfs-provider-test.svc.cluster.local:8333"
  seaweedfs_filer_host   = "seaweedfs-provider-test-all-in-one.seaweedfs-provider-test:8888"
  kubernetes_oidc_issuer = "https://kubernetes.default.svc.cluster.local"
  loki_service_account   = "loki-storage"
  loki_role_name         = "loki-storage"
  loki_retention         = "168h"
  bucket_expiration      = 14
}

resource "kubernetes_namespace_v1" "observability" {
  metadata {
    name = local.namespace
  }
}

resource "kubernetes_service_account_v1" "loki" {
  metadata {
    name      = local.loki_service_account
    namespace = kubernetes_namespace_v1.observability.metadata[0].name
  }

  automount_service_account_token = false
}

resource "kubernetes_cluster_role_v1" "oidc_discovery" {
  metadata {
    name = "seaweedfs-oidc-discovery"
  }

  rule {
    non_resource_urls = [
      "/.well-known/openid-configuration",
      "/openid/v1/jwks",
    ]
    verbs = ["get"]
  }
}

resource "kubernetes_cluster_role_binding_v1" "oidc_discovery" {
  metadata {
    name = "seaweedfs-oidc-discovery"
  }

  subject {
    kind      = "Group"
    name      = "system:unauthenticated"
    api_group = "rbac.authorization.k8s.io"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role_v1.oidc_discovery.metadata[0].name
  }
}

resource "seaweedfs_bucket" "loki" {
  bucket = "loki"

  tags = {
    managed_by = "terraform"
    purpose    = "loki-storage"
  }
}

resource "seaweedfs_bucket_encryption" "loki" {
  bucket = seaweedfs_bucket.loki.bucket
  configuration = jsonencode({
    Rules = [{
      ApplyServerSideEncryptionByDefault = {
        SSEAlgorithm = "AES256"
      }
    }]
  })
}

resource "seaweedfs_bucket_lifecycle_configuration" "loki" {
  bucket = seaweedfs_bucket.loki.bucket
  configuration = jsonencode({
    Rules = [{
      ID     = "expire-loki-logs"
      Status = "Enabled"
      Filter = {
        Prefix = "logs/"
      }
      Expiration = {
        Days = local.bucket_expiration
      }
    }]
  })
}

resource "seaweedfs_iam_policy" "loki" {
  name = "LokiLogsPrefixAccess"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "BucketLocation"
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation"]
        Resource = [seaweedfs_bucket.loki.arn]
      },
      {
        Sid      = "ListOnlyLogsPrefix"
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource = [seaweedfs_bucket.loki.arn]
        Condition = {
          StringLike = {
            "s3:prefix" = ["logs/", "logs/*"]
          }
        }
      },
      {
        Sid      = "BucketExistenceCheck"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [seaweedfs_bucket.loki.arn]
      },
      {
        Sid    = "LokiObjectAccess"
        Effect = "Allow"
        Action = [
          "s3:AbortMultipartUpload",
          "s3:DeleteObject",
          "s3:GetObject",
          "s3:ListMultipartUploadParts",
          "s3:PutObject",
        ]
        Resource = ["${seaweedfs_bucket.loki.arn}/logs/*"]
      },
      {
        Sid      = "DeleteStoreProbe"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["${seaweedfs_bucket.loki.arn}/*"]
      },
    ]
  })
}

resource "seaweedfs_iam_oidc_provider" "kubernetes" {
  url         = local.kubernetes_oidc_issuer
  client_ids  = ["sts.amazonaws.com"]
  thumbprints = [var.kubernetes_oidc_thumbprint]

  depends_on = [kubernetes_cluster_role_binding_v1.oidc_discovery]
}

resource "seaweedfs_iam_role" "loki" {
  name = local.loki_role_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = local.kubernetes_oidc_issuer
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "oidc:sub" = "system:serviceaccount:${local.namespace}:${local.loki_service_account}"
        }
      }
    }]
  })

  lifecycle {
    ignore_changes = [
      description,
      max_session_duration,
    ]
  }
}

resource "seaweedfs_iam_role_policy_attachment" "loki" {
  role_name  = seaweedfs_iam_role.loki.name
  policy_arn = seaweedfs_iam_policy.loki.arn
}

resource "helm_release" "seaweedfs_oidc_gateway" {
  name       = "seaweedfs-oidc-s3"
  repository = "https://seaweedfs.github.io/seaweedfs/helm"
  chart      = "seaweedfs"
  version    = "4.51.0"
  namespace  = "seaweedfs-provider-test"

  atomic          = true
  cleanup_on_fail = true
  timeout         = 600
  wait            = true

  values = [yamlencode({
    global = {
      seaweedfs = {
        createClusterRole            = false
        serviceAccountName           = "seaweedfs-oidc-gateway"
        automountServiceAccountToken = false
        extraEnvironmentVars = {
          WEED_CLUSTER_SW_MASTER = "seaweedfs-provider-test-all-in-one.seaweedfs-provider-test:9333"
          WEED_CLUSTER_SW_FILER  = local.seaweedfs_filer_host
        }
      }
    }
    master   = { enabled = false }
    filer    = { enabled = false }
    volume   = { enabled = false }
    allInOne = { enabled = false }
    s3 = {
      enabled              = true
      enableAuth           = true
      existingConfigSecret = "seaweedfs-provider-test-s3-secret"
      logs                 = { type = "emptyDir" }
      extraArgs = [
        "-filer=${local.seaweedfs_filer_host}",
        "-iam.config=/etc/seaweedfs/iam/iam-config.json",
        "-iam.readOnly=false",
      ]
      extraEnvironmentVars = {
        SSL_CERT_DIR = "/etc/ssl/certs:/etc/seaweedfs/oidc-ca"
      }
      extraVolumes      = <<-YAML
        - name: iam-config
          secret:
            secretName: seaweedfs-oidc-iam-config
        - name: oidc-ca
          configMap:
            name: kube-root-ca.crt
            items:
              - key: ca.crt
                path: kubernetes-ca.pem
      YAML
      extraVolumeMounts = <<-YAML
        - name: iam-config
          mountPath: /etc/seaweedfs/iam
          readOnly: true
        - name: oidc-ca
          mountPath: /etc/seaweedfs/oidc-ca
          readOnly: true
      YAML
      resources = {
        requests = {
          cpu    = "50m"
          memory = "128Mi"
        }
        limits = {
          cpu    = "500m"
          memory = "512Mi"
        }
      }
    }
  })]

  depends_on = [
    seaweedfs_iam_oidc_provider.kubernetes,
    seaweedfs_iam_role_policy_attachment.loki,
  ]
}

resource "kubernetes_deployment_v1" "hello_world" {
  metadata {
    name      = "hello-world"
    namespace = kubernetes_namespace_v1.observability.metadata[0].name
    labels = {
      app = "hello-world"
    }
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "hello-world"
      }
    }

    template {
      metadata {
        labels = {
          app = "hello-world"
        }
      }

      spec {
        container {
          name              = "hello-world"
          image             = "busybox:1.37.0"
          image_pull_policy = "IfNotPresent"
          command           = ["/bin/sh", "-ec"]
          args              = ["while true; do echo \"hello-world $(date -u +%FT%TZ)\"; sleep 5; done"]

          security_context {
            allow_privilege_escalation = false
            read_only_root_filesystem  = true
            run_as_non_root            = true
            run_as_user                = 65534

            capabilities {
              drop = ["ALL"]
            }

            seccomp_profile {
              type = "RuntimeDefault"
            }
          }

          resources {
            requests = {
              cpu    = "10m"
              memory = "16Mi"
            }
            limits = {
              cpu    = "50m"
              memory = "32Mi"
            }
          }
        }
      }
    }
  }
}

resource "helm_release" "loki" {
  name       = "loki"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "loki"
  version    = "7.5.0"
  namespace  = kubernetes_namespace_v1.observability.metadata[0].name

  atomic          = true
  cleanup_on_fail = true
  timeout         = 900
  wait            = true

  values = [yamlencode({
    deploymentMode = "SingleBinary"
    gateway        = { enabled = false }
    minio          = { enabled = false }
    chunksCache    = { enabled = false }
    resultsCache   = { enabled = false }
    lokiCanary     = { enabled = false }
    test           = { enabled = false }
    global         = { extraArgs = ["-config.expand-env=true"] }
    loki = {
      auth_enabled = false
      commonConfig = {
        replication_factor = 1
      }
      schemaConfig = {
        configs = [{
          from         = "2024-04-01"
          store        = "tsdb"
          object_store = "s3"
          schema       = "v13"
          index = {
            prefix = "index_"
            period = "24h"
          }
        }]
      }
      limits_config = {
        retention_period = local.loki_retention
      }
      compactor = {
        working_directory               = "/var/loki/compactor"
        retention_enabled               = true
        delete_request_store            = "s3"
        delete_request_store_key_prefix = "logs/"
      }
      storage = {
        type = "s3"
        bucketNames = {
          chunks = seaweedfs_bucket.loki.bucket
          ruler  = seaweedfs_bucket.loki.bucket
        }
        use_thanos_objstore = true
        object_store = {
          type           = "s3"
          storage_prefix = "logs"
          s3 = {
            endpoint           = local.seaweedfs_s3_host
            region             = "us-east-1"
            insecure           = true
            bucket_lookup_type = "path"
          }
        }
      }
    }
    serviceAccount = {
      create                       = false
      name                         = kubernetes_service_account_v1.loki.metadata[0].name
      automountServiceAccountToken = false
    }
    singleBinary = {
      replicas = 1
      extraEnv = [
        { name = "AWS_REGION", value = "us-east-1" },
        { name = "AWS_ROLE_ARN", value = "arn:aws:iam::${split(":", seaweedfs_iam_oidc_provider.kubernetes.arn)[4]}:role/${seaweedfs_iam_role.loki.name}" },
        { name = "AWS_WEB_IDENTITY_TOKEN_FILE", value = "/var/run/secrets/seaweedfs/token" },
        { name = "AWS_ENDPOINT_URL_STS", value = "http://${local.seaweedfs_s3_host}" },
      ]
      extraVolumes = [{
        name = "aws-web-identity-token"
        projected = {
          sources = [{
            serviceAccountToken = {
              audience          = "sts.amazonaws.com"
              expirationSeconds = 3600
              path              = "token"
            }
          }]
        }
      }]
      extraVolumeMounts = [{
        name      = "aws-web-identity-token"
        mountPath = "/var/run/secrets/seaweedfs"
        readOnly  = true
      }]
      persistence = {
        enabled = true
        size    = "1Gi"
      }
    }
    read    = { replicas = 0 }
    write   = { replicas = 0 }
    backend = { replicas = 0 }
  })]

  depends_on = [
    seaweedfs_bucket_encryption.loki,
    seaweedfs_bucket_lifecycle_configuration.loki,
    seaweedfs_iam_role_policy_attachment.loki,
    helm_release.seaweedfs_oidc_gateway,
  ]
}

resource "helm_release" "alloy" {
  name       = "alloy"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "alloy"
  version    = "1.15.0"
  namespace  = kubernetes_namespace_v1.observability.metadata[0].name

  atomic          = true
  cleanup_on_fail = true
  timeout         = 600
  wait            = true

  values = [yamlencode({
    controller = {
      type     = "deployment"
      replicas = 1
    }
    global = {
      podSecurityContext = {
        fsGroup      = 473
        runAsGroup   = 473
        runAsNonRoot = true
        runAsUser    = 473
        seccompProfile = {
          type = "RuntimeDefault"
        }
      }
    }
    alloy = {
      enableReporting = false
      configMap = {
        create  = true
        content = file("${path.module}/alloy.alloy")
      }
      securityContext = {
        allowPrivilegeEscalation = false
        runAsNonRoot             = true
        runAsUser                = 473
        capabilities = {
          drop = ["ALL"]
        }
        seccompProfile = {
          type = "RuntimeDefault"
        }
      }
      resources = {
        requests = {
          cpu    = "20m"
          memory = "128Mi"
        }
        limits = {
          cpu    = "300m"
          memory = "256Mi"
        }
      }
    }
    rbac = {
      create     = true
      namespaces = [local.namespace]
      rules = [{
        apiGroups = [""]
        resources = ["pods", "pods/log"]
        verbs     = ["get", "list", "watch"]
      }]
      clusterRules = []
    }
    serviceAccount = {
      create                       = true
      automountServiceAccountToken = true
    }
  })]

  depends_on = [helm_release.loki, kubernetes_deployment_v1.hello_world]
}
