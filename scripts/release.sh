#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
TAP_DIR="${TAP_DIR:-${ROOT:h}/homebrew-tap}"
CASK="$TAP_DIR/Casks/ocleaner.rb"
REPO="Kiennguyen08/ocleaner"
PLIST="$ROOT/Resources/Info.plist"

VERSION="${1:-}"
if [[ ! "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  echo "Usage: scripts/release.sh <major.minor.patch>" >&2
  exit 1
fi
TAG="v$VERSION"

[[ -f "$CASK" ]] || { echo "Cask not found at $CASK (set TAP_DIR)" >&2; exit 1; }
[[ -z "$(git -C "$ROOT" status --porcelain)" ]] || { echo "ocleaner has uncommitted changes" >&2; exit 1; }
[[ -z "$(git -C "$TAP_DIR" status --porcelain)" ]] || { echo "homebrew-tap has uncommitted changes" >&2; exit 1; }
if git -C "$ROOT" rev-parse -q --verify "refs/tags/$TAG" >/dev/null || gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  echo "$TAG already exists" >&2
  exit 1
fi

CURRENT="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")"
if [[ "$CURRENT" != "$VERSION" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $((BUILD + 1))" "$PLIST"
  git -C "$ROOT" add "$PLIST"
  git -C "$ROOT" commit -q -m "Release $TAG"
fi

"$ROOT/scripts/package-dmg.sh"
DMG="$(ls "$ROOT"/build/OCleaner-"$VERSION"-*.dmg | head -1)"
ASSET="${DMG:t}"
SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"

git -C "$ROOT" tag "$TAG"
git -C "$ROOT" push -q origin HEAD "$TAG"
gh release create "$TAG" "$DMG" \
  --repo "$REPO" \
  --title "OCleaner $VERSION" \
  --notes "Install with Homebrew:

\`\`\`sh
brew tap kiennguyen08/tap
brew trust --tap kiennguyen08/tap
brew install --cask ocleaner
\`\`\`

Or download \`$ASSET\` and drag OCleaner to Applications. The app is not notarized: on first launch, open it once, then click **Open Anyway** in System Settings › Privacy & Security."

sed -i '' \
  -e "s/^  version \".*\"/  version \"$VERSION\"/" \
  -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" \
  "$CASK"
git -C "$TAP_DIR" add "$CASK"
git -C "$TAP_DIR" commit -q -m "ocleaner $VERSION"
git -C "$TAP_DIR" push -q

echo "Released $TAG ($ASSET, sha256 $SHA)"
