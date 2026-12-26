#!/bin/zsh
# Builds an unsigned IPA (for AltStore / SideStore / SideHub to sign) and a Mac Catalyst app zip into dist/.
set -e
cd "$(dirname "$0")/.."
VERSION=$(grep MARKETING_VERSION project.yml | head -1 | sed 's/.*"\(.*\)".*/\1/')
rm -rf dist build/release && mkdir -p dist
xcodegen generate -q
xcodebuild -project TravelRadio.xcodeproj -scheme TravelRadio -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build/release \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build -quiet
mkdir -p build/release/ipa/Payload
cp -R build/release/Build/Products/Release-iphoneos/TravelRadio.app build/release/ipa/Payload/
(cd build/release/ipa && zip -qry ../../../dist/TravelRadio.ipa Payload)
xcodebuild -project TravelRadio.xcodeproj -scheme TravelRadio -configuration Release \
  -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath build/release \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO build -quiet
(cd build/release/Build/Products/Release-maccatalyst && ditto -c -k --keepParent TravelRadio.app ../../../../../dist/TravelRadio-Mac.zip)
ls -la dist
echo "Built v$VERSION"
