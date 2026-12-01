#!/bin/bash
# Ship the current code everywhere: bump the build number, upload the
# iPhone/iPad build to App Store Connect (TestFlight), notarize the Mac app,
# publish it as a GitHub release (the site's download links to the latest
# one), and point the Homebrew cask at it.
#
#   scripts/release.sh            # everything
#   SKIP_IOS=1 scripts/release.sh # Mac only
#
# Needs: Xcode signed in to the team, xcodegen and gh (logged in, allowed to
# push to sangularvilue/homebrew-tap, which is cloned into apple/build).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APPLE="$ROOT/apple"
TAP="${TAP:-$ROOT/apple/build/homebrew-tap}"
REPO="sangularvilue/DashCards"
BUILD="$APPLE/build/release"
cd "$APPLE"

# 1. Next build number (App Store Connect refuses a number it has seen).
old=$(sed -n 's/.*CURRENT_PROJECT_VERSION: "\([0-9]*\)".*/\1/p' project.yml)
new=$((old + 1))
version=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)".*/\1/p' project.yml)
sed -i '' "s/CURRENT_PROJECT_VERSION: \"$old\"/CURRENT_PROJECT_VERSION: \"$new\"/" project.yml
xcodegen -q
tag="v$version-$new"
echo "Releasing DashCards $version ($new)"
rm -rf "$BUILD" && mkdir -p "$BUILD"

# 2. iPhone and iPad → App Store Connect.
if [ -z "${SKIP_IOS:-}" ]; then
  xcodebuild -project DashCards.xcodeproj -scheme DashCards -destination 'generic/platform=iOS' \
    -archivePath "$BUILD/ios.xcarchive" archive -allowProvisioningUpdates -quiet
  sed 's#<string>export</string>#<string>upload</string>#' ExportOptions.plist > "$BUILD/ios-upload.plist"
  xcodebuild -exportArchive -archivePath "$BUILD/ios.xcarchive" -exportOptionsPlist "$BUILD/ios-upload.plist" \
    -exportPath "$BUILD/ios" -allowProvisioningUpdates | grep -E "Upload succeeded|EXPORT"
fi

# 3. Mac → Developer ID, notarized (Apple can take a few minutes to an hour).
xcodebuild -project DashCards.xcodeproj -scheme DashCards -destination 'generic/platform=macOS' \
  -archivePath "$BUILD/mac.xcarchive" archive -allowProvisioningUpdates -quiet
cat > "$BUILD/mac-devid.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>7722S99HXA</string>
  <key>signingStyle</key><string>automatic</string>
  <key>destination</key><string>upload</string>
</dict></plist>
EOF
xcodebuild -exportArchive -archivePath "$BUILD/mac.xcarchive" -exportOptionsPlist "$BUILD/mac-devid.plist" \
  -exportPath "$BUILD/mac-submit" -allowProvisioningUpdates | grep -E "Upload|EXPORT"
echo "Waiting for notarization…"
for i in $(seq 1 120); do
  if xcodebuild -exportNotarizedApp -archivePath "$BUILD/mac.xcarchive" -exportPath "$BUILD/mac" > "$BUILD/notarize.log" 2>&1; then break; fi
  grep -q "processing" "$BUILD/notarize.log" || { cat "$BUILD/notarize.log"; exit 1; }
  sleep 30
done
spctl -a -vv "$BUILD/mac/DashCards.app" 2>&1 | grep -q "Notarized Developer ID" || { echo "Not notarized"; exit 1; }
# Smoke test: the exact app we're about to ship must start and stay up (catches missing frameworks).
open -n "$BUILD/mac/DashCards.app" --args -libraryFile release-smoke.json
sleep 8
pgrep -f "$BUILD/mac/DashCards.app/Contents/MacOS/DashCards" > /dev/null || { echo "The Mac app doesn't stay open; not releasing"; exit 1; }
pkill -f "$BUILD/mac/DashCards.app/Contents/MacOS/DashCards" || true
zip="DashCards-$version-$new.zip"
ditto -c -k --keepParent "$BUILD/mac/DashCards.app" "$BUILD/$zip"
cp "$BUILD/$zip" "$BUILD/DashCards-mac.zip"
sha=$(shasum -a 256 "$BUILD/$zip" | cut -d' ' -f1)

# Sparkle feed: installed Mac apps check releases/latest/download/appcast.xml and update themselves.
sign_update=$(find "$APPLE/build" -path '*sparkle/Sparkle/bin/sign_update' -type f | head -1)
[ -n "$sign_update" ] || { xcodebuild -resolvePackageDependencies -project DashCards.xcodeproj -scheme DashCards -derivedDataPath "$BUILD/dd" -quiet; sign_update=$(find "$APPLE/build" -path '*sparkle/Sparkle/bin/sign_update' -type f | head -1); }
sig=$("$sign_update" "$BUILD/$zip")   # sparkle:edSignature="…" length="…", from the key in the login keychain
cat > "$BUILD/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>DashCards</title>
    <link>https://dashcards.grannis.xyz/</link>
    <item>
      <title>DashCards $version ($new)</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$new</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/$REPO/releases/download/$tag/$zip" $sig type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF

# 4. Commit the bump and publish the release (the site links to releases/latest).
cd "$ROOT"
git add apple/project.yml
git commit -qm "Release DashCards $version ($new)" || true
git push -q origin HEAD
git push -q origin HEAD:main
gh release create "$tag" "$BUILD/$zip" "$BUILD/DashCards-mac.zip" "$BUILD/appcast.xml" --repo "$REPO" --title "DashCards $version ($new)" \
  --notes "Mac: download DashCards-mac.zip, or \`brew install --cask sangularvilue/tap/dashcards\`. iPhone and iPad: TestFlight build $new." --latest

# 5. Homebrew.
[ -d "$TAP" ] || git clone -q "https://github.com/sangularvilue/homebrew-tap.git" "$TAP"
cd "$TAP" && git pull -q
cat > Casks/dashcards.rb <<EOF
cask "dashcards" do
  version "$version,$new"
  sha256 "$sha"

  url "https://github.com/$REPO/releases/download/v#{version.csv.first}-#{version.csv.second}/DashCards-#{version.csv.first}-#{version.csv.second}.zip"
  name "DashCards"
  desc "Phone-free classroom response cards read by a camera"
  homepage "https://dashcards.grannis.xyz/"

  depends_on macos: :sonoma

  app "DashCards.app"

  zap trash: [
    "~/Library/Containers/xyz.grannis.dashcards",
    "~/Library/Saved Application State/xyz.grannis.dashcards.savedState",
  ]
end
EOF
git add Casks/dashcards.rb
git commit -qm "DashCards $version ($new)"
git push -q
echo "Done: $tag"
