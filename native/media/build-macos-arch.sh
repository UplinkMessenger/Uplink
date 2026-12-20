#!/usr/bin/env bash
# Build one slice of libmpv. Keep compiler, pkg-config and CMake lookups inside
# the target SDK and this slice's private prefix, including on Apple Silicon.
set -euo pipefail
arch=$1
work=$PWD
source_dir=$work/source
build=$work/$arch
prefix=$build/prefix
mkdir -p "$prefix"
cd "$build"
export MACOSX_DEPLOYMENT_TARGET=12.0 SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig:$prefix/share/pkgconfig" PKG_CONFIG_PATH=
export CMAKE_PREFIX_PATH="$prefix"
# Apple's SDK provides zlib without a pkg-config file.
mkdir -p "$prefix/lib/pkgconfig"
cat > "$prefix/lib/pkgconfig/zlib.pc" <<EOF
Name: zlib
Description: System zlib
Version: $(awk '/^#define ZLIB_VERSION / {gsub(/"/,"",$3); print $3}' "$SDKROOT/usr/include/zlib.h")
Libs: -lz
EOF
jobs=${JOBS:-6}
cpu=$arch
asm=enabled
extra=()
if [[ $arch == arm64 ]]; then
  cpu=aarch64
elif [[ $arch == x86_64 ]]; then
  asm=disabled
  extra+=(--disable-x86asm)
else
  exit 2
fi
cat > target.ini <<EOF
[binaries]
c = ['clang', '-arch', '$arch', '-mmacosx-version-min=12.0']
cpp = ['clang++', '-arch', '$arch', '-mmacosx-version-min=12.0']
objcpp = ['clang++', '-arch', '$arch', '-mmacosx-version-min=12.0']
objc = ['clang', '-arch', '$arch', '-mmacosx-version-min=12.0']
ar = 'ar'
strip = 'strip'
pkg-config = 'pkg-config'
[properties]
needs_exe_wrapper = true
[host_machine]
system = 'darwin'
cpu_family = '$cpu'
cpu = '$cpu'
endian = 'little'
EOF
meson_build() {
  local pkg=$1
  shift
  [[ ! -f "$pkg/done" ]] || return 0
  meson setup --reconfigure "$pkg" "$source_dir/$pkg" --prefix "$prefix" --libdir lib --cross-file target.ini \
    --buildtype release --default-library static --wrap-mode nofallback -Dauto_features=disabled "$@"
  meson compile -C "$pkg" -j "$jobs"
  meson install -C "$pkg" --no-rebuild
  touch "$pkg/done"
}
cmake_build() {
  local pkg=$1
  shift
  [[ ! -f "$pkg/done" ]] || return 0
  cmake -S "$source_dir/$pkg" -B "$pkg" -G Ninja -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 \
    -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_FIND_FRAMEWORK=LAST "-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local" "$@"
  cmake --build "$pkg" -j "$jobs"
  cmake --install "$pkg"
  touch "$pkg/done"
}

meson_build dav1d -Denable_tools=false -Denable_tests=false -Denable_asm=$([[ $asm == enabled ]] && echo true || echo false)
meson_build libxml2 -Dminimum=true -D{push,reader,sax1,iso8859x,pattern,threads}=enabled
if [[ ! -f ffmpeg/done ]]; then
  mkdir -p ffmpeg
  (
    cd ffmpeg
    "$source_dir/ffmpeg/configure" --prefix="$prefix" --arch="$cpu" --target-os=darwin --enable-cross-compile \
      --cc=clang --cxx=clang++ --extra-cflags="-arch $arch -mmacosx-version-min=12.0 -I$prefix/include" \
      --extra-ldflags="-arch $arch -mmacosx-version-min=12.0 -L$prefix/lib" --pkg-config=pkg-config \
      --disable-autodetect --disable-doc --disable-programs --disable-debug --disable-avdevice \
      --disable-gpl --disable-nonfree --enable-version3 --enable-libxml2 --enable-libdav1d --enable-zlib --enable-bzlib \
      --enable-videotoolbox --enable-audiotoolbox --enable-securetransport --enable-pic \
      "${extra[@]+"${extra[@]}"}"
    make -j "$jobs"
    make install
    touch done
  )
fi
cmake_build libpng -DPNG_FRAMEWORK=OFF -DPNG_SHARED=OFF -DPNG_TESTS=OFF -DPNG_TOOLS=OFF
cmake_build freetype -DFT_DISABLE_HVF=ON -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON -DFT_REQUIRE_PNG=ON
cmake_build uchardet -DBUILD_BINARY=OFF
meson_build fribidi -Ddocs=false -Dbin=false -Dtests=false
meson_build harfbuzz -Dfreetype=enabled -Dcoretext=enabled -D{tests,docs,raster,vector,gpu,subset,utilities}=disabled
meson_build libass -Dcoretext=enabled -Dasm=$asm
meson_build libplacebo -Dopengl=enabled -Dgl-proc-addr=disabled
meson_build mpv --default-library shared -Diconv=enabled -Dzlib=enabled -Dvector=enabled -Dgpl=false -Dcplayer=false -Dlibmpv=true \
  -Dc_link_args=-lc++ -Dcocoa=enabled -Dgl-cocoa=enabled -Dcoreaudio=enabled -Dgl=enabled -Dplain-gl=enabled -Dvideotoolbox-gl=enabled -Duchardet=enabled
otool -L "$prefix/lib/libmpv.dylib"
