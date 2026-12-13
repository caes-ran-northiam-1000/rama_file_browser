#!/usr/bin/env bash
# Install the pinned upstream ShellCheck macOS binary without compiling Haskell via Homebrew.
set -euo pipefail

VERSION="0.12.0"
case "$(uname -m)" in
  arm64)
    ASSET_ARCH="aarch64"
    EXPECTED_SHA256="c014f7e5f766d68c9ce6f2cd322f8c2b7e531dc7ad7f008b30ec76b6d606a307"
    ;;
  x86_64)
    ASSET_ARCH="x86_64"
    EXPECTED_SHA256="5d7d970bb3b1f4bbc085bb832931732628969873df9e13678cd0204ab540fc65"
    ;;
  *)
    echo "error: unsupported macOS architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

TOOLS_ROOT="/tmp/rbwm-tools"
ARCHIVE="$TOOLS_ROOT/shellcheck-v$VERSION.darwin.$ASSET_ARCH.tar.gz"
EXTRACT_DIR="$TOOLS_ROOT/shellcheck-extract"
INSTALL_DIR="$TOOLS_ROOT/bin"
URL="https://github.com/koalaman/shellcheck/releases/download/v$VERSION/shellcheck-v$VERSION.darwin.$ASSET_ARCH.tar.gz"

mkdir -p "$TOOLS_ROOT" "$INSTALL_DIR"
rm -rf "$EXTRACT_DIR"
mkdir -p "$EXTRACT_DIR"

curl --fail --location --silent --show-error "$URL" --output "$ARCHIVE"
printf '%s  %s\n' "$EXPECTED_SHA256" "$ARCHIVE" | shasum -a 256 --check -
tar -xzf "$ARCHIVE" -C "$EXTRACT_DIR"

SOURCE_BINARY="$EXTRACT_DIR/shellcheck-v$VERSION/shellcheck"
if [[ ! -x "$SOURCE_BINARY" ]]; then
  echo "error: expected ShellCheck binary was not found in the verified archive" >&2
  exit 1
fi

install -m 0755 "$SOURCE_BINARY" "$INSTALL_DIR/shellcheck"
rm -rf "$EXTRACT_DIR" "$ARCHIVE"

if printenv GITHUB_PATH >/dev/null 2>&1; then
  printf '%s\n' "$INSTALL_DIR" >> "$GITHUB_PATH"
fi

export PATH="$INSTALL_DIR:$PATH"
shellcheck --version
