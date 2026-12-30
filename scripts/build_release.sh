#!/bin/zsh
# Builds the SIDELOAD configuration (updater, Studio, CarPlay; see STORE.md) as an unsigned IPA (for AltStore / SideStore / SideHub to sign) and a Mac Catalyst app zip into dist/.
set -e
cd "$(dirname "$0")/.."
VERSION=$(grep MARKETING_VERSION project.yml | head -1 | sed 's/.*"\(.*\)".*/\1/')
rm -rf dist build/release && mkdir -p dist
xcodegen generate -q
xcodebuild -project TravelRadio.xcodeproj -scheme TravelRadio -configuration Sideload -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build/release \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build -quiet
mkdir -p build/release/ipa/Payload
cp -R build/release/Build/Products/Sideload-iphoneos/TravelRadio.app build/release/ipa/Payload/
# Sideloaders can't sign the Apple Watch app; it ships only in the App Store build.
rm -rf build/release/ipa/Payload/TravelRadio.app/Watch
(cd build/release/ipa && zip -qry ../../../dist/TravelRadio.ipa Payload)
xcodebuild -project TravelRadio.xcodeproj -scheme TravelRadio -configuration Sideload \
  -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath build/release \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO build -quiet
(cd build/release/Build/Products/Sideload-maccatalyst && ditto -c -k --keepParent TravelRadio.app ../../../../../dist/TravelRadio-Mac.zip)
ls -la dist
echo "Built v$VERSION"
