# Contributing

Thank you for helping. This guide is for people and for AI coding agents. Agents should read [AGENTS.md](AGENTS.md) first.

## Before you start

- Read [ARCHITECTURE.md](ARCHITECTURE.md). Its invariants are binding.
- For a bug or a feature, open an issue first, using one of the forms.
- A wrongly flagged or missing artist usually belongs in the upstream list. The "Wrong match" form explains where to go.
- Follow the [Code of Conduct](https://github.com/joaocarmo/.github/blob/main/CODE_OF_CONDUCT.md).

## Set up

You need a Mac with macOS 26 or later and Xcode 26 or later. Xcode 26 includes `swift format`, so you need no extra tools.[^1] CI uses Xcode 27.2. Use the same version, because `swift format` rules can differ between versions. There is no Xcode project. Open `Package.swift` in Xcode to edit.

```sh
git clone https://github.com/joaocarmo/anti-ai-tunes.git
cd anti-ai-tunes
swift test
scripts/run.sh    # build, sign and open the app
```

`scripts/run.sh` signs with the "Anti-AI Tunes" certificate when your keychain has it (see "One-time signing setup"). Then macOS keeps the app's permissions across rebuilds. Without it, the script signs ad hoc, and macOS asks again after each rebuild.

Start the app only with `scripts/run.sh`. The app needs its bundle for notifications, the menu-bar image and its strings. Started with `swift run AntiAITunes` or with Xcode's Run button, it has no bundle and stops at launch. To debug, start the app with `scripts/run.sh`, then attach Xcode to the `AntiAITunes` process (**Debug › Attach to Process**).

A local build shows the latest tag as its version, with build number 1. A release build always has a higher build number, so macOS prefers an installed release.

The core package also builds and tests on Linux. The app needs macOS.

## Workflow

The app grows in small increments. [ROADMAP.md](ROADMAP.md) lists them in order.

- Each increment is 1 issue with the `increment` label, 1 pull request and 1 release.
- Each increment keeps `main` green. It compiles, keeps package line coverage at 100% and produces a signed build that installs and runs. The build does what the CHANGELOG says, even if that is little.
- Increments that change only docs ship no build.
- Exactly 1 increment issue is open at a time.

### Start here

Read these 3 things before you change anything:

1. [CHANGELOG.md](CHANGELOG.md): what users already have.
2. [ROADMAP.md](ROADMAP.md): what comes next, and the product decisions.
3. The open increment issue: `gh issue list --label increment --state open`, or the Issues tab filtered by `increment`. Build what it describes.

### Work on an increment

1. Create a branch from `main`, for example `inc/v0.2.0-skip`.
2. Make the changes the issue describes, and nothing more.
3. Run the checks in "Definition of done".
4. Open a pull request, fill in the template and add `Closes #<issue number>`.

### Close an increment

1. Merge the pull request.
2. The maintainer publishes the release (see "Releases").
3. Mark the row as Done in ROADMAP.md.
4. Plan the next increment and open its issue with the **Increment** form. Plan it now, with the newest code in hand. This keeps 1 open increment issue.

Bugs and feature requests from the other forms go into ROADMAP.md when they are accepted. A bug that blocks users can become the next increment.

### Commit messages

Use Conventional Commits 1.0.0.[^2] Write the message in American English.

```text
feat(matching): split artists on "feat."
fix(store): keep old rows when a refresh fails
docs: explain the notification cap
```

Common types are `feat`, `fix`, `docs`, `test`, `refactor`, `ci` and `chore`. Mark breaking changes with `!` or a `BREAKING CHANGE:` footer.

## Definition of done

A change is done when all of these pass:

- [ ] `swift format lint --strict -r Sources Tests App Package.swift`
- [ ] `swift test --enable-code-coverage -Xswiftc -warnings-as-errors`, with package line coverage at 100%
- [ ] `scripts/coverage.sh` passes
- [ ] `swift test --sanitize=thread` and `swift test --sanitize=address` pass
- [ ] The app builds with `scripts/bundle.sh`
- [ ] `gh actions-lock --no-fix` passes, if a workflow changed
- [ ] `lists/registry.json` matches `lists/registry.schema.json`, if either changed
- [ ] Every new branch of logic has a test
- [ ] `CHANGELOG.md` has an `Unreleased` entry for user-visible changes[^3]
- [ ] `ARCHITECTURE.md` is updated if an invariant or a boundary changed
- [ ] The README is updated if users see a change
- [ ] Every new string users see is translated: a core string has an `en-GB` and a `pt-PT` entry, and an `App/` literal a `pt-PT` entry (see ARCHITECTURE.md › Localisation)
- [ ] UI changes follow Apple's Human Interface Guidelines, and the PR names the guideline that applies[^13]

CI runs the same checks on every pull request. The `main` ruleset requires its jobs `check` and `lockfile` to pass, and `check` passes only when `test` and `registry` do. CI also passes `--force-resolved-versions` to `swift`, so it fails when `Package.resolved` is out of date. The `registry` job checks the schema and the default registry with `check-jsonschema`. `.github/CODEOWNERS` names the maintainer as owner of every file.

## Code style

- Follow the Swift API Design Guidelines. Their first rule is clarity at the point of use.[^4]
- `swift format` decides layout. Its settings are in `.swift-format`.[^1]
- Mark `public` only what `App/` uses. Everything else keeps the default, `internal`.[^11]
- Every `public` declaration has a doc comment. It starts with a one-sentence summary: an initializer "Creates…", a function says what it does or returns, anything else says what it is. `swift format lint` checks both rules.[^4]
- Other comments explain why, never what. Leave ticket numbers and dates out of code.
- Name things by their role, so the call site reads clearly. Use a method or property when the call has an obvious `self`. Otherwise, use a function in a caseless `enum`.[^4]
- Name Booleans as assertions, such as `isMatch`. Name methods without side effects as nouns or with `-ed`/`-ing`, such as `sorted()`. Avoid abbreviations.[^4]
- State can change across `await`. Keep each read-modify-write between 2 `await`s.[^12]
- Code, identifiers and code comments use American English.

## Writing style

These rules apply to docs, PR descriptions and issues.

- Use British English.
- Write one idea per sentence.[^5] Aim for 15 to 20 words at most.[^6]
- Prefer common words. Use a technical term when it is the precise one.
- Use commas, colons or brackets in place of em dashes.
- Cite sources as GitHub footnotes, defined at the bottom of the file.[^7]

## For AI coding agents

- Run every check in "Definition of done". Report what you ran and the result.
- Say in the PR that an agent helped, and which one.
- Claude Code reads `AGENTS.md` when the repo has no `CLAUDE.md`.[^8] A personal `CLAUDE.local.md` turns that off. If you need one, set **Project instructions** to `claude-md-and-agents-md` in `/config`.

## Repository settings (maintainers)

These settings live on GitHub. Update this list when one changes.

- **Shared standard:** [joaocarmo/.github](https://github.com/joaocarmo/.github) holds the settings and the ruleset, and a script that applies them.
- **`main` ruleset:** no deletion and no force push. Commits must be signed and the history linear. Changes need a pull request that passes the checks `check` and `lockfile`. Squash is the only merge method. Nobody can bypass the ruleset.
- **Why no required approval:** only the maintainer has write access, so only the maintainer can merge. GitHub does not let authors approve their own pull requests, and agents open pull requests under the maintainer's account.
- **Dependabot:** auto-merge is on for the repository. `.github/workflows/dependabot-auto-merge.yml` turns it on for Dependabot's minor and patch Swift updates, so GitHub merges them when the checks pass. The maintainer merges major updates by hand. Dependabot waits 7 days before it suggests a new version. The maintainer merges updates to GitHub Actions by hand, because actions run in the release job, which signs the app and which CI does not run. Automatic merges start no CI run on `main`, because GitHub starts no workflows for events from the workflow's own token.[^14] The release workflow runs CI again. Read the merged updates before you tag a release.
- **Releases:** immutable. See "Releases" below.
- **CodeQL:** GitHub's default setup scans the workflows. It does not scan Swift, because it offers no choice of Xcode version.
- **Actions:** the Require lockfile policy is on. Workflows run only with `actions.lock` entries.
- **Security:** private vulnerability reporting is on. `SECURITY.md` and the Code of Conduct depend on it.
- **Moderation:** reported content should be accepted from contributors (Settings › Moderation options).
- **Labels:** `increment`, `wrong-match`, plus GitHub's defaults.
- **Secrets:** the `release` environment holds `SIGNING_CERT_P12_BASE64` and `SIGNING_CERT_PASSWORD` (see "One-time signing setup"). Only `v*` tags can use it.

## Releases (maintainers)

The project uses Semantic Versioning 2.0.0.[^9]

1. Move the `Unreleased` entries in `CHANGELOG.md` under a new version heading with today's date (`YYYY-MM-DD`), and merge that change.
2. Tag the squashed commit on `main` and push the tag: `git tag -s -m vX.Y.Z vX.Y.Z && git push origin vX.Y.Z`.
3. The release workflow tests, signs and zips the app. It creates a **draft** release with the zip, its SHA-256 and notes from the CHANGELOG section.
4. Review the draft and publish it.

Releases are immutable once published.[^10] Their assets and tag can never change, and a tag name can never be reused. Publish a draft only when it has its assets. A broken release needs a new patch version.

### One-time signing setup

Releases are signed with one self-signed certificate, so macOS keeps user permissions across updates.

1. On a Mac, open Keychain Access › Certificate Assistant › Create a Certificate.
2. Name it exactly **Anti-AI Tunes**. The release workflow and `scripts/run.sh` look for this name.
3. Set the type to **Code Signing**. Tick **Let me override defaults** and set the validity to 3650 days (10 years).
4. Export the certificate and its key as a `.p12` file with a password.
5. Add 2 secrets to the `release` environment (Settings › Environments): `SIGNING_CERT_P12_BASE64` (the output of `base64 -i cert.p12`) and `SIGNING_CERT_PASSWORD`.
6. Delete the exported `.p12` file. Never commit it. The certificate stays in your keychain for local builds.

[^1]: swiftlang, "swift-format", section "Included in the Swift Toolchain". <https://github.com/swiftlang/swift-format>
[^2]: Conventional Commits 1.0.0. <https://www.conventionalcommits.org/en/v1.0.0/>
[^3]: Keep a Changelog 1.1.0. <https://keepachangelog.com/en/1.1.0/>
[^4]: Swift.org, "API Design Guidelines". <https://www.swift.org/documentation/api-design-guidelines/>
[^5]: Digital.gov, "Clear and short". <https://digital.gov/guides/plain-language/writing/clear-short>
[^6]: Publications Office of the European Union, "Plain language guidelines". <https://op.europa.eu/documents/d/accessibility/accessible-publishing-plain-language-guidelines>
[^7]: GitHub Docs, "Basic writing and formatting syntax", section "Footnotes". <https://docs.github.com/en/get-started/writing-on-github/getting-started-with-writing-and-formatting-on-github/basic-writing-and-formatting-syntax>
[^8]: Claude Code docs, "How Claude remembers your project", section "AGENTS.md". <https://code.claude.com/docs/en/memory>
[^9]: Semantic Versioning 2.0.0. <https://semver.org/spec/v2.0.0.html>
[^10]: GitHub Docs, "Immutable releases". <https://docs.github.com/en/code-security/supply-chain-security/understanding-your-software-supply-chain/immutable-releases>
[^11]: The Swift Programming Language, "Access Control", section "Access Levels for Frameworks". <https://docs.swift.org/swift-book/documentation/the-swift-programming-language/accesscontrol/>
[^12]: Swift Migration Guide, "Data Race Safety", section "Atomicity". <https://www.swift.org/migration/documentation/swift-6-concurrency-migration-guide/dataracesafety/>
[^13]: Apple, Human Interface Guidelines. <https://developer.apple.com/design/human-interface-guidelines/>
[^14]: GitHub Docs, "GITHUB_TOKEN". <https://docs.github.com/en/actions/concepts/security/github_token>
