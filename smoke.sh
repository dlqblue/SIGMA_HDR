#!/bin/bash
set -euo pipefail
bin="${1:?请提供应用路径}/Contents/MacOS/sigma-export"
src="${2:-}"
test -x "$bin" || { echo "请指定已构建的应用" >&2; exit 1; }
"$bin" --help | grep -q 'sigma-export'
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
sourceDir="$(cd "$(dirname "$0")" && pwd)"
clang++ -std=c++17 -O2 -mmacosx-version-min=13 -I"$sourceDir" -c "$sourceDir/Bridge.cpp" -o "$tmp/Bridge.o"
ln -s "$(cd "$1/Contents/Resources/Assets" && pwd)" "$tmp/Assets"
swiftc -O -swift-version 5 -target arm64-apple-macosx13 -import-objc-header "$sourceDir/Bridge.h" "$sourceDir/Engine.swift" "$sourceDir/Composition.swift" "$sourceDir/Live.swift" "$sourceDir/PhotoInfo.swift" "$sourceDir/Watermark.swift" "$1/Contents/Resources/Source/SigmaPaths.swift" "$sourceDir/Tests/Framing.swift" "$sourceDir/Tests/Geometry.swift" "$tmp/Bridge.o" "$sourceDir/libturbojpeg.a" -lc++ -o "$tmp/geometry"
if [[ -n "$src" ]]; then
    "$tmp/geometry" "$src"
else
    "$tmp/geometry"
fi
clang++ -std=c++17 -O2 -I"$sourceDir" "$sourceDir/Tests/Optics.cpp" "$sourceDir/libturbojpeg.a" -o "$tmp/contrast"
"$tmp/contrast"
if [[ -z "$src" ]]; then
    echo '几何和镜头柔化测试完成。传入相机直出 HDR JPEG 可继续测试导出。'
    exit 0
fi
cp "$src" "$tmp/input.JPG"
for mode in color mono highlight; do
    args=(--mode "$mode" --cache "$tmp/cache" --output "$tmp/out" -- "$tmp/input.JPG")
    "$bin" "${args[@]}" | grep '新导出 1 张'
    "$bin" "${args[@]}" | grep '快速跳过'
    edit=(--mode "$mode" --strength 40 --ev -0.3 --cache "$tmp/cache" --output "$tmp/edit" -- "$tmp/input.JPG")
    "$bin" "${edit[@]}" | grep '新导出 1 张'
    "$bin" "${edit[@]}" | grep '快速跳过'
    "$bin" --mode "$mode" --ev 0 --strength 0 --cache "$tmp/cache" --output "$tmp/out" -- "$tmp/input.JPG" | grep '快速跳过'
done
"$bin" --cache "$tmp/cache" --output "$tmp/re" -- "$tmp/out" | grep '已是成片 3 个'
for ev in -2.1 2.1 0.01 nan; do
    if "$bin" --ev "$ev" --output "$tmp/bad" --cache "$tmp/cache" -- "$tmp/input.JPG"; then exit 1; fi
done
cmp "$src" "$tmp/input.JPG"
test ! -e "$tmp/re"
"$bin" --watermark studio --paper silver --body fp2 --cache "$tmp/cache" --output "$tmp/frames" -- "$tmp/input.JPG" | grep '新导出 1 张'
"$bin" --watermark studio --paper silver --body fp2 --cache "$tmp/cache" --output "$tmp/frames" -- "$tmp/input.JPG" | grep '快速跳过'
"$bin" --watermark studio --paper silver --body black --cache "$tmp/cache" --output "$tmp/frames" -- "$tmp/input.JPG" | grep '新导出 1 张'
test "$(find "$tmp/frames" -name '*.jpg' | wc -l)" -eq 2
cmp "$src" "$tmp/input.JPG"
printf 'Done\n'
