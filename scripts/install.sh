#!/usr/bin/env bash
# Installs the dcxv CLI from https://github.com/dcxv-com/dcxv-cli/releases on a GitHub Actions runner.
# Inputs come as env (never interpolated into the script): INPUT_VERSION, INPUT_TOKEN.
set -euo pipefail

REPO='https://github.com/dcxv-com/dcxv-cli'
TAG_RE='^v[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$'

# workflow-command data escaping (as @actions/core): a value with a line break must not start a new command
esc() { local m="${1//\%/%25}"; m="${m//$'\r'/%0D}"; printf '%s' "${m//$'\n'/%0A}"; }
fail() { echo "::error title=setup-dcxv::$(esc "$1")"; exit 1; }
fetch() { curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 "$@"; }

for v in RUNNER_OS RUNNER_ARCH RUNNER_TEMP GITHUB_PATH GITHUB_OUTPUT GITHUB_ENV; do
  [ -n "${!v:-}" ] || fail "$v is not set: this script runs inside a GitHub Actions job"
done

token="${INPUT_TOKEN:-}"
if [ -n "$token" ]; then
  # a line break would let the value write extra workflow commands / env lines
  [[ "$token" != *$'\n'* && "$token" != *$'\r'* ]] || fail "token must be a single line"
  echo "::add-mask::$(esc "$token")"
fi

want="${INPUT_VERSION:-latest}"
if [ "$want" = latest ]; then
  # the releases/latest redirect names the tag without the rate-limited REST API
  url=$(curl --proto '=https' --tlsv1.2 -fsS --retry 3 --retry-delay 2 --connect-timeout 20 -o /dev/null -w '%{redirect_url}' "$REPO/releases/latest") \
    || fail "could not resolve the latest dcxv release"
  tag="${url##*/releases/tag/}"
  [[ "$tag" =~ $TAG_RE ]] || fail "unexpected latest release redirect: $url"
else
  tag="v${want#v}"
  [[ "$tag" =~ $TAG_RE ]] || fail "invalid version '$want': use 'latest' or X.Y.Z (for example 0.15.0 or v0.15.0)"
fi
version="${tag#v}"

case "$RUNNER_OS/$RUNNER_ARCH" in
  Linux/X64) asset=dcxv-linux-x64 ;;
  Linux/ARM64) asset=dcxv-linux-arm64 ;;
  macOS/X64) asset=dcxv-macos-x64 ;;
  macOS/ARM64) asset=dcxv-macos-arm64 ;;
  Windows/X64) asset=dcxv-windows-x64.exe ;;
  *) fail "no dcxv build for $RUNNER_OS $RUNNER_ARCH (builds: Linux X64/ARM64, macOS X64/ARM64, Windows X64)" ;;
esac
exe=dcxv
[ "$RUNNER_OS" = Windows ] && exe=dcxv.exe

temp="$RUNNER_TEMP"
[ "$RUNNER_OS" = Windows ] && temp=$(cygpath -u "$RUNNER_TEMP")
dir="$temp/setup-dcxv/$tag"
mkdir -p "$temp/setup-dcxv"
work=$(mktemp -d "$temp/setup-dcxv/.work.XXXXXX")
trap 'rm -rf "$work"' EXIT

echo "Downloading dcxv $tag ($asset)"
fetch -o "$work/SHA256SUMS" "$REPO/releases/download/$tag/SHA256SUMS" || fail "could not download SHA256SUMS of $tag (does the release exist?)"
fetch -o "$work/$asset" "$REPO/releases/download/$tag/$asset" || fail "could not download $asset of $tag"

expected='' n=0
while read -r sum name || [ -n "$sum" ]; do
  name="${name%$'\r'}"
  if [ "$name" = "$asset" ] || [ "$name" = "*$asset" ]; then expected="$sum"; n=$((n + 1)); fi
done < "$work/SHA256SUMS"
expected=$(printf '%s' "$expected" | tr 'A-F' 'a-f')
[ "$n" = 1 ] && [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || fail "SHA256SUMS of $tag has no single valid entry for $asset"
if command -v sha256sum >/dev/null; then
  actual=$(sha256sum "$work/$asset")
elif command -v shasum >/dev/null; then
  actual=$(shasum -a 256 "$work/$asset")
elif command -v powershell >/dev/null && command -v cygpath >/dev/null; then
  win=$(cygpath -w "$work/$asset")
  actual=$(powershell -NoProfile -Command "(Get-FileHash -Algorithm SHA256 -LiteralPath '${win//\'/\'\'}').Hash" | tr -d '\r')
else
  fail "no sha256sum, shasum or powershell on this runner"
fi
actual="${actual#\\}"
actual="${actual%% *}"
actual=$(printf '%s' "$actual" | tr 'A-F' 'a-f')
[ "$actual" = "$expected" ] || fail "checksum mismatch for $asset of $tag: expected $expected, got $actual"
echo "SHA256 verified: $actual"

# an earlier install of this tag stays until the new binary is verified
rm -rf "$dir"
mkdir "$dir"
mv "$work/$asset" "$dir/$exe"
chmod +x "$dir/$exe"
"$dir/$exe" --version

out="$dir"
[ "$RUNNER_OS" = Windows ] && out=$(cygpath -w "$dir")
echo "$out" >> "$GITHUB_PATH"
{
  echo "version=$version"
  if [ "$RUNNER_OS" = Windows ]; then echo "path=$out\\$exe"; else echo "path=$out/$exe"; fi
} >> "$GITHUB_OUTPUT"

if [ -n "$token" ]; then
  echo "DCXV_TOKEN=$token" >> "$GITHUB_ENV"
  echo "DCXV_TOKEN exported for the next steps"
fi
