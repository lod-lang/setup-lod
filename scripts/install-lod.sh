#!/usr/bin/env bash
# Install lod with lod's own tools/install.sh (dogfooding it).
#
# Cache miss: fetch install.sh from the release tag and let it download, check
# and install the devkit.
# Cache hit: the toolchain folder and install.sh were restored; run
# `install.sh --from-dir` so it only verifies and activates the devkit.
#
# Inputs (env): CACHE_HIT, VERSION, NAME, TRIPLE, PROFILE, LOD_HOME, REPO,
# INPUT_SHA256, GH_TOKEN, and optionally LOD_DIST_URL, LOD_RELEASES_URL.
set -euo pipefail

fail() {
  echo "::error title=setup-lod::$*" >&2
  exit 1
}

TC_DIR="$LOD_HOME/toolchains/$NAME"
INSTALLER="$LOD_HOME/setup-lod/install.sh"
mkdir -p "$LOD_HOME/setup-lod"

if [ "${CACHE_HIT:-false}" = true ] && [ -x "$TC_DIR/bin/lod" ] && [ -f "$INSTALLER" ]; then
  echo "setup-lod: lod $VERSION restored from the cache"
  if grep -q -- '--from-dir' "$INSTALLER"; then
    sh "$INSTALLER" --from-dir "$TC_DIR" --prefix "$LOD_HOME"
  else
    # install.sh of lod releases before --from-dir: the same last steps.
    ln -sfn "$NAME" "$LOD_HOME/toolchains/default"
    LOD_HOME="$LOD_HOME" "$TC_DIR/bin/lod" toolchain verify "$NAME"
    mkdir -p "$LOD_HOME/bin"
    if [ -x "$TC_DIR/bin/lod-dispatch" ]; then
      cp "$TC_DIR/bin/lod-dispatch" "$LOD_HOME/bin/lod"
      chmod 755 "$LOD_HOME/bin/lod"
    else
      ln -sfn "$LOD_HOME/toolchains/default/bin/lod" "$LOD_HOME/bin/lod"
    fi
  fi
else
  # The installer comes from the release tag, never from a branch.
  gh api "repos/$REPO/contents/tools/install.sh?ref=v$VERSION" \
    -H "Accept: application/vnd.github.raw" >"$INSTALLER" ||
    fail "could not fetch tools/install.sh of $REPO at v$VERSION. Does release v$VERSION exist, and can the token read $REPO?"

  args=(--version "$VERSION" --profile "$PROFILE" --prefix "$LOD_HOME")
  [ -z "${INPUT_SHA256:-}" ] || args+=(--sha256 "$INPUT_SHA256")

  if [ -n "${LOD_DIST_URL:-}" ] || [ -n "${LOD_RELEASES_URL:-}" ]; then
    # A mirror the user set: install.sh downloads from it itself.
    LOD_TARGET_TRIPLE="$TRIPLE" sh "$INSTALLER" "${args[@]}"
  else
    # GitHub releases: download with the token (private repos, rate limits),
    # then let install.sh check and install from a local copy of the layout.
    archive="lod-$VERSION-$TRIPLE-$PROFILE.tar.zst"
    mirror="${RUNNER_TEMP:-/tmp}/setup-lod-mirror"
    rm -rf "$mirror"
    mkdir -p "$mirror/download/v$VERSION"
    gh release download "v$VERSION" -R "$REPO" -D "$mirror/download/v$VERSION" \
      -p "$archive" -p "$archive.sha256" ||
      fail "lod $VERSION has no $archive in the releases of $REPO"
    LOD_RELEASES_URL="file://$mirror" LOD_TARGET_TRIPLE="$TRIPLE" sh "$INSTALLER" "${args[@]}"
    rm -rf "$mirror"
  fi
fi

[ -x "$LOD_HOME/bin/lod" ] || fail "install.sh finished but $LOD_HOME/bin/lod is missing"

echo "$LOD_HOME/bin" >>"$GITHUB_PATH"
echo "LOD_HOME=$LOD_HOME" >>"$GITHUB_ENV"
