# Contributing

Bug reports, fixes and focused features are welcome. This is a small project reviewed by one person in their spare time, so please read this before opening a pull request.

By contributing, you agree to license your contributions under the [MIT License](../LICENSE).

## Pull requests

- **Discuss first.** For anything larger than a small bug fix, open an issue describing the problem and your intended approach before writing code. Unannounced large PRs may be closed.
- **One change per PR.** Don't bundle a fix with refactoring, reformatting, renames or dependency updates.
- **You are the author.** You may use AI tools, but you must have read, built and run everything you submit, and be able to explain any line of it. PRs that look like unreviewed generated output — speculative refactors, invented APIs, comments that restate the code, tests that assert nothing, descriptions that don't match the diff — will be closed without a detailed review.
- **Show that it works.** Add regression tests for changed behavior, run the checks under [Validation](#validation), and state in the PR which manual checks you ran and on which macOS version. Screenshots help for visual changes.
- **Follow the rules below.** In particular: never re-serialize Markdown, preserve bytes, keep undo and IME intact, and treat content as untrusted.
- **Security issues:** don't open a public issue; use GitHub's private vulnerability reporting for this repository.

## Setup

Install Xcode 27 (Swift 6.4), XcodeGen, and Rust through rustup. The app targets macOS 14 or later on Apple silicon only.

```sh
brew install xcodegen rustup
rustup-init -y
xcodegen generate
open MarkdownBrowser.xcodeproj
```

The Xcode project is generated and ignored. Edit `project.yml`, not the project. Regenerate after adding, removing or renaming files. Xcode resolves the pinned SwiftMath package automatically. CI installs a checksum-verified XcodeGen release rather than the current Homebrew formula.

## Architecture

- **Windows**: AppKit window controllers host SwiftUI, providing native tabs, close prompts and focus events.
- **Workspace**: owns navigation, the selected document, search/find state and security-scoped access. Its `NativeEditorHost` is the only editor implementation.
- **Sidebar**: an `NSOutlineView` over a shared, lazy `FileTree`. Keep large folders lazy; do not replace this with a fully materialized SwiftUI list. The filter uses a debounced, cancellable stream and retains only its best matches.
- **OpenDocument**: owns encoding, BOM, line separator, disk fingerprint, recovery text and saving. It requests a revision-tagged snapshot from `DocumentEditor` and acknowledges exactly the version written.
- **NativeEditorHost**: one editable `NSTextView` with TextKit 1, native undo and IME. It coordinates source styling, Rust-backed find/replace and in-place rendering. Command-click follows links; plain clicks reveal editable source.
- **NativeLivePreview**: TextKit 1's public glyph delegate conceals inactive source ranges without replacing characters or inserting attachments. Native SwiftUI block views occupy reserved layout rectangles; only nearby views are instantiated. Selection reveals the active block, and inline delimiters reveal when the selection touches their construct. A caret placed by opening a file or following an anchor rests: its block stays rendered until the user moves the selection, clicks or edits. Command-U removes concealment and embedded views without replacing the editor.
- **NativeMarkdown**: Comrak source ranges, resolved links, headings and styling. After edits, parsing is debounced on a background task; obsolete results are discarded by revision. Only changed style ranges are applied; styles after an edit are compared at their shifted offsets, so they are left alone. This is not an incremental parser.
- **NativePreview**: the native SwiftUI rendering tree embedded in the editor, not a second pane. Tables, task lists, disclosure groups and media use native controls. Task toggles edit only the original checkbox symbol through the editor's undo path. SwiftMath draws math; Rust renders Mermaid to SVG and rasterizes SVG with resvg. Failed diagrams retain source and show an error; failed math retains source and logs the error.
- **Native core**: `native/mdb-core` provides parsing, sanitizing, syntax highlighting, diagrams and ECMAScript-compatible search through UniFFI. `native/build.sh` builds for `aarch64-apple-darwin` and generates ignored Swift bindings. Unchanged builds are hash-stamped.
- **Search**: the find bar, Find in Files and the sidebar filter's regex mode share `SearchEngine` and Rust `regress`. `goldens/search.json` defines the search conformance corpus replayed by both Rust and Swift tests.

Rendered inline labels use read-only `NSTextView` instances for character-level link hit testing, including Command/Shift modifiers. Their attributed text and math attachments are display-only; they never enter the editable document's text storage.

Rendered text positions map through parser leaves to original UTF-16 offsets, including hidden Markdown markers, Unicode, entities and code fences. Align transformed text only within its parser leaf, never by searching the document for a repeated label. Tight list items hold their inline nodes directly under `li`, so each inline run maps through the item's own parser paragraph; a run that does not match keeps the enclosing-block fallback. Selection uses the source editor's word/paragraph boundaries and window event tracking. Keep the clicked row pinned across deferred native-view measurements; release the pin on edits, navigation or user scrolling. Glyph concealment changes must invalidate layout as well as glyphs.

Raw HTML provenance is added to a rendering copy before sanitization. Provenance attributes carry a per-render random suffix and are the only `data-` attributes the sanitizer keeps besides `data-math-style`; never trust document-provided `data-sourcepos` or origin IDs. Exact HTML text spans retain original UTF-16 ranges, including CRLF and entities. When parser literals cannot be aligned with their original range, retain block-level editing rather than guess. The controller validates every mapped edit against its current enclosing block and applies pending source shifts.

Keep line-fragment block lookup indexed, not a scan of all document blocks per line. Invalidate only changed glyph/layout ranges when measured heights change. Concealed source backgrounds must not paint behind rendered widgets; the nonisolated TextKit drawing hook reads a lock-protected concealment snapshot.

The native build phase declares the generated Swift/C/modulemap and Rust archive as outputs. Keep these declarations: Xcode must regenerate bindings before Swift dependency scanning/compilation, or an API change can link stale Swift bindings to a new archive and crash on UniFFI's checksum check.

## Rules worth knowing

**Never re-serialize Markdown.** The document is raw source. Parsing and rendering consume copies; they must never print an AST back into the editor or into a saved file.

**Preserve bytes.** `TextCodec` retains encoding and BOM. Typed, pasted, dropped and committed IME text use the document's line separator. Untouched text, including mixed line endings, stays unchanged. The one exception: a Latin-1 file is saved as UTF-8 (without BOM) once it contains a character Latin-1 cannot represent (above U+00FF), which rewrites its other non-ASCII bytes.

**Keep undo and composition intact.** Programmatic edits must use the editor's `shouldChangeText`/text storage/`didChangeText` path. Styling changes attributes, not characters, and is deferred during marked-text composition.

**Treat content as untrusted.** Rust HTML is sanitized with ammonia before Swift sees it. The preview is not a browser: scripts, event handlers and CSS do not run. Local resources must pass `PathPolicy`, resolving traversal and symlinks, before loading. SVG image resolvers cannot load external resources. AVFoundation external references are forbidden. Only HTTP, HTTPS and mail links leave the app.

**Bound rendering.** Preview/highlighting stops above 5 MB; images are bounded by encoded size and decoded pixel count; diagram and SVG inputs and raster dimensions are bounded. Surface failures visibly or through the preview logger, not silent success-shaped results.

**Swift concurrency.** The app defaults to main-actor isolation. Pure values used in background tasks must be `nonisolated` and `Sendable`. Do not parse, highlight code or render diagrams on each keystroke on the main actor.

**Dependencies.** Reuse the existing libraries. Review the Cargo lockfile and exact SwiftPM version when updating dependencies. Keep rendering and build dependencies native.

Syntax highlighting uses syntect with `two-face`'s bat-curated grammars; syntect's default set omits Swift and TypeScript. Keep `syntect-fancy` aligned with syntect's pure-Rust regex backend. Tests check actual native token colors in both appearances, not just successful highlighting calls.

When updating `two-face`, regenerate the bundled [syntax notices](../MarkdownBrowser/Resources/Syntax-Notices.txt) using the updated crate's `LICENSE-MIT`:

```sh
cargo run --locked --manifest-path native/Cargo.toml --example syntax_notices -- /path/to/two-face/LICENSE-MIT > MarkdownBrowser/Resources/Syntax-Notices.txt
```

**Third-party notices.** The Rust crates and SwiftMath are statically linked into the app, and Sparkle.framework is embedded in it, so the app bundles their copyright notices and license texts. MPL-2.0 crates (UniFFI, cssparser, selectors, dtoa-short) also list where to get their source. After any `Cargo.lock` change, regenerate the [Rust notices](../MarkdownBrowser/Resources/Rust-Notices.txt) with [cargo-about](https://github.com/EmbarkStudios/cargo-about) (`brew install cargo-about`), configured by [about.toml](../native/about.toml) and [about.hbs](../native/about.hbs):

```sh
cargo about generate --frozen --fail --manifest-path native/mdb-core/Cargo.toml native/about.hbs -o MarkdownBrowser/Resources/Rust-Notices.txt
```

A new dependency license must be added to `accepted` in `about.toml` after review. When updating SwiftMath, update the version, revision and license text in the [SwiftMath notices](../MarkdownBrowser/Resources/SwiftMath-Notices.txt). When updating Sparkle, update its revision in `project.yml`, the tools URL and checksum in `release.yml`, and the [Sparkle notices](../MarkdownBrowser/Resources/Sparkle-Notices.txt).

## Common changes

- **Setting**: add a key/default in `AppSettings`, expose it in `SettingsView`, and apply it to existing editors.
- **Rendered Markdown**: extend the Rust parser/sanitizer and native preview together; preserve source ranges and add focused native tests.
- **File type**: classify it in `FileKind` and choose its viewer in `DocumentArea`.
- **App icon**: run `swift scripts/make-icon.swift` and commit the generated icon PNGs.

## Validation

The VS Code **Build and Run MarkdownBrowser (No Tests)** task generates the project, builds the native app and launches only on success, without running tests. **Build, Test and Run MarkdownBrowser** also tests Rust and runs Swift tests before launching. Swift CI remains manual while the repository is private; the Linux Rust job runs on pushes/PRs.

Dependabot checks Cargo (including indirect dependencies) and GitHub Actions daily, proposing versions at least 3 days old. Its PRs run the Swift tests too; once those, the Rust job and CodeQL pass, `dependabot-release.yml` merges the PR, tags the next patch version and releases it. Updating `two-face` still needs the syntax notices regenerated by hand (see above).

```sh
cargo fmt --manifest-path native/Cargo.toml --check
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets --features mdb-core/bindgen -- -D warnings
cargo test --locked --release --manifest-path native/Cargo.toml
xcodegen generate
xcodebuild -project MarkdownBrowser.xcodeproj -scheme MarkdownBrowser -derivedDataPath build test
```

Swift tests cover byte preservation, source styling, links/anchors, preview controls and layout, scoped HTML/widget source targets, accessibility edit actions, native arrow-key handoff, path permissions, search, saves/conflicts, sidebar navigation and tabs. Light/dark window captures and visible 10k-line timing/RSS reports are recorded as test-result attachments. Rust tests cover parser source ranges, provenance spoofing and HTML text preservation through sanitization, code highlights, diagrams, regex semantics and the recorded search corpus.

Open `Samples/` for the manual checks:

1. Inspect tables, images, alerts, emoji, footnotes, details, math and diagrams in light/dark mode.
2. Click rendered prose, code and table cells to edit at the clicked position. Check double-click, Shift-click, dragging and scroll stability. Toggle a task, undo and save; compare bytes with a copy. Reveal all source with Command-U; resize and scroll through the same editor.
3. Command-click `docs/guide.md#installation` from source and rendered text; test Shift for a new tab and history navigation.
4. Change the file externally, both with and without local edits; check reload/conflict handling.
5. Test real IME composition, drag/drop, VoiceOver and keyboard-only navigation.
6. Run `visibleTenThousandLineEditingReportsFrameAndReparseLatency()` for visible 10k-line layout/draw, debounced-reparse and process RSS measurements. Its three samples are not a percentile benchmark or hardware presentation measurement. The older insertion-only test still excludes display/layout. Use Instruments for sustained typing, retained-memory and large-folder profiling.
7. Test find/replace and Find in Files in each scope, with wrap on/off.
8. Test resource permission requests and root-relative images after changing the sidebar folder.
9. Run `cli/mdb` with the current directory and explicit paths.

Images/diagrams and the Edit Markdown Source context/accessibility actions target their source construct. Unmapped HTML retains an enclosing-block fallback. Math/Mermaid and HTML/CSS support is limited; keep [native architecture and validation](native-architecture.md) and the README honest about limitations. Automated accessibility actions and marked-text tests do not establish live VoiceOver or physical IME parity.

## Releasing

Push a version tag to run tests, build and attach the disk image, the zip and their SHA-256 files:

```sh
git tag v0.2.0 && git push origin v0.2.0
```

A tag pushed by a workflow doesn't trigger this; release it with `gh workflow run release.yml --ref v0.2.0`.

Locally run `scripts/build-release.sh 0.2.0` (`SKIP_TESTS=1` skips tests). Builds are ad-hoc signed, without the hardened runtime, unless `DEVELOPER_ID_APPLICATION` is set. Notarization also needs `NOTARY_PROFILE` or the three `NOTARY_KEY_*`/issuer settings documented in that script; both the app and the disk image are notarized and stapled.

**Updates.** The app updates itself with [Sparkle](https://sparkle-project.org) (`AppUpdater`). After creating the GitHub release, the workflow runs `scripts/publish-appcast.sh`, which adds the zip to `appcast.xml` on the `appcast` branch, the feed URL of Release builds. Tags with a suffix (`v0.2.0-rc1`) go on the `prerelease` channel, which the app offers unless **Include pre-releases** is off. Debug builds have no feed URL, so they never check.

- Sparkle installs an update only if its zip and the appcast are signed with the EdDSA key whose public half is `SUPublicEDKey` in `project.yml`. The workflow signs with the `SPARKLE_ED_PRIVATE_KEY` secret; the maintainer's login keychain holds the key (Sparkle's `generate_keys --account MarkdownBrowser`, `-x` to export it).
- Updates are ordered by `CFBundleVersion`, which the workflow sets to its run number. A local `build-release.sh` uses the commit count instead, so set `BUILD_NUMBER` when building a release locally.
- To test the feed without publishing, set `APPCAST_FILE` (and `DOWNLOAD_URL`) for `publish-appcast.sh`, then point a Release build's `SUFeedURL` user default at a local HTTP server.

`scripts/make-dmg.sh` builds the disk image: the app, an `Applications` symlink and the arrow background from `scripts/make-dmg-background.swift`. It scripts Finder to save the window layout, so it needs a logged-in session and, the first time, permission for your terminal to control Finder.
