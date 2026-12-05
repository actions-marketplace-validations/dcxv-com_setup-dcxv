# Setup DCXV CLI

Install [`dcxv`](https://github.com/dcxv-com/dcxv-cli), the command-line client for [DCXV](https://dcxv.com) cloud and dedicated servers, in a GitHub Actions job. Then your workflow can set rDNS, run power actions, reinstall an OS or read server details right after a deploy.

The action downloads the `dcxv` binary for the runner from the [dcxv-cli releases](https://github.com/dcxv-com/dcxv-cli/releases), checks it against the release's `SHA256SUMS`, and puts it on `PATH`. It is a composite action written in bash: nothing to build, no Node dependencies.

Runners: Linux x64 and ARM64, macOS Apple Silicon and Intel, Windows x64. GitHub-hosted and self-hosted runners both work. A self-hosted runner needs `bash`, `curl`, `mktemp`, `tr` and `sha256sum` or `shasum` (Windows: Git Bash), and a glibc-based Linux.

## Usage

```yaml
steps:
  - uses: dcxv-com/setup-dcxv@v1
    with:
      token: ${{ secrets.DCXV_TOKEN }}
  - run: dcxv orders
```

Pin a CLI version:

```yaml
  - uses: dcxv-com/setup-dcxv@v1
    with:
      version: 0.15.0
```

Without `token` the action only installs `dcxv`. You can still set `DCXV_TOKEN` yourself, per step:

```yaml
  - uses: dcxv-com/setup-dcxv@v1
  - run: dcxv get 2481
    env:
      DCXV_TOKEN: ${{ secrets.DCXV_TOKEN }}
```

## Inputs

| Name | Default | Description |
|---|---|---|
| `version` | `latest` | `latest`, or a release version such as `0.15.0` or `v0.15.0`. Anything else fails the step |
| `token` | none | A DCXV API token. When set, the action masks it in the log and exports `DCXV_TOKEN` to the following steps of the job. Always pass a secret, never a literal |

## Outputs

| Name | Description |
|---|---|
| `version` | The installed version, for example `0.15.0` (also when you asked for `latest`) |
| `path` | Full path of the installed binary (`dcxv`, or `dcxv.exe` on Windows) |

## Getting a token

1. Open <https://dcxv.com/my/api> and create an API key.
2. Choose the fewest scopes the workflow needs:

   | Scope | Allows |
   |---|---|
   | `read` | Listing servers and reading their details. A key without `write` gets no passwords, IPMI logins or kubeconfigs |
   | `write` | Power, reinstall, rDNS (PTR), hostname, ISO, lock and other changes that do not spend money. It can also delete a server (`dcxv rm`) |
   | `billing` | Payments, and with `write`, anything that spends your balance: orders, renewals, upgrades, paid snapshots and backups |

   The example below needs `read` and `write`. Leave `billing` off unless the workflow orders or renews servers.
3. A key can be limited to a list of IP addresses. GitHub-hosted runners have no fixed IP, so a key with an IP list works only on a self-hosted runner whose address is on the list.
4. Save the key as a repository or environment secret named `DCXV_TOKEN` (**Settings > Secrets and variables > Actions**).

## Example: after a deploy, set rDNS, reinstall, power

Every command here is a documented `dcxv` command ([full list](https://github.com/dcxv-com/dcxv-cli#commands)). Commands that erase data or interrupt a server refuse to run without `--yes`.

```yaml
name: Deploy

on:
  push:
    branches: [main]

permissions:
  contents: read

jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: production
    env:
      SERVER_ID: ${{ vars.DCXV_SERVER_ID }}   # e.g. 2481, from `dcxv orders`
      SERVER_IP: ${{ vars.DCXV_SERVER_IP }}
    steps:
      - uses: dcxv-com/setup-dcxv@v1
        with:
          version: 0.15.0
          token: ${{ secrets.DCXV_TOKEN }}

      - name: Show the server
        run: dcxv get "$SERVER_ID"

      # ... your deploy steps ...

      - name: Point rDNS at the new hostname
        run: dcxv set "$SERVER_ID" ptr "$SERVER_IP" web1.example.com

      - name: Reset the server (hard reset)
        run: dcxv set "$SERVER_ID" power reset --yes
```

Rebuild a staging server from a clean image, on demand:

```yaml
name: Rebuild staging

on: workflow_dispatch

permissions:
  contents: read

jobs:
  rebuild:
    runs-on: ubuntu-latest
    environment: staging
    env:
      SERVER_ID: ${{ vars.DCXV_SERVER_ID }}
    steps:
      - uses: dcxv-com/setup-dcxv@v1
        with:
          token: ${{ secrets.DCXV_TOKEN }}
      - name: Reinstall the OS (erases the disk) and wait until it is ready
        run: dcxv set "$SERVER_ID" reinstall 'Ubuntu 24.04' --yes --watch
      - name: Read the result as JSON
        run: dcxv get "$SERVER_ID" --json
```

Power commands: `start`, `stop`, `shutdown`, `reset` (all but `start` need `--yes`). `dcxv os` lists the images for `reinstall`. `--json` works on every read command.

## Security

- **Pin the action.** `@v1` follows fixes within v1. For the strictest setup, pin a full commit SHA: `uses: dcxv-com/setup-dcxv@<40-char-sha> # v1.0.0`.
- **Pin the CLI.** Set `version` so a new dcxv release cannot change your pipeline without a commit of yours.
- **Integrity.** The binary is compared with the `SHA256SUMS` of the same GitHub release, and the step fails on a mismatch or a missing entry. Both files come over HTTPS from github.com only. This catches a corrupted or swapped download, not a compromised release.
- **Secrets.** Pass the token from `secrets`, never as a literal. Store it as an environment secret with required reviewers when a workflow can reinstall or power off production. Don't give `DCXV_TOKEN` to workflows that run code from forks (`pull_request_target`).
- **Least privilege.** One key per pipeline, only the scopes it needs, no `billing` unless it orders. Revoke a key at <https://dcxv.com/my/api> the moment it leaks.
- The action only installs files under the job's temp directory and edits `PATH`, `DCXV_TOKEN` and its outputs. It makes no DCXV API calls itself.

## Support

- CLI docs: <https://dcxv.com/cli> and the [dcxv-cli README](https://github.com/dcxv-com/dcxv-cli#readme)
- Issues with this action: [open an issue](https://github.com/dcxv-com/setup-dcxv/issues)
- Support: <support@dcxv.com>

## License

[MIT](LICENSE) © DCXV INTERNATIONAL LTD
