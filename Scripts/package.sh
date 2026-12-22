#!/bin/bash
# Package the verified app with human-readable notices. No network or publishing.
set -euo pipefail
app="${1:?请指定构建完成的应用路径}"
dest="${2:?请指定输出目录}"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
name="Sigma HDR $version"
zip="Sigma-HDR-$version-macOS-arm64.zip"
mkdir -p "$dest"
dest="$(cd "$dest" && pwd)"
for file in "$dest/$zip" "$dest/$zip.sha256"; do
    if [[ -e "$file" || -L "$file" ]]; then
        echo "已存在 $file，请指定新目录。" >&2
        exit 1
    fi
done
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
stage="$temp/$name"
mkdir "$stage"
codesign --verify --deep --strict "$app"
ditto --norsrc --noextattr --noacl "$app" "$stage/$name.app"
cp "$app/Contents/Resources"/{ASSETS.txt,使用说明.txt,ThirdPartyNotices.txt} "$stage/"
cd "$temp"
ditto -c -k --keepParent --norsrc --noextattr --noacl "$name" "$zip"
ditto -x -k "$zip" verify
recovered="verify/$name/$name.app"
codesign --verify --deep --strict "$recovered"
test "$(readlink "$recovered/Contents/MacOS/sigma-export")" = SigmaHDR
diff -qr "$stage" "verify/$name"
shasum -a 256 "$zip" > "$zip.sha256"
cp -n "$zip" "$zip.sha256" "$dest/"
cd "$dest"
shasum -a 256 -c "$zip.sha256"
