#!/bin/bash
# Assemble the shared browser detector as a Safari Web Extension inside the Mac app.
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/build/KillDialog.app"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
archive=$(../browser/build.sh)
unzip -q "$archive" -d "$work/web"
cp .cache/AppIcon.iconset/icon_128x128.png "$work/web/icon128.png"
python3 - "$work/web/manifest.json" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
manifest = json.loads(path.read_text())
manifest["background"] = {"scripts": ["browser-prompts.js", "background.js"]}
manifest["permissions"].remove("privacy")
manifest["icons"] = {"128": "icon128.png"}
for content in manifest["content_scripts"]:
    content.pop("match_origin_as_fallback", None)
path.write_text(json.dumps(manifest, ensure_ascii=False))
PY
project_name=KillDialogWeb
xcrun safari-web-extension-packager "$work/web" --project-location "$work" \
  --app-name "$project_name" --bundle-identifier dev.killdialog.app --swift --macos-only \
  --copy-resources --no-open --no-prompt
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
revision=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Info.plist)
xcodebuild -quiet -project "$work/$project_name/$project_name.xcodeproj" -target "$project_name Extension" \
  -configuration Release CODE_SIGNING_ALLOWED=NO ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  MACOSX_DEPLOYMENT_TARGET=13.0 MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$revision" \
  CONFIGURATION_BUILD_DIR="$work/products" build
plugin="$app/Contents/PlugIns/$project_name Extension.appex"
mkdir -p "$app/Contents/PlugIns"
ditto "$work/products/$project_name Extension.appex" "$plugin"
python3 sign.py --entitlements Safari.entitlements "$plugin"
