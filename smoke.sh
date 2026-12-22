#!/bin/bash
set -euo pipefail
bin="${1:?请提供应用路径}/Contents/MacOS/sigma-export"
src="${2:-}"
test -x "$bin" || { echo "请指定已构建的应用" >&2; exit 1; }
"$bin" --help | grep -q 'sigma-export'
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
sourceDir="$(cd "$(dirname "$0")" && pwd)"
native="$sourceDir/Sources/Native"
jpeg="$sourceDir/ThirdParty/libjpeg-turbo"
clang++ -std=c++17 -O2 -mmacosx-version-min=13 -I"$jpeg" -c "$native/Bridge.cpp" -o "$tmp/Bridge.o"
ln -s "$(cd "$1/Contents/Resources/Assets" && pwd)" "$tmp/Assets"
swiftc -O -swift-version 5 -target arm64-apple-macosx13 -import-objc-header "$native/Bridge.h" \
    "$sourceDir"/Sources/Core/*.swift "$sourceDir/Sources/Preview/Live.swift" \
    "$1/Contents/Resources/Source/SigmaPaths.swift" "$sourceDir"/Tests/*.swift \
    "$tmp/Bridge.o" "$jpeg/libturbojpeg.a" -lc++ -o "$tmp/geometry"
flags=(-std=c++17 -O2 -I"$jpeg" -I"$native")
if [[ "${SANITIZE:-0}" == 1 ]]; then
    flags+=(-g -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer)
fi
for test in ContainerTests Optics; do
    clang++ "${flags[@]}" "$sourceDir/Tests/$test.cpp" "$jpeg/libturbojpeg.a" -o "$tmp/$test"
done
"$tmp/ContainerTests" "$tmp/generated.JPG"
"$tmp/Optics"
src="${src:-$tmp/generated.JPG}"
"$tmp/geometry" "$src"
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
