#!/usr/bin/env bash
# Build exactly the two shared objects used by media_kit for one Android ABI.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
abi=$1
ndk=$2
out=$3
jobs=${JOBS:-5}
src="$PWD/source"
prefix="$PWD/$abi/prefix"
mkdir -p "$prefix" "$out"
cd "$abi"
case "$abi" in
  arm64-v8a) triple=aarch64-linux-android; cpu=aarch64 ;;
  armeabi-v7a) triple=armv7a-linux-androideabi; cpu=arm ;;
  x86_64) triple=x86_64-linux-android; cpu=x86_64 ;;
  x86) triple=i686-linux-android; cpu=x86 ;;
  *) exit 2 ;;
esac
toolchains=("$ndk"/toolchains/llvm/prebuilt/*/bin)
export PATH="${toolchains[0]}:$PATH" PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" PKG_CONFIG_PATH=
cc=${triple}24-clang
cxx=${cc}++
command -v "$cc"
cat > cross.ini <<EOF
[binaries]
c = '$cc'
cpp = '$cxx'
ar = 'llvm-ar'
nm = 'llvm-nm'
strip = 'llvm-strip'
pkg-config = 'pkg-config'
[properties]
needs_exe_wrapper = true
[host_machine]
system = 'android'
cpu_family = '$cpu'
cpu = '$cpu'
endian = 'little'
[built-in options]
c_link_args = ['-Wl,-z,max-page-size=16384', '-Wl,--exclude-libs,ALL']
cpp_link_args = ['-Wl,-z,max-page-size=16384', '-static-libstdc++']
EOF
build_library() {
  local pkg=$1
  shift
  [[ ! -f "$pkg/done" ]] || return 0
  meson setup "$pkg" "$src/$pkg" --prefix "$prefix" --libdir lib --cross-file cross.ini \
    --buildtype release --default-library static --wrap-mode nofallback -Dauto_features=disabled "$@"
  meson compile -C "$pkg" -j "$jobs"
  meson install -C "$pkg" --no-rebuild
  touch "$pkg/done"
}
build_cmake() {
  local name=$1 dir=$2
  shift 2
  cmake -S "$src/$dir" -B "$name" -G Ninja -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DANDROID_ABI="$abi" -DANDROID_PLATFORM=android-24 \
    -DANDROID_STL=c++_static -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_BUILD_TYPE=Release "$@"
  cmake --build "$name" -j "$jobs"
}
if [[ ! -f mbedtls/done ]]; then
  build_cmake mbedtls mbedtls -DENABLE_PROGRAMS=OFF -DENABLE_TESTING=OFF -DCMAKE_POSITION_INDEPENDENT_CODE=ON
  cmake --install mbedtls
  touch mbedtls/done
fi
asm=true
if [[ $cpu == x86* ]]; then asm=false; fi
build_library dav1d -Denable_tests=false -Denable_tools=false -Denable_asm=$asm -Dstack_alignment=16
build_library libxml2 -Dminimum=true -D{push,reader,sax1,iso8859x,pattern,threads}=enabled
if [[ ! -f ffmpeg/done ]]; then
  mkdir -p ffmpeg
  (
    cd ffmpeg
    options=()
    while read -r flag; do options+=("$flag"); done < "$here/android/ffmpeg-options"
    if [[ $cpu == x86 ]]; then options+=(--disable-asm); fi
    if [[ $cpu == x86_64 ]]; then options+=(--disable-x86asm); fi
    "$src/ffmpeg/configure" --target-os=android --arch="$cpu" --enable-cross-compile \
      --cc="$cc" --cxx="$cxx" --ar=llvm-ar --nm=llvm-nm --ranlib=llvm-ranlib --strip=llvm-strip \
      --prefix="$prefix" --pkg-config=pkg-config --pkg-config-flags=--static \
      --extra-cflags="-I$prefix/include -fPIC" --extra-ldflags="-L$prefix/lib" "${options[@]}" | tee configure.log
    if grep -Ei 'did not match anything|unknown option' configure.log; then exit 1; fi
    make -j "$jobs"
    make install
    touch done
  )
fi
build_library freetype -D{brotli,bzip2,harfbuzz,png,zlib,tests,mmap}=disabled
build_library fribidi -Ddocs=false -Dbin=false -Dtests=false
build_library harfbuzz -D{raster,vector,gpu,subset,utilities,tests,docs}=disabled
build_library libass -Drequire-system-font-provider=false -Dasm=disabled
build_library libplacebo -Dopengl=enabled -Dgl-proc-addr=disabled
build_library mpv --default-library shared --prefer-static -Dgpl=false -Dcplayer=false -Dlibmpv=true \
  -D{android-media-ndk,audiotrack,opensles,egl-android,gl,cplugins,vector,zlib}=enabled \
  "-Dc_link_args=['-Wl,-z,max-page-size=16384','-Wl,--exclude-libs,ALL','-l:libc++_static.a','-l:libc++abi.a']"
build_cmake helper helper/app/src/main/cpp
llvm-strip --strip-all -o "$out/libmpv.so" "$prefix/lib/libmpv.so"
llvm-strip --strip-all -o "$out/libmediakitandroidhelper.so" helper/libmediakitandroidhelper.so
llvm-nm -D "$out/libmpv.so" | grep ' T mpv_lavc_set_java_vm'
for lib in "$out"/*.so; do
  if llvm-readelf -d "$lib" | grep 'libc++_shared.so'; then exit 1; fi
  llvm-readelf -l "$lib" | awk '/LOAD/ { if ($NF !~ /^0x(4000|8000|10000)$/) exit 1; count++ } END { if (!count) exit 1 }'
done
