#!/bin/bash
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
dest="${1:-$src/dist}"
art="$src/LocalArt"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
if [[ $# == 3 && "$2" == "--local" ]]; then
    art="$(cd "$3" && pwd)"
elif [[ $# == 3 && "$2" == "--app" ]]; then
    # Read only the artwork from a local 4.8.3 bundle. Never launch the app.
    resources="$3/Contents/Resources"
    art="$temp/LocalArt"
    mkdir -p "$art/Assets"
    cp "$resources/Source/SigmaPaths.swift" "$art/"
    cp "$resources"/Assets/{BF-Black.jpg,BF-Silver.jpg,FP2.jpg} "$art/Assets/"
    cp "$src/Docs/ASSETS.txt" "$art/Assets/Source.txt"
    # Verify the exact data that will be compiled, including the generated paths.
    (cd "$art" && /usr/bin/shasum -a 256 -c - <<'CHECKSUMS'
de13ed7c2737d78e96971fb8f2b46a67cb3313be57edf553e971326abf87c5fd  SigmaPaths.swift
3db30595367f3aebaf13d809faf82b4d7d681ec4c9ea629c386145b20c267d44  Assets/BF-Black.jpg
b786eb91295df34a308900e2374767e26fd7c29ad92dd613a027785d23d7e268  Assets/BF-Silver.jpg
2f5cad7c7cc2a86b8322d8ee547c0e1dbe249bd3421e2a1f34c5d7a085214d80  Assets/FP2.jpg
CHECKSUMS
    )
elif (( $# > 1 )); then
    echo "用法  bash build.sh [输出目录 [--app 4.8.3应用路径 | --local 本地素材目录]]" >&2
    exit 2
fi
for file in SigmaPaths.swift Assets/{BF-Black.jpg,BF-Silver.jpg,FP2.jpg,Source.txt}; do
    test -f "$art/$file" || { echo "缺少 $art/$file，请参照 Docs/DEVELOPMENT.md 指定 --app 或 --local。" >&2; exit 1; }
done
mkdir -p "$dest"
dest="$(cd "$dest" && pwd)"
cd "$src"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
name="Sigma HDR $version"
final="$dest/$name.app"
if [[ -e "$final" || -L "$final" ]]; then echo "已存在 $final，请使用空目录。" >&2; exit 1; fi
app="$temp/$name.app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res"
native=Sources/Native
jpeg=ThirdParty/libjpeg-turbo
clang++ -std=c++17 -O3 -arch arm64 -mmacosx-version-min=13.0 \
    -I"$jpeg" -c "$native/Bridge.cpp" -o "$temp/Bridge.o"
swiftc -O -whole-module-optimization -swift-version 5 -target arm64-apple-macosx13.0 \
    -import-objc-header "$native/Bridge.h" Sources/*/*.swift "$art/SigmaPaths.swift" \
    "$temp/Bridge.o" "$jpeg/libturbojpeg.a" -lc++ -o "$app/Contents/MacOS/SigmaHDR"
ln -s SigmaHDR "$app/Contents/MacOS/sigma-export"
cp Resources/Info.plist "$app/Contents/"
cp Resources/GainMap.icns "$jpeg/ThirdPartyNotices.txt" Docs/使用说明.txt Docs/ASSETS.txt "$res/"
mkdir "$res/Assets" "$res/Source"
cp "$art"/Assets/{BF-Black.jpg,BF-Silver.jpg,FP2.jpg,Source.txt} "$res/Assets/"
# Preserve the generated outlines for rebuilding with --app.
cp "$art/SigmaPaths.swift" "$res/Source/"
xattr -dr com.apple.FinderInfo "$app" 2>/dev/null || true
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep "$app"
ditto --norsrc --noextattr --noacl "$app" "$final"
# Finder may create FinderInfo on the destination while copying to iCloud.
xattr -dr com.apple.FinderInfo "$final" 2>/dev/null || true
codesign --verify --deep --strict "$final"
