# Provider agent instructions

- Use Go 1.27.4.
- Preserve Terraform Plugin Framework conventions and public resource schemas.
- Run race tests, vet, lint, and build before completing provider changes.
- Add focused tests for client, retry, import, and resource drift behavior.
- Never commit credentials, Terraform state, or `.terraform` directories.
- Secret provider attributes must remain sensitive.
- Use the disposable Minikube smoke environment for live lifecycle tests.
- Pin GitHub Actions and remote pre-commit repositories to full commit SHAs; keep the release tag in a comment.
- Update pre-commit SHAs with `pre-commit autoupdate --freeze` and review the resulting versions.
