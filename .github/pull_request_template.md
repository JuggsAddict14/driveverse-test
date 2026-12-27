## Summary

<!-- What changed, and why? Link the milestone or issue if there is one. -->

## Type

- [ ] Feature milestone (bump MINOR: `1.2.0` → `1.3.0`)
- [ ] Hotfix group (bump PATCH: `1.2.0` → `1.2.1`)
- [ ] Docs / CI / maintenance (no version bump)

## Checklist

- [ ] CI is green (`Core tests` and `iOS build`)
- [ ] `Config/Version.xcconfig` updated via `scripts/set-version.sh` if this is a release
- [ ] No `Secrets.plist`, signing certificates, `Local.xcconfig`, or other personal files committed
- [ ] User-facing changes are noted for the release notes
