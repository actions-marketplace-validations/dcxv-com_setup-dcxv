# setup-dcxv

GitHub Action (Marketplace name "Setup DCXV CLI", repo `dcxv-com/setup-dcxv`, MIT): installs the `dcxv` binary from `dcxv-com/dcxv-cli` releases on a runner, optional `DCXV_TOKEN` export. Standalone repo (not part of xvbill). `README.md` is the Marketplace page.

## Layout

- `action.yml` composite, one bash step: inputs reach `scripts/install.sh` only as env (`INPUT_VERSION`, `INPUT_TOKEN`), never as `${{ }}` in script text.
- `scripts/install.sh`: token (single line, `::add-mask::` first) -> version (`latest` = the `releases/latest` redirect, no REST API; else `v?X.Y.Z`, 1-4 digits each, checked before any URL) -> asset by `RUNNER_OS/RUNNER_ARCH` (Linux X64/ARM64, macOS X64/ARM64, Windows X64; else error) -> curl https-only (also on redirects) SHA256SUMS + asset into a `mktemp` dir -> exactly one 64-hex entry for the asset (bash read loop, CR stripped; no awk), sha256sum / shasum / PowerShell -> only then replaces `$RUNNER_TEMP/setup-dcxv/<tag>/dcxv[.exe]` (a failed re-run keeps the old one) -> `GITHUB_PATH`, outputs `version` (no `v`) and `path`, `DCXV_TOKEN` to `GITHUB_ENV`. Error text and the mask value go through `esc` (%, CR, LF encoded like @actions/core). Windows: Git Bash, paths through `cygpath`; `GITHUB_PATH` / `path` in Windows form.
- Asset names and the `SHA256SUMS` format (`<hex>  <name>`) come from cli `build:all`; a renamed asset breaks this action.
- `test/install.test.sh`: real downloads with a fake runner env on a Linux host; a `curl` shim tampers the binary / drops the checksum line. `.github/workflows/test.yml`: the 5-runner matrix (latest + pinned v0.14.0 with a token), a bad-version job, the script tests; weekly cron catches a new cli release.

## Release

GitHub release `vX.Y.Z` with "Publish this Action to the GitHub Marketplace", then move the major tag: `git tag -f v1 && git push -f origin v1`. Third-party actions in the workflows are pinned by SHA.
