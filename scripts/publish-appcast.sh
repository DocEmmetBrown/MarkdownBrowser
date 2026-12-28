#!/bin/bash
# Adds a release's zip to the Sparkle appcast (appcast.xml on the appcast branch) and signs the feed.
# Run after build-release.sh and after the GitHub release exists, so its notes can be embedded.
#
# Needs SPARKLE_ED_PRIVATE_KEY (the key exported by Sparkle's generate_keys -x), SPARKLE_BIN (folder with
# Sparkle's sign_update) and GH_TOKEN with contents: write. Set APPCAST_FILE to update a local file instead
# of the appcast branch, APPCAST_BRANCH to use another branch, and DOWNLOAD_URL to override the archive's
# URL, for testing.
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:?usage: publish-appcast.sh <tag, e.g. v1.2.0 or v1.2.0-rc1>}"
VERSION="${TAG#v}"
REPO="${GH_REPO:-DocEmmetBrown/MarkdownBrowser}"
BRANCH="${APPCAST_BRANCH:-appcast}"
ZIP="dist/MarkdownBrowser-$VERSION.zip"
: "${SPARKLE_ED_PRIVATE_KEY:?}" "${SPARKLE_BIN:?}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

info() {
  unzip -p "$ZIP" MarkdownBrowser.app/Contents/Info.plist | plutil -extract "$1" raw -o - -
}
build="$(info CFBundleVersion)"
minimum_system="$(info LSMinimumSystemVersion)"
signature="$(printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_BIN/sign_update" --ed-key-file - -p "$ZIP")"
length="$(stat -f %z "$ZIP")"
url="${DOWNLOAD_URL:-https://github.com/$REPO/releases/download/$TAG/$(basename "$ZIP")}"

if ! gh release view "$TAG" --repo "$REPO" --json body --jq .body > "$work/notes.md"; then
  echo "warning: no release notes for $TAG" >&2
  : > "$work/notes.md"
fi
prerelease=()
[[ "$VERSION" == *-* ]] && prerelease=(--prerelease)

update() {
  python3 scripts/appcast.py "$1" --version "$VERSION" --build "$build" --url "$url" --length "$length" \
    --ed-signature "$signature" --minimum-system-version "$minimum_system" \
    --release-url "https://github.com/$REPO/releases/tag/$TAG" --releases-url "https://github.com/$REPO/releases" \
    --notes-file "$work/notes.md" ${prerelease[@]+"${prerelease[@]}"}
  printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_BIN/sign_update" --ed-key-file - "$1"
  printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_BIN/sign_update" --ed-key-file - --verify "$1" > /dev/null
}

if [[ -n "${APPCAST_FILE:-}" ]]; then
  update "$APPCAST_FILE"
  echo "Added $VERSION (build $build) to $APPCAST_FILE"
  exit 0
fi

# Creates the appcast branch without history, holding only appcast.xml.
create_branch() {
  local blob tree commit
  blob="$(gh api "repos/$REPO/git/blobs" -f encoding=base64 -f content="$(base64 < "$1")" --jq .sha)"
  tree="$(gh api "repos/$REPO/git/trees" -f 'tree[][path]=appcast.xml' -f 'tree[][mode]=100644' \
    -f 'tree[][type]=blob' -f "tree[][sha]=$blob" --jq .sha)"
  commit="$(gh api "repos/$REPO/git/commits" -f message="Appcast: $VERSION (build $build)" -f tree="$tree" --jq .sha)"
  gh api "repos/$REPO/git/refs" -f ref="refs/heads/$BRANCH" -f sha="$commit" > /dev/null
}

# Retries when another release updates the appcast between reading and writing it.
for attempt in 1 2 3 4 5; do
  rm -f "$work/appcast.xml" "$work/current.json"
  if gh api "repos/$REPO/contents/appcast.xml?ref=$BRANCH" > "$work/current.json" 2> "$work/error"; then
    current_sha="$(jq -r .sha "$work/current.json")"
    jq -r .content "$work/current.json" | base64 -D > "$work/appcast.xml"
  elif grep -q 'HTTP 404' "$work/error"; then
    current_sha=""
  else
    cat "$work/error" >&2
    exit 1
  fi

  update "$work/appcast.xml"

  if [[ -z "$current_sha" ]] && ! gh api "repos/$REPO/branches/$BRANCH" > /dev/null 2>&1; then
    create_branch "$work/appcast.xml" && break
  else
    sha=()
    [[ -n "$current_sha" ]] && sha=(-f sha="$current_sha")
    gh api -X PUT "repos/$REPO/contents/appcast.xml" -f branch="$BRANCH" ${sha[@]+"${sha[@]}"} \
      -f message="Appcast: $VERSION (build $build)" -f content="$(base64 < "$work/appcast.xml")" > /dev/null && break
  fi
  if (( attempt == 5 )); then
    echo "error: could not update the appcast" >&2
    exit 1
  fi
  sleep $((attempt * 5))
done
echo "Published $VERSION (build $build) to the $BRANCH branch's appcast.xml"
