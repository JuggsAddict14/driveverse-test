# Contributing and releasing

This is a personal iOS project, but it follows the same branch, review, version, and release conventions a small team would use on GitHub. Everything here works on a **free GitHub account** with a **public repository**.

## Ground rules

- `main` is always the latest released, buildable code. Do not push work directly to it.
- Every change lands through a short-lived branch and a pull request (PR).
- One branch / PR should have one goal. Do not mix unrelated features and fixes.
- Never commit `DriveVerse/Resources/Secrets.plist`, `Config/Local.xcconfig`, signing certificates, provisioning profiles, or IPAs. They are all personal or generated.
- Keep the repo clean: only project files belong here. Do not put workspace exports, research files, zips, patches, or other working material in the repo — especially not in `DriveVerseTests/`, which should contain only Swift test files. Keep local working files in a separate folder outside the clone.
- CI must be green before merging.

## Branch names

| Branch | Use for | Version bump |
| --- | --- | --- |
| `feature/<topic>` or `ux/<topic>` | A goal-aligned milestone (several related features or UX changes) | MINOR: `1.2.0` → `1.3.0` |
| `hotfix/<topic>` | A group of small, related fixes on top of a release | PATCH: `1.2.0` → `1.2.1` → `1.2.2` |
| `chore/<topic>` or `docs/<topic>` | CI, docs, tooling, refactors with no user-facing release | none |

Create feature and hotfix branches from an up-to-date `main`:

```bash
git switch main
git pull --ff-only
git switch -c feature/next-thing
```

Small one-line fixes can be grouped into the next hotfix PR instead of creating a release for every commit.

## Versioning

DriveVerse uses [Semantic Versioning](https://semver.org/) with three parts, tagged on GitHub as `vMAJOR.MINOR.PATCH`:

- **MINOR** — a new milestone or set of coordinated improvements: `1.2.0` → `1.3.0`.
- **PATCH** — a group of small hotfixes: `1.2.0` → `1.2.1` → `1.2.2`.
- **MAJOR** — only for breaking changes or a major rework: `2.0.0`.

The single source of truth is [`Config/Version.xcconfig`](Config/Version.xcconfig):

```text
MARKETING_VERSION = 1.2.0
CURRENT_PROJECT_VERSION = 3
```

- `MARKETING_VERSION` is what Settings shows and what the git tag must match (`v1.2.0`).
- `CURRENT_PROJECT_VERSION` is the build number. It must increase on every release.

Bump it with the helper script (it also increments the build number):

```bash
./scripts/set-version.sh 1.3      # -> MARKETING_VERSION = 1.3.0, build +1
./scripts/set-version.sh 1.2.1    # -> hotfix
```

You can also edit `Config/Version.xcconfig` by hand if you are not at a terminal. Do not bump versions in `project.yml` or the Xcode project; they read this file.

> Two-part input like `1.3` is accepted for convenience and stored as `1.3.0`.

## Everyday change flow

1. Create a branch from `main` (see above).
2. Make the changes and commit in small, clear commits.
3. Push the branch and open a PR into `main`.
4. Wait for **CI** to pass:
   - `Core tests` runs the SwiftPM test suite.
   - `iOS build` builds the app for the iOS Simulator without signing.
5. Merge with **Squash and merge**, then delete the branch.

Write commit messages and PR titles in the [Conventional Commits](https://www.conventionalcommits.org/) style:

- `feat: add per-track lyric delay`
- `fix: keep imported lyrics after track change`
- `docs: explain local lyric import`
- `chore: bump GitHub Actions runner`

The PR template has a short checklist for CI, versioning, and secrets.

## Releasing

Releases are cut from `main` after the release PR is merged.

1. On the release branch, bump the version and commit it:

   ```bash
   ./scripts/set-version.sh 1.3
   git add Config/Version.xcconfig
   git commit -m "chore(release): 1.3.0"
   ```

2. Open the PR into `main`, wait for CI, and squash-merge it.
3. Tag the merged commit on `main` and push the tag:

   ```bash
   git switch main
   git pull --ff-only
   git tag -a v1.3.0 -m "DriveVerse 1.3.0"
   git push origin v1.3.0
   ```

   You can also create the tag in the GitHub UI: **Releases → Draft a new release → Choose a tag → create `v1.3.0` from `main` → Publish release**.

4. The **Build IPA** workflow runs automatically for `v*.*.*` tags:
   - It checks that the tag equals `v` + `MARKETING_VERSION` from `Config/Version.xcconfig`. A mismatch fails the build.
   - It builds an **unsigned** `DriveVerse-<version>.ipa` for `iphoneos`.
   - It uploads the IPA as a workflow artifact and attaches it to the GitHub Release, creating the release with generated notes if one does not already exist.
5. Download the IPA from the Release and sign/install it with your Apple ID and your usual sideloading tool. CI never signs and never stores certificates.

For a hotfix group, branch from `main` as `hotfix/<topic>`, run `./scripts/set-version.sh 1.2.1`, merge the PR, then tag `v1.2.1`. The next hotfix group becomes `1.2.2`.

### Manual builds

The **Build IPA** workflow also has a `Run workflow` button (**Actions → Build IPA → Run workflow → pick a branch**). Manual runs skip the tag check and upload only the workflow artifact. This is useful for testing a branch before tagging a release.

`codemagic.yaml` is still available as a backup cloud build. It calls `xcodebuild` against the same project and therefore picks up `Config/Version.xcconfig` automatically.

## One-time GitHub settings (free account)

These settings live in GitHub, not in the repository, so they are done once by the repo owner:

1. **Keep the repository public.** GitHub-hosted standard runners (including macOS) are free for public repositories. On a private repo, macOS minutes come out of the small free quota.
2. **Allow the release workflow to write releases:** **Settings → Actions → General → Workflow permissions → Read and write permissions**, then save. (The workflow already requests `contents: write`; this toggle makes sure repository policy allows it.)
3. **Optional Spotify secret:** **Settings → Secrets and variables → Actions → New repository secret**, name `SPOTIFY_CLIENT_ID`, value your Spotify app's Client ID. Without it, builds still succeed and Apple Music works; Spotify support needs the real ID.
4. **Protect `main`:** **Settings → Rules → Rulesets → New branch ruleset** (available on public repos with a free account), target `main`, and enable:
   - Require a pull request before merging (0 approvals is fine for a solo owner),
   - Require status checks to pass: `Core tests` and `iOS build`,
   - Block force pushes.
5. **Optional merge hygiene:** **Settings → General → Pull Requests**: allow **Squash merging** and turn off merge commits/rebase merging, so PR titles become clear commit history.

No paid GitHub plan, third-party actions, or external accounts are required.

## What CI does

| Workflow | Trigger | What it does |
| --- | --- | --- |
| `CI` (`.github/workflows/ci.yml`) | PRs, pushes to `main`, manual | Runs `./scripts/test.sh` (core tests) and builds the app for the iOS Simulator without signing. |
| `Build IPA` (`.github/workflows/build-ipa.yml`) | `v*.*.*` tags, manual | Validates the tag/version, builds the unsigned Release IPA, uploads an artifact, and publishes it to the GitHub Release. |

## Local development

The README covers Xcode setup, `Config/Local.xcconfig`, and `Secrets.plist`. In short:

```bash
cp Config/Local.example.xcconfig Config/Local.xcconfig   # fill in DEVELOPMENT_TEAM + BUNDLE_ID_PREFIX
cp DriveVerse/Resources/Secrets.example.plist DriveVerse/Resources/Secrets.plist
./scripts/test.sh                                         # core tests (macOS)
open DriveVerse.xcodeproj                                 # build/run on a device from Xcode
```

No new Swift files means `DriveVerse.xcodeproj` does not need regenerating; if a change adds/removes source files, run `./scripts/generate.sh` (requires `brew install xcodegen`) and commit the updated project.
