# Security Policy

## Project scope

This repository is a learning and homelab project. It is not a supported production distribution or a managed service.

Security fixes are applied to the current `main` branch. No older release branches are currently maintained.

## Reporting a vulnerability

Please do not publish credentials, tokens, personal data, private logs, or exploit details in a public issue or pull request.

Use GitHub's private vulnerability reporting or a private repository security advisory when that feature is available. If private reporting is not enabled, contact the repository maintainer privately through their GitHub profile before disclosing technical details publicly.

When reporting, include the affected path or commit, the potential impact, and concise reproduction steps. Redact real credentials and use placeholders in examples.

## Exposed credentials

Treat any real credential found in the repository as compromised:

1. Revoke or rotate it with the service that issued it.
2. Replace it with a secret provided at runtime or through a secret manager.
3. Remove it from the current source tree.
4. Assess whether the Git history must be rewritten. Deleting a file from the latest commit does not remove it from earlier commits.

Do not put live Kubernetes Secret exports, kubeconfigs, database dumps, private keys, or backup archives in this repository.
