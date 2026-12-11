## Summary

<!-- What changes and why. One logical change per PR. -->

Closes #

## Type of change

- [ ] Bug fix
- [ ] New feature
- [ ] Documentation
- [ ] Refactor, tests or CI

## Checklist

- [ ] `swift format lint --strict -r Sources Tests App Package.swift` passes
- [ ] `swift test --enable-code-coverage -Xswiftc -warnings-as-errors` passes, with package line coverage at 100%
- [ ] `swift test --sanitize=thread` and `swift test --sanitize=address` pass
- [ ] `scripts/coverage.sh` and `scripts/bundle.sh` pass
- [ ] `CHANGELOG.md` has an `Unreleased` entry (if users see the change)
- [ ] `ARCHITECTURE.md` is updated (if an invariant or boundary changed)
- [ ] UI changes follow Apple's Human Interface Guidelines (if the UI changed)
- [ ] `ROADMAP.md` marks the increment as Done (for an increment PR)
- [ ] The commit messages follow Conventional Commits

## AI assistance

- [ ] An AI coding agent helped with this PR. Agent and model:

<!-- See CONTRIBUTING.md for the definition of done. -->
