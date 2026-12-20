# setup-lod: requirements

`lod-lang/setup-lod` is a GitHub Action that installs the Lod devkit on a runner
and puts `lod` on `PATH`. The `ci.yml` and `release.yml` files that `lod new`
generates call it. Generated files never update themselves, so the install
logic lives here, where one fix reaches every project.

## Why it comes first

- Today no template installs lod. The `native-lib` `release.yml` runs
  `lod pack` on a GitHub-hosted runner without lod, so it fails.
- The CI and release workflows planned for `app`, `lib`, `native-lib` and
  `workspace` all start with "install lod". This action is that step.

## Usage

```yaml
- uses: actions/checkout@v4
- uses: lod-lang/setup-lod@v1
- run: lod fmt --check && lod lint && lod test
```

## Functional requirements

### R1. Version resolution
The action finds the version to install in this order, and stops at the first
match:
1. The `lod-version` input, if it is set (`0.1.0`, `latest`).
2. `lod-toolchain.edn` (`:toolchain` or `:version`), searched from
   `working-directory` up to the workspace root.
3. `:lod-version` in `lod.edn`.
4. `latest`, which is the newest GitHub release of `lod-lang/lod`. New
   projects only have `:min-lod-version`, so they get `latest`. If `latest` is
   older than `:min-lod-version`, the action fails and names both versions.

`latest` is resolved to a real version number (with the `token`, to avoid the
unauthenticated API rate limit) before anything else, because the cache key
and the call to `install.sh` need it.

Steps 2 and 3 must use the same rules as `find_project_pin` in
`crates/lod-cli/src/cmd/toolchain.rs`: walk up the folders, and stop at the
first `lod.edn`. A snapshot or local toolchain name (for example
`0.2.0-SNAPSHOT`) cannot be downloaded. The action fails on one and says why.

### R2. Install
- Download `lod-<ver>-<triple>-<profile>.tar.zst` from the `lod-lang/lod`
  releases. The name must match what `tools/install.sh` and the release
  workflow produce.
- Check the SHA-256 against `<archive>.sha256` **before** extracting. If the
  `sha256` input is set, check against that value.
- Set up the same layout as `install.sh`:
  `$LOD_HOME/toolchains/<ver>-<triple>-<profile>`, the `default` symlink, and
  the dispatcher at `$LOD_HOME/bin/lod`. Then run `lod toolchain verify`.
- Add `$LOD_HOME/bin` to `GITHUB_PATH` and export `LOD_HOME` through
  `GITHUB_ENV`.
- The action runs `tools/install.sh` itself, so the installer gets used
  (dogfooded) on every CI run and there is only one installer. It is fetched
  from the resolved release tag (`v<ver>`), not from `main`, and is always
  called with `--version <ver>` (and `--sha256` if given).
- Whatever `install.sh` needs and the runner lacks (for example `zstd` on a
  minimal image) is a bug in `install.sh`, fixed there, not worked around in
  the action.

### R3. Platforms
| Runner | Triple | v1 |
|---|---|---|
| ubuntu x64 | `x86_64-unknown-linux-gnu` | yes |
| ubuntu arm64 | `aarch64-unknown-linux-gnu` | yes |
| macOS arm64 | `aarch64-apple-darwin` | yes |
| macOS x64 | `x86_64-apple-darwin` | no (no release asset) |
| Windows | `x86_64-pc-windows-msvc` | no (v0.1.0 has no Windows build, and `install.sh` rejects it) |

On a platform without support, fail with a clear message that names the
platform and the version. Do not fail with a 404 from the download.

### R4. Caching
- Cache the result of `install.sh`, not its download: the folder
  `$LOD_HOME/toolchains/<ver>-<triple>-<profile>`, with `actions/cache`, keyed
  on `setup-lod-<ver>-<triple>-<profile>`.
- On a cache hit, `install.sh` is not run. The action restores the folder and
  does only the cheap last steps: the `default` symlink, the dispatcher at
  `$LOD_HOME/bin/lod`, `lod toolchain verify`, `PATH` and `LOD_HOME`.
- Those last steps are `install.sh --from-dir <toolchain dir>`, so a hit and a
  miss give the same layout. `--from-dir` needs an `install.sh` that has it: a
  lod release older than that change falls back to doing the steps in the
  action.
- A cache miss runs `install.sh` in full and saves the folder.
- Optional (`cache-deps`, default `true`): cache the dependency store and the
  stdlib cache under `$LOD_HOME` (for example `cache/stdlib`), keyed on
  `lod.lock` (or `lod.edn` if there is no lock file) and the lod version.

### R5. Inputs
| Input | Default | Meaning |
|---|---|---|
| `lod-version` | (resolved, see R1) | Version to install, or `latest` |
| `profile` | `full` | `full` or `lite` |
| `sha256` | none | Expected archive digest |
| `working-directory` | `.` | Where to start the search for `lod.edn` |
| `cache` | `true` | Cache the toolchain |
| `cache-deps` | `true` | Cache dependencies and the stdlib cache |
| `token` | `github.token` | For API calls (`latest` lookup, rate limits) |
| `cache-key-suffix` | none | Added to the cache keys; CI uses it to test a hit within one run |

The release source must be configurable (`LOD_RELEASES_URL` and
`LOD_DIST_URL`, the same as `install.sh`), so mirrors and a private source
work.

### R6. Outputs
- `lod-version`: the version that was installed
- `lod-home`: the path of `LOD_HOME`
- `cache-hit`: `true` or `false`

### R7. Toolchain dispatch
The dispatcher can download a different toolchain when the project pins one.
The pin that the action resolves must match the pin that the dispatcher reads,
so the dispatcher downloads nothing more during the job. A test must prove this
for each pin source. A project with only `:min-lod-version` has no pin for the
dispatcher, so it uses the `default` toolchain, which is the one the action
installed.

## Non-functional requirements
- **Permissions:** only read access. The action never needs `contents: write`.
  The release job in the generated workflows asks for that itself.
- **Secrets:** the action does not use `LOD_PUBLISH_KEY` or other publish
  credentials.
- **Implementation:** a composite action (shell) is preferred, because the
  logic is small and has no Node runtime to update. Use a JS action only if
  caching needs it.
- **Versioning:** semver tags with a moving `v1` major tag. Generated
  workflows use `lod-lang/setup-lod@v1`.
- **Errors:** each failure names the cause and the fix (no matching release, a
  snapshot pin, an unsupported platform, a checksum mismatch, an unreachable
  release source).

## Tests (this repo's CI)
`.github/workflows/ci.yml` runs these on pushes to main and on pull requests,
with fixture projects in `test/fixtures/`. While `lod-lang/lod` is private,
the repo needs a `LOD_RELEASES_TOKEN` secret that can read its releases.
- A matrix of ubuntu x64, ubuntu arm64 and macos arm64, with an explicit
  version and with `latest`.
- A fixture project for each pin source: `lod-toolchain.edn`, `:lod-version`,
  `:min-lod-version` (gets `latest`), and none. Check the resolved version.
- `:min-lod-version` newer than `latest` makes the action fail.
- A second run gets a cache hit, does not download, and gives the same
  `$LOD_HOME` layout as a cache miss.
- A wrong `sha256` makes the action fail.
- After setup, `lod new app demo && cd demo && lod fmt --check && lod lint &&
  lod test` passes.
- A Windows runner gets the clear "unsupported" error.

## Releasing
Push a tag `vX.Y.Z`. `.github/workflows/release.yml` checks the tag, runs CI,
creates the GitHub release with generated notes and moves the major tag
(`v1`). A prerelease tag (`vX.Y.Z-rc.1`) makes a prerelease and does not move
`v1`. The release fails if `action.yml` fetches anything from a branch.

## Blockers
- **`lod-lang/lod` is private.** Runners of other users cannot download the
  release assets. The action can be built and tested now with a token that has
  access, but users can only use it when the repo or its releases are public
  (or when there is a public `LOD_DIST_URL` mirror).
- **No Windows build** in v0.1.0. The Windows job of `native-lib` waits on this.

## Out of scope
- The CI and release workflow templates in `lod new` (they come next, in this
  order: app and lib, the `native-lib` fix, then workspace).
- `lod publish` and key setup, and the `--no-ci` flag.

## Decisions
1. A project with only `:min-lod-version` gets `latest`, so CI tests the
   newest release. An exact version needs `:lod-version`,
   `lod-toolchain.edn` or the `lod-version` input.
2. The dependency store and stdlib cache under `$LOD_HOME` are stable enough
   to cache in v1 (`cache-deps`, default `true`).
3. The action calls `install.sh` from the release tag (dogfooding). The
   installed toolchain is cached, and a cache hit skips the download.

4. On a cache hit the action runs `install.sh --from-dir <toolchain dir>`
   (added to `tools/install.sh` in lod), so that path is dogfooded too.
5. From GitHub releases, the action downloads the archive and its `.sha256`
   with `gh` and the `token` (this works for a private repo and avoids rate
   limits), then runs `install.sh` with `LOD_RELEASES_URL=file://<local copy>`.
   `install.sh` still checks the digest, unpacks and installs; only the HTTP
   download is not its own. With `LOD_DIST_URL` or `LOD_RELEASES_URL` set,
   `install.sh` downloads by itself.
6. The `sha256` input is part of the toolchain cache key, so a pinned digest
   is checked against a real download at least once.
