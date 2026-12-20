#!/usr/bin/env bash
# Decide what setup-lod installs: version, target triple, toolchain name and
# LOD_HOME. Writes them to $GITHUB_OUTPUT. Installs nothing.
#
# Inputs (env): INPUT_LOD_VERSION, INPUT_PROFILE, INPUT_WORKING_DIRECTORY,
# GH_TOKEN, and optionally LOD_HOME, LOD_DIST_URL, LOD_RELEASES_REPO.
set -euo pipefail

fail() {
  echo "::error title=setup-lod::$*" >&2
  exit 1
}

REPO="${LOD_RELEASES_REPO:-lod-lang/lod}"
PROFILE="${INPUT_PROFILE:-full}"
case "$PROFILE" in
  full | lite) ;;
  *) fail "profile must be 'full' or 'lite', not '$PROFILE'" ;;
esac

# --- platform ---------------------------------------------------------------
# Only targets that lod-lang/lod publishes a release archive for.
case "${RUNNER_OS:-}/${RUNNER_ARCH:-}" in
  Linux/X64) TRIPLE=x86_64-unknown-linux-gnu ;;
  Linux/ARM64) TRIPLE=aarch64-unknown-linux-gnu ;;
  macOS/ARM64) TRIPLE=aarch64-apple-darwin ;;
  macOS/X64) fail "lod has no release for Intel macOS (x86_64-apple-darwin). Use an Apple silicon runner, such as macos-latest." ;;
  Windows/*) fail "lod has no Windows release yet. Use a Linux or macOS runner." ;;
  *) fail "unsupported runner: ${RUNNER_OS:-?} ${RUNNER_ARCH:-?}" ;;
esac

# --- edn helpers ------------------------------------------------------------
# The value of keyword $2 in file $1: a "string" or a bare token. Good enough
# for the flat maps of lod.edn and lod-toolchain.edn; same keys as
# find_project_pin in lod (crates/lod-cli/src/cmd/toolchain.rs).
edn_get() {
  sed -nE "s/.*(^|[[:space:]{,]):$2[[:space:]]+\"?([0-9A-Za-z._+-]+)\"?.*/\2/p" "$1" | head -n 1
}

is_release_version() {
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] && [[ "$1" != *SNAPSHOT* ]]
}

# $1 <= $2, by version order
version_le() {
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]
}

latest_version() {
  if [ -n "${LOD_DIST_URL:-}" ]; then
    curl -fsSL "${LOD_DIST_URL%/}/toolchains/index.edn" |
      awk '{ for (i = 1; i <= NF; i++) if ($i == ":stable" && i + 1 <= NF) { v = $(i + 1); gsub(/[^0-9A-Za-z._-]/, "", v); print v; exit } }'
  else
    gh api "repos/$REPO/releases/latest" --jq .tag_name | sed 's/^v//'
  fi
}

# --- version ----------------------------------------------------------------
SOURCE=""
VERSION=""
MIN_VERSION=""

if [ -n "${INPUT_LOD_VERSION:-}" ]; then
  VERSION="$INPUT_LOD_VERSION"
  SOURCE="input lod-version"
else
  dir="$(cd "${INPUT_WORKING_DIRECTORY:-.}" && pwd -P)" || fail "working-directory '${INPUT_WORKING_DIRECTORY}' does not exist"
  top="$(cd "${GITHUB_WORKSPACE:-/}" && pwd -P)"
  while :; do
    if [ -f "$dir/lod-toolchain.edn" ]; then
      pin="$(edn_get "$dir/lod-toolchain.edn" toolchain)"
      [ -n "$pin" ] || pin="$(edn_get "$dir/lod-toolchain.edn" version)"
      if [ -n "$pin" ]; then
        VERSION="$pin"
        SOURCE="$dir/lod-toolchain.edn"
        break
      fi
    fi
    if [ -f "$dir/lod.edn" ]; then
      # The first lod.edn ends the search, as in lod itself.
      pin="$(edn_get "$dir/lod.edn" lod-version)"
      MIN_VERSION="$(edn_get "$dir/lod.edn" min-lod-version)"
      if [ -n "$pin" ]; then
        VERSION="$pin"
        SOURCE="$dir/lod.edn :lod-version"
      fi
      break
    fi
    [ "$dir" = "$top" ] || [ "$dir" = / ] && break
    dir="$(dirname "$dir")"
  done
fi

if [ -z "$VERSION" ] || [ "$VERSION" = latest ]; then
  [ -n "$SOURCE" ] || SOURCE="latest release"
  VERSION="$(latest_version)" || fail "could not look up the latest lod release of $REPO. If it is private, pass a token that can read it."
  [ -n "$VERSION" ] || fail "could not look up the latest lod release of $REPO"
  if [ -n "$MIN_VERSION" ] && ! version_le "$MIN_VERSION" "$VERSION"; then
    fail "the project needs lod $MIN_VERSION or newer (:min-lod-version), but the latest release is $VERSION"
  fi
fi

VERSION="${VERSION#v}"
is_release_version "$VERSION" ||
  fail "'$VERSION' (from $SOURCE) is not a released lod version, so it cannot be downloaded. Pin a release such as 0.1.0."

LOD_HOME="${LOD_HOME:-$HOME/.lod}"
NAME="$VERSION-$TRIPLE-$PROFILE"

echo "setup-lod: lod $VERSION ($SOURCE) for $TRIPLE, profile $PROFILE"
{
  echo "version=$VERSION"
  echo "triple=$TRIPLE"
  echo "profile=$PROFILE"
  echo "name=$NAME"
  echo "lod-home=$LOD_HOME"
  echo "repo=$REPO"
} >>"$GITHUB_OUTPUT"
