# Releasing the packages

Every package here is released on its own, with its own version and its own
git tag. This file says where each one goes and the steps of a release. The
accounts and names were set up for the first releases; what each registry
still needs from the person publishing is under *Credentials* at the end.

## 1. Where each package is released

| Package | Released as | Name there | Latest | Tag |
|---|---|---|---|---|
| `tramaj-purs` (`tramaj/`) | PureScript registry, from a copy repo (§7) | `tramaj-purs` | 0.5.0 | `tramaj-purs-v0.5.0` |
| `tramaj-halogen` | PureScript registry, from a copy repo (§7) | `tramaj-halogen` | 0.5.0 | `tramaj-halogen-v0.5.0` |
| `tramaj-hs` | Hackage (§7) | `tramaj-hs` | 0.5.0.0 | `tramaj-hs-v0.5.0.0` |
| `tramaj-hpdf` | git tag only, not Hackage (§9) | — | 0.3.0.0 | `tramaj-hpdf-v0.3.0.0` |
| `tramaj-rs` | crates.io (§4) | `tramaj-rs` | 0.3.0 | `tramaj-rs-v0.3.0` |
| `tramaj-cli-rs` | crates.io (§4) | `tramaj-cli-rs` | 0.3.0 | `tramaj-cli-rs-v0.3.0` |
| `tramaj-py` | PyPI (§6) | `tramaj` | 0.3.0 | `tramaj-py-v0.3.0` |
| `tramaj-js` | npm (§5) | `@lucasdicioccio/tramaj-js` | 0.2.0 (0.3.0 tagged, not published) | `tramaj-js-v0.3.0` |
| `tramaj-react` | npm (§5) | `@lucasdicioccio/tramaj-react` | 0.2.0 (0.3.0 tagged, not published) | `tramaj-react-v0.3.0` |
| `tramaj-go` | git tag, Go module proxy (§8) | `github.com/lucasdicioccio/tramaj/tramaj-go` | v0.3.0 | `tramaj-go/v0.3.0` |

`tramaj-cli` (the PureScript CLI) is not released; build it from the
repository. The repo-wide `vX.Y.Z` tags (up to `v0.3.2`) are older and not
tied to any package version. There are no GitHub Releases, only tags.

Update the *Latest* column in the release PR, together with the README's
*Consuming from your own project* section, which names the same versions.

## 2. Versions, order and changelogs

- **Each package has its own version.** Ports that implement the same
  language level and go out in one round share a number (the 0.3.0 round:
  `tramaj-rs`, `tramaj-cli-rs`, `tramaj-py`, `tramaj-js`, `tramaj-react`,
  `tramaj-go`), but nothing requires it: `tramaj-purs`/`tramaj-halogen` are at
  0.5.0 and `tramaj-hs` at 0.5.0.0 at the same time. Bump only what changed.
  A version therefore says nothing about the language level: those 0.5
  releases and the 0.3.0 round implement the same language (README,
  *Consuming from your own project*). A release that changes the language
  says which level it brings in its changelog entry.
- **Tags** are `<package>-v<version>` on the commit the package was
  published from, which is the merge commit of the release PR. `tramaj-go` is
  the exception: `tramaj-go/vX.Y.Z` (§8).
- **A dependency goes out before its dependents**, never in parallel:
  `tramaj-rs` before `tramaj-cli-rs`, `tramaj-js` before `tramaj-react`,
  `tramaj-purs` before `tramaj-halogen`. A dependent names the released
  version of its dependency (`tramaj-rs = { path = ..., version = "X.Y.Z" }`,
  `"@lucasdicioccio/tramaj-js": "^X.Y.Z"`), not only a path.
- **Changelogs:** every package but `tramaj-hpdf` has
  `website/src/changelog-<package>.cmark` (`changelog-tramaj.cmark` for
  `tramaj-purs`); `tramaj-hs` and `tramaj-go` also have a `CHANGELOG.md` in
  their directory, and `tramaj-hpdf` has only its `CHANGELOG.md`. The release
  PR turns the "(next)" entry into a dated one and says which registry the
  release is on.

## 3. A release round, start to end

1. **Release PR.** Bump the versions of the packages being released, date
   their changelog entries, update §1's table, the README's *Consuming from
   your own project* section and the website pages that name the current
   versions (`roadmap.cmark`, `integrate-tramaj.cmark`, …), and regenerate
   `docs/` as the README's *Website* section says. Run each package's checks
   (README, *Building*). The PR publishes and tags nothing.
2. **After the merge,** from a clean checkout of the merge commit, publish
   each package in the order of §2, using its section below, and tag it:
   ```
   git tag <package>-v<version> <merge-sha>
   git push github <package>-v<version>
   ```
3. **Check the registry shows it** (the link in each section) before
   publishing a package that depends on it.

`scripts/release.sh` covers the crates.io and npm packages. Its default is a
dry run: it runs the tests and `cargo package --list` / `npm pack --dry-run`,
and changes nothing, which is a good check before step 2. With `--publish`
(and `RELEASE_CONFIRM=yes`) it bumps, commits, publishes and tags by itself;
that is for a release made without a release PR, and its annotated tag lands
on a commit of its own rather than on the merge commit.

## 4. crates.io: `tramaj-rs`, `tramaj-cli-rs`

1. `cd tramaj-rs && cargo test && cargo publish`.
2. Wait until <https://crates.io/crates/tramaj-rs> lists the new version;
   `tramaj-cli-rs` can't resolve it before.
3. `tramaj-cli-rs/Cargo.toml` pins `tramaj-rs` at the new version (done in
   the release PR): `cd tramaj-cli-rs && cargo test && cargo publish`.

A published crate version can't be replaced, only yanked
(`cargo yank --version X.Y.Z`). Check with `cargo package --list` (or the
dry run of `scripts/release.sh`) what goes into the crate first.

## 5. npm: `@lucasdicioccio/tramaj-js`, `@lucasdicioccio/tramaj-react`

Scoped, public packages; `files` is `["dist"]`, so build before publishing.

1. `cd tramaj-js && npm ci && npm run typecheck && npm test && npm run build && npm publish`.
2. Check: `npm view @lucasdicioccio/tramaj-js versions`.
3. `tramaj-react/package.json` depends on `"@lucasdicioccio/tramaj-js": "^X.Y.Z"`
   (set in the release PR). Its `package-lock.json` still resolves the
   previous `tramaj-js` until that is on npm, so `npm ci` fails there
   between the release PR and step 1. Refresh it now
   (`cd tramaj-react && npm install`), then
   `npm run typecheck && npm test && npm run build && npm publish`.
4. Commit the refreshed `tramaj-react/package-lock.json` in a follow-up PR.

A published npm version can't be reused, even after `npm unpublish`.

**Owed from the 0.3.0 round:** `tramaj-js-v0.3.0` and `tramaj-react-v0.3.0`
are tagged but not on npm (npm has 0.2.0). Publish them from the tag
(`git checkout tramaj-js-v0.3.0`, then steps 1 to 4), then update §1, the
README's *Consuming from your own project* and the website pages that say
0.2.0.

## 6. PyPI: `tramaj-py`, published as `tramaj`

`scripts/release.sh` doesn't cover it. The version is in two places, both
bumped in the release PR: `tramaj-py/pyproject.toml` (`version`) and
`tramaj-py/tramaj/__init__.py` (`__version__`).

1. `cd tramaj-py && python3 -m unittest discover -s tests`, then build the
   sdist and wheel into an empty `dist/`: `python3 -m build`.
2. `python3 -m twine upload dist/*`.
3. Check: <https://pypi.org/project/tramaj/>.

A PyPI version can't be re-uploaded, even after deleting it.

## 7. PureScript registry and Hackage

**`tramaj-purs`, `tramaj-halogen`.** The registry doesn't take a package in
a subdirectory, so they are published from generated copies,
[purescript-tramaj-purs](https://github.com/lucasdicioccio/purescript-tramaj-purs)
and [purescript-tramaj-halogen](https://github.com/lucasdicioccio/purescript-tramaj-halogen).
Bump `publish.version` in `tramaj/spago.yaml` and `tramaj-halogen/spago.yaml`
in the release PR (a failed or used version can't be reused). After the
merge, `scripts/sync-purs-registry-repos.sh` (dry run by default; `--publish`
with `RELEASE_CONFIRM=yes` commits and tags the copy repos), then
`spago publish` from a clone of each copy repo, `tramaj-purs` first. Needs
spago 1.0 on Node 22.5+. The script's header has the details.

**`tramaj-hs`.** Bump `version` in `tramaj-hs/tramaj-hs.cabal` and add the
`tramaj-hs/CHANGELOG.md` entry in the release PR. After the merge:
`cabal test unit`, `cabal sdist tramaj-hs`, then
`cabal upload --publish <the sdist it printed>` (without `--publish` it is a
candidate, a way to check the page first). Check:
<https://hackage.haskell.org/package/tramaj-hs>.

## 8. Go: `tramaj-go`

A Go module has no registry account and no upload: **the release is the git
tag.** `tramaj-go/go.mod` declares
`module github.com/lucasdicioccio/tramaj/tramaj-go`, the right path for a
module in a subdirectory, and there is no version field to bump.

1. In the release PR: an entry in `tramaj-go/CHANGELOG.md` and in
   `website/src/changelog-tramaj-go.cmark`, the README's
   `go get github.com/lucasdicioccio/tramaj/tramaj-go@vX.Y.Z` line, and
   `go vet ./... && go test ./...` in `tramaj-go/`.
2. After the PR merges, tag the merge commit **with the directory prefix**
   and push the tag:
   ```
   git tag tramaj-go/vX.Y.Z <merge-sha>
   git push github tramaj-go/vX.Y.Z
   ```
   Go finds a subdirectory module only through a tag of that form. A plain
   `vX.Y.Z` or a `tramaj-go-vX.Y.Z` tag, the style the other packages use,
   is not seen by Go.
3. Have the public proxy fetch it, so it shows on pkg.go.dev:
   ```
   GOPROXY=https://proxy.golang.org GOFLAGS=-mod=mod go list -m github.com/lucasdicioccio/tramaj/tramaj-go@vX.Y.Z
   ```
   then check <https://pkg.go.dev/github.com/lucasdicioccio/tramaj/tramaj-go>
   (it can take a few minutes; the "Request" button there also works).

- **A pushed tag is permanent.** proxy.golang.org caches it forever, so a
  bad tag can't be moved, only replaced by a new version (or retracted in
  `go.mod`). Check the sha before pushing.
- Stay on v0.x: v1 is a stability promise, and v2 or later needs `/v2` at
  the end of the module path.
- No credentials beyond push rights on the repository.

The first Go release is v0.3.0, numbered with the other ports of that
release.

## 9. `tramaj-hpdf`: git tags, not Hackage

`tramaj-hpdf` needs the HPDF fork that `cabal.project` pins
(https://github.com/lucasdicioccio/HPDF). Its changes were merged upstream on
2026-11-25, with fixes, in https://github.com/hsyl20/HPDF/pull/26 (which
replaced https://github.com/hsyl20/HPDF/pull/22), but no HPDF release on
Hackage has them yet: the latest, 1.8, is older. A Hackage package can't
depend on a fork, so until such a release, **the release is the git tag**:
consumers pin it with a `source-repository-package` stanza and copy the HPDF
stanza from this repository's `cabal.project` (`tramaj-hpdf/README.md`,
*Releases*).

1. In the release PR: bump `version` in `tramaj-hpdf/tramaj-hpdf.cabal`
   (four components, like `tramaj-hs`), add the `tramaj-hpdf/CHANGELOG.md`
   entry, and update the tag named in `tramaj-hpdf/README.md` (*Releases*)
   and in the README's *Packages* table. If the HPDF pin in `cabal.project`
   changed, the changelog entry says so and gives the new commit: consumers
   copy that stanza, so it is part of the release. Checks:
   `cabal build tramaj-hpdf && cabal test hpdf`.
2. After the merge, tag the merge commit and push the tag:
   ```
   git tag -a tramaj-hpdf-vX.Y.Z.W -m "tramaj-hpdf X.Y.Z.W" <merge-sha>
   git push github tramaj-hpdf-vX.Y.Z.W
   ```
3. Check that a consumer builds from the tag: a scratch project whose
   `cabal.project` has the stanza from `tramaj-hpdf/README.md` with the new
   tag, plus the HPDF stanza, and `build-depends: tramaj-hpdf`.

- **Don't move a pushed tag.** Consumers pin it; a fix is a new version.
- No credentials beyond push rights on the repository.
- When an HPDF release on Hackage has what `tramaj-hpdf` needs, drop the
  fork pin and release `tramaj-hpdf` on Hackage like `tramaj-hs` (§7). The
  merged API is not the fork's: `renderPdfE`, `renderPdfTE` and `buildPdfE`
  replace `pdfByteStringE`, which `Tramaj.Hpdf` calls.

## Credentials

Set up once for the first releases; what each publish needs on the machine
it runs from:

- **crates.io:** an API token (crates.io → Account Settings → API Tokens,
  scoped to `publish-update`), via `cargo login` or `CARGO_REGISTRY_TOKEN`.
- **npm:** `npm login` as an owner of the `@lucasdicioccio` scope, with 2FA
  (npm asks for a one-time code on `npm publish`), or a granular token
  limited to the two packages.
- **PyPI:** an API token scoped to the `tramaj` project, in `~/.pypirc` or as
  `TWINE_USERNAME=__token__` / `TWINE_PASSWORD`.
- **Hackage:** the maintainer account of `tramaj-hs`; `cabal upload` asks
  for it or reads it from the cabal config.
- **PureScript registry:** push rights on the two copy repos; `spago publish`
  authenticates through GitHub.
- **Go, `tramaj-hpdf`:** push rights on this repository.
