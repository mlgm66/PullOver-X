#!/bin/bash
set -euo pipefail

scheme=roothide
configuration=RootHide
theos_root="${THEOS:-/opt/theos}"
project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

shopt -s nullglob
projects=("$project_dir"/*.xcodeproj)
[[ "${#projects[@]}" -eq 1 ]] || { printf '脚本所在目录必须包含一个 .xcodeproj\n' >&2; exit 1; }
project="${projects[0]}"
product="$(basename "$project" .xcodeproj)"
inject_path="layout/Library/MobileSubstrate/DynamicLibraries"
preferences_path="layout/Library/PreferenceBundles"
for name in "$product" "${product}Camera"; do
    [[ -f "$project_dir/$inject_path/$name.plist" ]] || { printf '找不到 %s.plist\n' "$name" >&2; exit 1; }
done

work_dir="$(mktemp -d "/tmp/xcode-tweak-$scheme.XXXXXX")"
child_pid=

cleanup() {
    if [[ -n "$child_pid" ]]; then
        kill -TERM "$child_pid" 2>/dev/null || true
        wait "$child_pid" 2>/dev/null || true
    fi
    rm -rf -- "$work_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

run() {
    "$@" &
    child_pid=$!
    local status=0
    wait "$child_pid" || status=$?
    child_pid=
    return "$status"
}

printf '环境：%s\n临时目录：%s\n' "$scheme" "$work_dir"
run xcodebuild -project "$project" -scheme "$product" -configuration "$configuration" \
    -destination 'generic/platform=iOS' -derivedDataPath "$work_dir/DerivedData" \
    "THEOS_ROOT=$theos_root" "CONFIGURATION_BUILD_DIR=$work_dir/products" \
    INDEX_ENABLE_DATA_STORE=NO build

cp -R "$project_dir/Makefile" "$project_dir/control" "$project_dir/layout" "$work_dir/"
for dylib in "$product" "${product}Camera"; do
    cp "$work_dir/products/$dylib.dylib" "$work_dir/$inject_path/"
done

preferences="${product}Preferences"
bundle="$work_dir/$preferences_path/$preferences.bundle"
built_bundle="$work_dir/products/$preferences.bundle"
cp "$built_bundle/$preferences" "$built_bundle/Info.plist" "$bundle/"
if plutil -extract UIRequiredDeviceCapabilities xml1 -o /dev/null "$bundle/Info.plist" 2>/dev/null; then
    plutil -remove UIRequiredDeviceCapabilities "$bundle/Info.plist"
fi
plutil -convert binary1 "$bundle"/*.plist "$bundle"/*.lproj/*.strings

for binary in "$work_dir/$inject_path/$product.dylib" \
    "$work_dir/$inject_path/${product}Camera.dylib" "$bundle/$preferences"; do
    xcrun strip -S "$binary"
done

for artifact in "$work_dir/$inject_path/$product.dylib" \
    "$work_dir/$inject_path/${product}Camera.dylib" "$bundle"; do
    codesign --force --sign - --timestamp=none "$artifact"
    codesign --verify --strict "$artifact"
done

run gmake -C "$work_dir" -j1 package "THEOS=$theos_root" "THEOS_PACKAGE_SCHEME=$scheme" \
    THEOS_PLATFORM_DEB_COMPRESSION_TYPE=gzip THEOS_PACKAGE_BUILDNAME=

packages=("$work_dir"/packages/*.deb)
[[ "${#packages[@]}" -eq 1 ]] || { printf '预期生成一个 .deb\n' >&2; exit 1; }
mkdir -p "$project_dir/packages"
cp "${packages[0]}" "$project_dir/packages/"
printf '打包完成：%s/packages/%s\n' "$project_dir" "${packages[0]##*/}"
