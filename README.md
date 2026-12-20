# setup-lod

Installs the [Lod](https://github.com/lod-lang/lod) devkit on a GitHub Actions
runner, caches it, and puts `lod` on `PATH`.

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: lod-lang/setup-lod@v1
  - run: lod fmt --check && lod lint && lod test
```

## Which version

1. The `lod-version` input (`0.1.0` or `latest`).
2. `lod-toolchain.edn` (`:toolchain` or `:version`), then `:lod-version` in
   `lod.edn`, searched from `working-directory` up to the first `lod.edn`.
3. Otherwise the latest release. It must not be older than the project's
   `:min-lod-version`.

## Inputs

| Input | Default | |
|---|---|---|
| `lod-version` | project pin, else `latest` | Version to install |
| `profile` | `full` | `full` or `lite` |
| `sha256` | | Expected digest of the archive |
| `working-directory` | `.` | Where to look for `lod.edn` |
| `cache` | `true` | Cache the toolchain |
| `cache-deps` | `true` | Cache dependencies and the stdlib cache |
| `cache-key-suffix` | | Added to the cache keys |
| `token` | `github.token` | GitHub API and release downloads |

Outputs: `lod-version`, `lod-home`, `cache-hit`.

Runners: Linux x64, Linux arm64, macOS arm64. Windows and Intel macOS fail
with a clear message until lod publishes builds for them.

Installation uses lod's own `tools/install.sh` from the release tag. A
mirror works through `LOD_DIST_URL` or `LOD_RELEASES_URL`, as with
`install.sh`.

## Releasing

Push a tag `vX.Y.Z`. The release workflow runs CI, creates the GitHub
release and moves `v1`.
