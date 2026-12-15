#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
arch=${1:?Specify arm64 or x86_64}
case "$arch" in
  arm64) triplet=arm64-osx ;;
  x86_64) triplet=x64-osx ;;
  *) exit 2 ;;
esac
devbox install
# Use the pinned tools with Xcode's native compiler and Apple libtool.
tools="$PWD/.devbox/nix/profile/default"
mkdir -p build/apple-tools
ln -sf /usr/bin/libtool build/apple-tools/libtool
ln -sf "$tools/bin/libtoolize" build/apple-tools/glibtoolize
export PATH="$PWD/build/apple-tools:$tools/bin:$PATH"
export ACLOCAL_PATH="$tools/share/aclocal"
export VCPKG_ROOT="$PWD/dependencies/vcpkg"
export VCPKG_DEFAULT_BINARY_CACHE="$PWD/build/vcpkg-cache"
export VCPKG_FORCE_DOWNLOADED_BINARIES=1
mkdir -p "$VCPKG_DEFAULT_BINARY_CACHE" "build/$arch"
bash "$VCPKG_ROOT/bootstrap-vcpkg.sh" -disableMetrics
(
  cd "build/$arch"
  curl --fail --location --retry 3 --max-time 300 -o molten.tar \
    https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.1/MoltenVK-macos-privateapi.tar
  echo '5e662d77f7f280d9bd692ac5d626831198f404e28b0c8d4d11aac04bff8ff418  molten.tar' | shasum -a 256 -c -
  tar xf molten.tar MoltenVK/LICENSE MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib
)
cmake -S . -B "build/$arch" -G Ninja -DCMAKE_BUILD_TYPE=release \
  -DCMAKE_OSX_ARCHITECTURES="$arch" -DVCPKG_TARGET_TRIPLET="$triplet" \
  -DMACOS_BUNDLE=ON -DENABLE_METAL=ON -DENABLE_VULKAN=ON \
  -DMOLTENVK_PATH="$PWD/build/$arch/MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib"
cmake --build "build/$arch" --parallel "$(sysctl -n hw.logicalcpu)"
stage=$(mktemp -d "$PWD/build/$arch/package.XXXXXX")
app="$stage/Cemu.app"
ditto bin/Cemu_release.app "$app"
mv "$app/Contents/MacOS/Cemu_release" "$app/Contents/MacOS/Cemu"
sed -i '' 's/Cemu_release/Cemu/g' "$app/Contents/Info.plist"
notices="$app/Contents/Resources/Licenses"
mkdir -p "$notices"
cp LICENSE.txt "$notices/Cemu.txt"
cp "build/$arch/MoltenVK/LICENSE" "$notices/MoltenVK.txt"
ditto dependencies/Vulkan-Headers/LICENSES "$notices/Vulkan-Headers"
for file in "build/$arch/vcpkg_installed/$triplet/share/"*/copyright; do
  cp "$file" "$notices/$(basename "$(dirname "$file")").txt"
done
for dep in cubeb imgui metal-cpp Vulkan-Headers xbyak_aarch64 ZArchive; do
  for file in dependencies/"$dep"/LICENSE*; do
    if [[ -f "$file" ]]; then cp "$file" "$notices/$dep-$(basename "$file")"; fi
  done
done
codesign --force --deep --sign - --entitlements src/resource/cemu.macos.entitlements --options runtime "$app"
codesign --verify --deep --strict "$app"
for file in "$app/Contents/MacOS/Cemu" "$app/Contents/Frameworks/"*.dylib; do
  lipo -verify_arch "$arch" "$file"
done
image="bin/Cemu-macOS-$arch.dmg"
hdiutil create -ov -volname Cemu -fs HFS+ -format UDZO -srcfolder "$stage" "$image"
hdiutil verify "$image"
