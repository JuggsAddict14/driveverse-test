# DriveVerse workspace

This folder is the local workspace for the DriveVerse fork. The GitHub project itself lives in [`audit-repo/`](audit-repo/); everything else here is working material and is **not** uploaded to GitHub.

## Folder map

| Path | Purpose |
| --- | --- |
| `audit-repo/` | The actual git checkout of `JuggsAddict14/driveverse-test` (working branch `Alternate-UX`). All code, config and workflow edits happen here. |
| `exports/pending/` | Files currently waiting to be applied to `Alternate-UX` (for example, the runner fix workflow files). |
| `exports/releases/` | Snapshots and patches for the current release (`v1.2.0` setup and full source snapshot). |
| `exports/archive/` | Superseded exports kept for reference. |
| `research/` | Background material only — App Store pages, Codemagic notes, IPA inspection output. Never upload these to the repo. |

## Keeping it tidy

- **Only `audit-repo/` maps to GitHub.** Changes in `research/` or `exports/` never belong in the repository.
- **Pending work goes in `exports/pending/`.** After it has been applied to `Alternate-UX`, move it to `exports/releases/` (if it is part of a release) or `exports/archive/` (if superseded).
- **One-off downloads and scratch notes go in `research/<topic>/`**, not the workspace root or the repo root.
- **The repo root itself stays lean.** In `audit-repo/`, source lives under `DriveVerse/`, `DriveVerseWidgets/`, and `DriveVerseTests/`; build settings under `Config/`; scripts under `scripts/`; automation under `.github/`. Do not add loose source files at the repo root — browser uploads should preserve folder paths, so prefer a git push or a patch/ZIP with full paths.
- Don't create files directly in this workspace root or in `audit-repo/` unless they are new project files that need to be committed.
