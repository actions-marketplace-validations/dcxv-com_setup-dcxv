#!/usr/bin/env bash
# Runs scripts/install.sh against the real dcxv-cli releases with a fake runner env (Linux host, x64 or arm64).
# Usage: bash test/install.test.sh [pinned-version]   (needs network; downloads ~100 MB per case)
set -uo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
pinned="${1:-0.14.0}"
real_curl=$(command -v curl)
case "$(uname -m)" in x86_64|amd64) arch=X64 ;; aarch64|arm64) arch=ARM64 ;; *) echo "unsupported host"; exit 1 ;; esac
latest=$(curl -fsS -o /dev/null -w '%{redirect_url}' https://github.com/dcxv-com/dcxv-cli/releases/latest)
latest="${latest##*/tag/v}"
pass=0 failed=0

# fresh fake runner: $t holds RUNNER_TEMP and the GITHUB_* files
setup() {
  t=$(mktemp -d)
  mkdir -p "$t/temp" "$t/bin"
  : > "$t/path"; : > "$t/output"; : > "$t/env"
}
run() { # run <os> <arch> [VAR=value ...]
  local os="$1" ar="$2"; shift 2
  env -i HOME="$HOME" PATH="$t/bin:$PATH" RUNNER_OS="$os" RUNNER_ARCH="$ar" RUNNER_TEMP="$t/temp" \
    GITHUB_PATH="$t/path" GITHUB_OUTPUT="$t/output" GITHUB_ENV="$t/env" "$@" \
    bash "$root/scripts/install.sh" > "$t/log" 2>&1
}
ok() { echo "ok   $1"; pass=$((pass + 1)); }
no() { echo "FAIL $1"; sed 's/^/     /' "$t/log"; failed=$((failed + 1)); }
# curl shim: after a real download, corrupt the file named by -o when it matches $TAMPER_FILE
shim() {
  cat > "$t/bin/curl" <<EOF
#!/usr/bin/env bash
"$real_curl" "\$@" || exit \$?
prev=
for a in "\$@"; do
  if [ "\$prev" = -o ] && [ "\${a##*/}" = "\$TAMPER_FILE" ]; then
    case "\$TAMPER_MODE" in append) printf x >> "\$a" ;; drop) grep -v "\$TAMPER_DROP" "\$a" > "\$a.n"; mv "\$a.n" "\$a" ;;
      dup) printf '%064d  %s\\n' 0 "\$TAMPER_DROP" >> "\$a" ;;
      crlf) sed 's/\$/\r/' "\$a" > "\$a.n"; mv "\$a.n" "\$a" ;; esac
  fi
  prev="\$a"
done
EOF
  chmod +x "$t/bin/curl"
}
nothing_installed() { [ ! -s "$t/path" ] && [ ! -s "$t/output" ] && [ ! -s "$t/env" ] && ! find "$t/temp" -name dcxv -type f | grep -q .; }

asset="dcxv-linux-$( [ $arch = X64 ] && echo x64 || echo arm64 )"

# 1. latest: resolved, verified, on PATH, outputs set, binary prints the version
setup
if run Linux $arch INPUT_VERSION=latest && grep -q 'SHA256 verified' "$t/log" \
  && grep -qx "version=$latest" "$t/output" && grep -qx "path=$t/temp/setup-dcxv/v$latest/dcxv" "$t/output" \
  && grep -qx "$t/temp/setup-dcxv/v$latest" "$t/path" && [ "$("$t/temp/setup-dcxv/v$latest/dcxv" --version)" = "$latest" ] \
  && [ ! -s "$t/env" ] && [ "$(ls -A "$t/temp")" = setup-dcxv ] && [ "$(ls -A "$t/temp/setup-dcxv")" = "v$latest" ]; then ok "latest ($latest)"; else no latest; fi
rm -rf "$t"

# 2. pinned, with and without v, plus the token export
for v in "$pinned" "v$pinned"; do
  setup
  if run Linux $arch INPUT_VERSION="$v" INPUT_TOKEN='dummy-token-123' && grep -qx "version=$pinned" "$t/output" \
    && [ "$("$t/temp/setup-dcxv/v$pinned/dcxv" --version)" = "$pinned" ] \
    && grep -qx '::add-mask::dummy-token-123' "$t/log" && grep -qx 'DCXV_TOKEN=dummy-token-123' "$t/env" \
    && [ "$(grep -c dummy-token-123 "$t/log")" = 1 ]; then ok "pinned $v + token"; else no "pinned $v + token"; fi
  rm -rf "$t"
done

# 3. a second run over the same dir (same job, same version) replaces it cleanly; the PATH line repeats (harmless)
setup
run Linux $arch INPUT_VERSION="$pinned" && run Linux $arch INPUT_VERSION="$pinned" \
  && [ "$(sort -u "$t/path")" = "$t/temp/setup-dcxv/v$pinned" ] && [ "$(grep -c . "$t/path")" = 2 ] && [ "$("$t/temp/setup-dcxv/v$pinned/dcxv" --version)" = "$pinned" ] \
  && ok "second run" || no "second run"
rm -rf "$t"

# 4. bad version strings: refused before any download
for v in '1.2' '0.15' 'v0.15.0-rc1' 'latest ' ' 0.15.0' '0.15.0;id' '$(id)' '../../x' 'v0.15.0/../../evil' $'0.15.0\nx' 'vv0.15.0' '12345.0.0' 'LATEST'; do
  setup
  if ! run Linux $arch INPUT_VERSION="$v" && grep -q 'invalid version' "$t/log" && nothing_installed; then ok "bad version $(printf %q "$v")"
  else no "bad version $(printf %q "$v")"; fi
  rm -rf "$t"
done

# 5. a version with no release
setup
! run Linux $arch INPUT_VERSION=0.0.1 && grep -q 'could not download SHA256SUMS' "$t/log" && nothing_installed && ok "missing release" || no "missing release"
rm -rf "$t"

# 6. tampered binary: checksum mismatch, nothing installed
setup; shim
! run Linux $arch INPUT_VERSION="$pinned" TAMPER_FILE="$asset" TAMPER_MODE=append && grep -q 'checksum mismatch' "$t/log" \
  && nothing_installed && [ -z "$(ls -A "$t/temp/setup-dcxv")" ] && ok "tampered binary" || no "tampered binary"
rm -rf "$t"

# 6b. a failed re-run of an installed tag keeps the working binary
setup; shim
run Linux $arch INPUT_VERSION="$pinned" && ! run Linux $arch INPUT_VERSION="$pinned" TAMPER_FILE="$asset" TAMPER_MODE=append \
  && grep -q 'checksum mismatch' "$t/log" && [ "$("$t/temp/setup-dcxv/v$pinned/dcxv" --version)" = "$pinned" ] \
  && [ "$(ls -A "$t/temp/setup-dcxv")" = "v$pinned" ] && ok "failed re-run keeps install" || no "failed re-run keeps install"
rm -rf "$t"

# 7. SHA256SUMS without the asset's line
setup; shim
! run Linux $arch INPUT_VERSION="$pinned" TAMPER_FILE=SHA256SUMS TAMPER_MODE=drop TAMPER_DROP="  $asset\$" \
  && grep -q 'no single valid entry' "$t/log" && nothing_installed && ok "missing checksum entry" || no "missing checksum entry"
rm -rf "$t"

# 7b. a second (forged) line for the asset is refused even though the first one matches
setup; shim
! run Linux $arch INPUT_VERSION="$pinned" TAMPER_FILE=SHA256SUMS TAMPER_MODE=dup TAMPER_DROP="$asset" \
  && grep -q 'no single valid entry' "$t/log" && nothing_installed && ok "duplicate checksum entry" || no "duplicate checksum entry"
rm -rf "$t"

# 7c. CRLF line ends in SHA256SUMS still verify
setup; shim
run Linux $arch INPUT_VERSION="$pinned" TAMPER_FILE=SHA256SUMS TAMPER_MODE=crlf && grep -q 'SHA256 verified' "$t/log" \
  && grep -qx "version=$pinned" "$t/output" && ok "CRLF SHA256SUMS" || no "CRLF SHA256SUMS"
rm -rf "$t"

# 8. unsupported runners
for c in Windows/ARM64 Linux/X86 Linux/ARM macOS/X86 FreeBSD/X64; do
  setup
  ! run "${c%/*}" "${c#*/}" INPUT_VERSION="$pinned" && grep -q 'no dcxv build' "$t/log" && nothing_installed && ok "unsupported $c" || no "unsupported $c"
  rm -rf "$t"
done

# 9. multi-line token refused before anything is written or echoed
setup
! run Linux $arch INPUT_VERSION="$pinned" INPUT_TOKEN=$'abc\n::warning::x' && grep -q 'single line' "$t/log" \
  && ! grep -q 'abc' "$t/log" && nothing_installed && ok "multi-line token" || no "multi-line token"
rm -rf "$t"

# 9b. a failure message cannot start a new workflow command
setup
! run Linux $arch INPUT_VERSION=$'0.1\n::set-output name=path::/evil' && grep -q 'invalid version' "$t/log" \
  && ! grep -q '^::set-output' "$t/log" && grep -q '%0A::set-output' "$t/log" && nothing_installed && ok "escaped error" || no "escaped error"
rm -rf "$t"

# 9c. a token with % is masked in its encoded form
setup
run Linux $arch INPUT_VERSION=LATEST INPUT_TOKEN='a%0Ab' ; grep -qx '::add-mask::a%250Ab' "$t/log" && ok "token mask encoding" || no "token mask encoding"
rm -rf "$t"

# 10. outside a runner (no GITHUB_PATH)
setup
env -i PATH="$PATH" RUNNER_OS=Linux RUNNER_ARCH=$arch RUNNER_TEMP="$t/temp" bash "$root/scripts/install.sh" > "$t/log" 2>&1 \
  && no "no runner env" || { grep -q 'GITHUB_ENV is not set\|GITHUB_PATH is not set' "$t/log" && ok "no runner env" || no "no runner env"; }
rm -rf "$t"

echo "passed $pass, failed $failed"
[ "$failed" = 0 ]
