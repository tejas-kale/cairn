# CI on GitHub Actions

`.github/workflows/ci.yml` runs the tests and unsigned Mac app build. `.github/workflows/testflight.yml` ships `main`
to TestFlight every night (below). `scripts/release.sh` on the Mac still works for an ad-hoc build in between.

| When | What |
|---|---|
| Push to `main`, every pull request, or by hand (Actions > CI > Run workflow). Changes that only touch `*.md`, `docs/` or `.scratch/` are skipped. | On `xcode-27`: `swift test` in `Packages/CairnCore` for macOS, `xcodebuild test -scheme CairnCore-Package` on an iPhone simulator, `xcodegen generate`, then unsigned builds (`CODE_SIGNING_ALLOWED=NO`) of the Mac app `Cairn` (placeholder `TMDB_API_KEY`) and of the iPhone app `CairniPhone` for the simulator. CI does not archive or upload. |

## Nightly TestFlight

`.github/workflows/testflight.yml` runs at 02:41 UTC. If `main` has moved since the last successful run, it runs
`swift test` in `Packages/CairnCore`, writes `Config/Local.xcconfig` with `TMDB_API_KEY`, then runs
`scripts/release.sh --platform mac`, then `--platform ios`, both with build number `1000 + GITHUB_RUN_NUMBER`. The
iPhone step runs even when the Mac step failed, so one platform's problem doesn't hold back the other.
Actions > TestFlight > Run workflow ships `main` at once, changed or not.

Signing: CI has no Apple ID, so `CI_SIGNING=manual` makes `scripts/release.sh` sign with the distribution identity from
a throwaway keychain and the App Store profiles committed in `Config/profiles/`, using the App Store Connect API key
only to validate and upload.

| Thing | Where | Renew |
|---|---|---|
| Apple Distribution and Mac Installer Distribution certificates, exported together as one `.p12` | secrets `DIST_P12` (base64) and `DIST_P12_PASSWORD` | yearly |
| Two App Store profiles (macOS): `com.tejaskale.cairn` and `com.tejaskale.cairn.ShareExtension` | `Config/profiles/*.provisionprofile` | yearly, or when the certificate or a capability changes |
| One App Store profile (iOS): `com.tejaskale.cairn`, with iCloud (container `iCloud.com.tejaskale.cairn`) | `Config/profiles/*.mobileprovision` | yearly, or when the certificate or a capability changes |
| App Store Connect API key (App Manager role, CI-only) | secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` | when revoked |
| TMDB API key | secret `TMDB_API_KEY` | when rotated |

Secrets live in the `testflight` environment (Settings > Environments), restricted to `main`.

Ad-hoc builds from the Mac: `scripts/release.sh` ships the Mac app, then `scripts/release.sh --platform ios
--keep-build` ships the iPhone app under the same number. After the first nightly CI upload, set
`CURRENT_PROJECT_VERSION` in `project.yml` above the latest CI build number before running `scripts/release.sh`
locally, or App Store Connect rejects the upload as a duplicate.

## Merge gate

`.github/workflows/merge-gate.yml` sets a commit status named `merge-gate` on every PR; the `protect-main` ruleset
requires it. Every PR event runs `.github/workflows/pr-event.yml`; when it or CI finishes, `merge-gate` starts through
`workflow_run`, which always runs `.github/scripts/merge-gate.sh` from `main`, never code from the PR.

| PR | `merge-gate` |
|---|---|
| Any branch other than `agent/<agent>/issue-<n>` | success within a minute: merge by hand |
| From a fork | none (`workflow_run` gets no PR for forks): land with the command below |
| `agent/…` without `review-addressed` | pending |
| `agent/…` with `review-addressed` | squash-merges when review trail, paths, and CI pass; otherwise failure, `needs-human`, and an @-mention |

To land a PR the gate stopped, after reading it: `gh workflow run merge-gate -R tejas-kale/cairn -f pr=<n>`.
