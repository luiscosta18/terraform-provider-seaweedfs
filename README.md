# terraform-provider-seaweedfs

Terraform and OpenTofu provider for SeaweedFS S3, IAM, and S3 Tables APIs. The
provider targets SeaweedFS 4.51 API behavior and supports importing every
managed resource; each resource's documentation lists its import identifier.

## Managed resources

- **S3 buckets:** bucket lifecycle and tags, CORS, lifecycle rules, versioning,
  bucket policies, encryption, public access block, ownership controls,
  requester-pays configuration, and SeaweedFS bucket quotas.
- **IAM:** users, access keys, inline user/group policies, groups and
  authoritative group membership, roles and trust policies, managed policies,
  user/group/role policy attachments, OIDC providers, and service accounts.
- **S3 Tables:** table buckets and policies, namespaces, Iceberg tables and
  table policies, resource tags, and bucket/table maintenance configuration.

S3 bucket configuration documents and S3 Tables table metadata are passed as
JSON strings using the SeaweedFS/AWS API field names. IAM and S3 Tables policy
documents are JSON strings as well.

### Lifecycle and secret notes

- Destroying bucket versioning suspends versioning; S3 has no operation to
  remove the versioning configuration. Request-payment destroy resets the
  payer to the bucket owner, and quota destroy disables the quota.
- S3 Tables maintenance configuration has no delete API; destroy disables the
  maintenance type.
- A service-account secret is returned only at creation and is retained in
  Terraform state. `sensitive` masks CLI output but does not encrypt state.
  Use an encrypted, access-controlled state backend and protect state backups.
- SeaweedFS stores one active managed-policy version; policy updates replace
  that document in place.

Object data operations, cluster installation, and irreversible object-lock
configuration are intentionally not modeled as Terraform resources.

## SeaweedFS compatibility

IAM feature availability can vary between SeaweedFS deployments. In particular,
`CreateAccessKey` has returned `ServiceFailure: Internal server error` in some
deployments. Run the integration smoke test against the exact SeaweedFS version
and configuration you intend to use before relying on IAM resources.

## Build

```bash
go mod tidy
go build -o terraform-provider-seaweedfs
```

## Generate Docs

```bash
make docs
```

This runs `tfplugindocs` via `go generate` and updates files under `docs/`.

## Use locally with Terraform

Create `~/.terraformrc`:

```hcl
provider_installation {
  dev_overrides {
    "luiscosta18/seaweedfs" = "/absolute/path/to/terraform-provider-seaweedfs"
  }
  direct {}
}
```

Then in your Terraform config:

```hcl
terraform {
  required_providers {
    seaweedfs = {
      source = "luiscosta18/seaweedfs"
    }
  }
}

provider "seaweedfs" {
  endpoint   = "https://s3.example.com"
  region     = "us-east-1"
  access_key = var.admin_access_key
  secret_key = var.admin_secret_key
}

resource "seaweedfs_iam_user" "example" {
  name = "example-user"
}
```

`endpoint`, `access_key`, and `secret_key` may alternatively be supplied by
`SEAWEEDFS_ENDPOINT`, `SEAWEEDFS_ACCESS_KEY`, and `SEAWEEDFS_SECRET_KEY`.
`SEAWEEDFS_REGION` defaults to `us-east-1`; `SEAWEEDFS_INSECURE` accepts
`true`/`false` and defaults to `false`. Explicit provider configuration takes
precedence over environment variables.

## CI and Release

- CI workflow: `.github/workflows/ci.yml`
- Release workflow: `.github/workflows/release.yml`
- GoReleaser config: `.goreleaser.yml`
- Install the pre-commit and Conventional Commit hooks with `make hooks`
  (requires the `pre-commit` CLI).
- Configure commit signing with your existing GPG secret key:

  ```sh
  git config --global commit.gpgsign true
  git config --global user.signingkey <GPG-key-fingerprint>
  ```

### Required GitHub Secrets for Release

- `GPG_PRIVATE_KEY`: ASCII-armored private key used to sign checksum files.
- `GPG_PASSPHRASE`: Passphrase for that key.
- `GITHUB_TOKEN` is provided automatically by GitHub Actions.

### Release

This repository publishes `registry.terraform.io/luiscosta18/seaweedfs`;
releases are owned by `luiscosta18/terraform-provider-seaweedfs`. Releases use
SemVer tags (`vMAJOR.MINOR.PATCH`) after the changelog and release changes are
reviewed and merged.

The release workflow will build archives and publish a GitHub release with checksums and signatures.

## Publish To Terraform Registry

1. Keep repo public and named `terraform-provider-seaweedfs`.
2. Ensure your provider address matches your namespace:
  `registry.terraform.io/luiscosta18/seaweedfs`.
3. Push a semver tag (`v0.1.0`, `v0.1.1`, ...), which triggers the release workflow.
4. In Terraform Registry, publish/add the provider and link the GitHub repo `luiscosta18/terraform-provider-seaweedfs`.
5. In Terraform Registry namespace settings, add your public GPG key.
6. After ingestion, users can install with:

```hcl
terraform {
  required_providers {
    seaweedfs = {
      source  = "luiscosta18/seaweedfs"
      version = ">= 0.1.0"
    }
  }
}
```

## Local SeaweedFS integration smoke test

The smoke fixture exercises bucket/tagging, core IAM, S3 Tables, and table
maintenance create/read behavior with OpenTofu against SeaweedFS 4.51:

```sh
make test-race
tofu fmt -check -recursive
./scripts/minikube-smoke.sh
```

The script requires the existing `seaweedfs-kvm-smoke` Minikube profile (or a
profile selected with `MINIKUBE_PROFILE`). It creates the namespace and Helm
resources if needed, but does not delete the cluster, release, or Terraform
resources. It applies the example automatically; use only a disposable test
cluster and review the local example state before any manual cleanup.
