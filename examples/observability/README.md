# Loki on SeaweedFS

This local Minikube example uses Terraform to create the `loki` S3 bucket, AES-256 bucket-default encryption, a 14-day lifecycle rule scoped to `logs/`, and a least-privilege SeaweedFS IAM role. Loki uses a projected Kubernetes service-account token and STS web-identity exchange for short-lived S3 credentials; no static workload access key is stored in a Kubernetes Secret. The stack also deploys Alloy and a small log-producing app.

Loki uses TSDB/v13 with a 24-hour index period and 7-day compactor retention. The S3 lifecycle expiry is 14 days so it does not race Loki's retention sweeper. Chunks, indexes, and compactor delete requests are stored in `loki/logs/`.

The demo uses SeaweedFS SSE-S3 (`AES256`). An `age` identity is not a KMS service or an S3-compatible SSE-C AES key. SeaweedFS KMS would need separate server-side KMS configuration; this example deliberately does not restart or reconfigure the existing SeaweedFS cluster. Terraform grants unauthenticated Kubernetes API access only to the OIDC discovery document and public signing keys so SeaweedFS can validate projected tokens. Keep the API server on a trusted network. The previous static service-account credential was rejected by SeaweedFS S3 and is removed by this configuration.

The `loki` bucket is dedicated to this stack. Loki's S3 client performs a bucket-existence check that has no prefix condition, so the role can list keys in this bucket; object read/write/delete permissions remain restricted to `logs/*`.

## Apply

Prerequisites: Terraform ≥ 1.17.0, a filesystem mirror for `luiscosta18/seaweedfs` v0.2.0 at `/tmp/seaweedfs-provider-test/terraformrc` (see below), Helm/Kubernetes provider access to the `seaweedfs-podman-smoke` context, and the existing SeaweedFS S3 Secret in namespace `seaweedfs-provider-test`. The default Kubernetes OIDC CA thumbprint is for this Minikube profile; recalculate it if the cluster is recreated:

```sh
kubectl -n observability get configmap kube-root-ca.crt \
  -o jsonpath='{.data.ca\.crt}' |
  openssl x509 -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :
```

Set the resulting value in `TF_VAR_kubernetes_oidc_thumbprint` when using a different cluster.

The provider is not yet published to the Terraform registry. Set up a filesystem mirror from the GitHub release before running `terraform init`:

```sh
mkdir -p /tmp/seaweedfs-provider-test/mirror/registry.terraform.io/luiscosta18/seaweedfs/0.2.0

curl -fsSL \
  https://github.com/luiscosta18/terraform-provider-seaweedfs/releases/download/v0.2.0/terraform-provider-seaweedfs_0.2.0_linux_amd64.zip \
  -o /tmp/seaweedfs-provider-test/mirror/registry.terraform.io/luiscosta18/seaweedfs/0.2.0/linux_amd64.zip

cat > /tmp/seaweedfs-provider-test/terraformrc <<'EOF'
provider_installation {
  filesystem_mirror {
    path    = "/tmp/seaweedfs-provider-test/mirror"
    include = ["registry.terraform.io/luiscosta18/seaweedfs"]
  }
  direct {
    exclude = ["registry.terraform.io/luiscosta18/seaweedfs"]
  }
}
EOF
```

In one terminal, forward the SeaweedFS S3 service to the host:

```sh
kubectl -n seaweedfs-provider-test port-forward \
  svc/seaweedfs-provider-test-all-in-one 18333:8333
```

The dedicated OIDC gateway must share IAM roles and OIDC providers through the filer. Create its config Secret from the existing config without exposing the signing key or putting it in Terraform state:

```sh
kubectl -n seaweedfs-provider-test get secret seaweedfs-iam-config \
  -o jsonpath='{.data.iam-config\.json}' |
  base64 --decode |
  python3 -c 'import json,sys; c=json.load(sys.stdin); c["roleStore"]["storeType"]="filer"; c["oidcProviderStore"]["storeType"]="filer"; json.dump(c,sys.stdout,separators=(",",":"))' |
  kubectl -n seaweedfs-provider-test create secret generic seaweedfs-oidc-iam-config \
    --from-file=iam-config.json=/dev/stdin --dry-run=client -o yaml |
  kubectl apply -f -
```

In another terminal, pass admin credentials to Terraform via environment variables without printing them:

```sh
export TF_CLI_CONFIG_FILE=/tmp/seaweedfs-provider-test/terraformrc
export TF_VAR_seaweedfs_access_key="$(kubectl -n seaweedfs-provider-test get secret seaweedfs-provider-test-s3-secret -o jsonpath='{.data.admin_access_key_id}' | base64 --decode)"
export TF_VAR_seaweedfs_secret_key="$(kubectl -n seaweedfs-provider-test get secret seaweedfs-provider-test-s3-secret -o jsonpath='{.data.admin_secret_access_key}' | base64 --decode)"

terraform init
terraform fmt -check
terraform validate
terraform plan -out=/tmp/observability.tfplan
terraform show /tmp/observability.tfplan
terraform apply /tmp/observability.tfplan
```

The first apply updates the dedicated gateway while Terraform still talks to the existing all-in-one gateway. Once it is ready, forward the dedicated gateway and apply again so Terraform creates the OIDC provider and role in the shared filer-backed stores:

```sh
kubectl -n seaweedfs-provider-test port-forward \
  svc/seaweedfs-oidc-s3-s3 18334:8333
export TF_VAR_seaweedfs_endpoint=http://127.0.0.1:18334
terraform plan -out=/tmp/observability-iam.tfplan
terraform show /tmp/observability-iam.tfplan
terraform apply /tmp/observability-iam.tfplan
```

Terraform state and local state backups can contain sensitive attributes; restrict access and do not commit them.

## Verify

```sh
kubectl -n observability logs deploy/hello-world
kubectl -n observability get pods
kubectl -n observability logs deploy/alloy
```

Query Loki at `http://localhost:3100` after port-forwarding its service. A stream selector for `{app="hello-world"}` should return the generated lines. Then list objects in the `loki` bucket and confirm keys begin with `logs/`.

The cluster-internal SeaweedFS endpoint uses HTTP for this local demo. Use TLS and external secret/state management before adapting this configuration for production.
