#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Use a full Xcode installation even if xcode-select points at CommandLineTools.
if [ -z "${DEVELOPER_DIR:-}" ]; then
  for candidate in /Applications/Xcode.app /Applications/Xcode*.app; do
    if [ -d "$candidate/Contents/Developer" ]; then
      export DEVELOPER_DIR="$candidate/Contents/Developer"
      break
    fi
  done
fi

XCODEGEN="${XCODEGEN:-$ROOT/Tools/xcodegen/bin/xcodegen}"
if [ ! -x "$XCODEGEN" ]; then
  XCODEGEN="$(command -v xcodegen || true)"
fi
if [ -z "${XCODEGEN:-}" ]; then
  echo "error: xcodegen not found. Keep Tools/xcodegen/bin/xcodegen or install xcodegen." >&2
  exit 1
fi

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "error: Xcode is not installed or xcode-select does not point at it." >&2
  echo "       Install Xcode 26.4+ (Xcode 27 recommended) with the iOS 26 SDK," >&2
  echo "       then run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
  exit 1
fi

echo "==> Generating FakeLocation.xcodeproj"
"$XCODEGEN" generate --spec project.yml --project .

DERIVED="$ROOT/build/DerivedData"
BUILD="$ROOT/build"
APP="$DERIVED/Build/Products/Release-iphoneos/Blink.app"
VERSION="$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' project.yml | head -1)"
BUILD_NUMBER="$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' project.yml | head -1)"
IPA_NAME="Blink-${VERSION:-0.0.0}-${BUILD_NUMBER:-0}.ipa"
IPA="$BUILD/$IPA_NAME"

rm -rf "$BUILD/Payload" "$IPA"

echo "==> Building unsigned device app"
xcodebuild \
  -project FakeLocation.xcodeproj \
  -scheme FakeLocation \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  ENABLE_CODE_COVERAGE=NO \
  DEPLOYMENT_POSTPROCESSING=YES \
  build

if [ ! -d "$APP" ]; then
  echo "error: build finished but $APP is missing." >&2
  exit 1
fi

echo "==> Packaging unsigned IPA"
mkdir -p "$BUILD/Payload"
cp -R "$APP" "$BUILD/Payload/"
(cd "$BUILD" && COPYFILE_DISABLE=1 /usr/bin/zip -q -9 -r -y -X "$IPA_NAME" Payload)
rm -rf "$BUILD/Payload"

echo
echo "Done: $IPA"
echo "Import this IPA into SideStore/AltStore; the sideload tool signs it on-device."
