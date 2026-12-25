#!/usr/bin/env bash
# Builds the BitTorrent engine (libtorrent + OpenSSL, static, arm64) into vendor/. Run once; it is skipped when already done.
# Every download is pinned: OpenSSL and Boost against the checksum their release publishes, libtorrent against the one below.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/vendor"
SRC="$VENDOR/src"
JOBS="${JOBS:-6}"
export MACOSX_DEPLOYMENT_TARGET=15.0

OPENSSL=3.5.10
BOOST=1.93.0
LIBTORRENT=2.1.3
STAMP="$VENDOR/.built-$OPENSSL-$BOOST-$LIBTORRENT-3"
# The app is given to other people: no path of this computer goes into it. OpenSSL needs no flag: it builds with relative
# paths, and it writes its flags inside the library.
HIDE="-ffile-prefix-map=$VENDOR/="
[[ -f "$STAMP" ]] && { echo "vendor/ is up to date"; exit 0; }

mkdir -p "$SRC" "$VENDOR/include" "$VENDOR/lib"
cd "$SRC"

fetch() { [[ -f "$2" ]] || { curl -fsSL --retry 3 -o "$2.part" "$1" && mv "$2.part" "$2"; }; }
GH=https://github.com
fetch "$GH/openssl/openssl/releases/download/openssl-$OPENSSL/openssl-$OPENSSL.tar.gz" openssl.tar.gz &
fetch "$GH/openssl/openssl/releases/download/openssl-$OPENSSL/openssl-$OPENSSL.tar.gz.sha256" openssl.sha256 &
fetch "$GH/boostorg/boost/releases/download/boost-$BOOST/boost-$BOOST-b2-nodocs.tar.xz" boost.tar.xz &
fetch "$GH/boostorg/boost/releases/download/boost-$BOOST/boost-$BOOST-b2-nodocs.tar.xz.sha256" boost.sha256 &
fetch "$GH/arvidn/libtorrent/releases/download/v$LIBTORRENT/libtorrent-rasterbar-$LIBTORRENT.tar.gz" libtorrent.tar.gz &
wait

check() { # file, expected
  local got; got="$(shasum -a 256 "$1" | cut -d' ' -f1)"
  [[ "$got" == "$2" ]] || { echo "checksum mismatch for $1: $got, expected $2" >&2; exit 1; }
}
first_hash() { grep -oE '[0-9a-f]{64}' "$1" | head -1; }
check openssl.tar.gz "$(first_hash openssl.sha256)"
check boost.tar.xz "$(first_hash boost.sha256)"
PIN="$ROOT/scripts/libtorrent.sha256"
[[ -f "$PIN" ]] || shasum -a 256 libtorrent.tar.gz | cut -d' ' -f1 > "$PIN"
check libtorrent.tar.gz "$(tr -d '[:space:]' < "$PIN")"

unpack() { [[ -d "$2" ]] || { mkdir "$2.tmp" && tar -xf "$1" -C "$2.tmp" --strip-components 1 && mv "$2.tmp" "$2"; }; }
unpack openssl.tar.gz openssl & unpack boost.tar.xz boost & unpack libtorrent.tar.gz libtorrent &
wait

if [[ ! -f "$VENDOR/lib/libssl.a" ]]; then
  ( cd openssl
    ./Configure darwin64-arm64-cc no-shared no-tests no-apps no-docs no-legacy no-engine --prefix=/opt/magnetar --libdir=lib \
      --openssldir=/private/etc/ssl > configure.log
    make -s -j"$JOBS" build_libs > build.log 2>&1
    make -s install_dev DESTDIR="$SRC/openssl-root" > install.log 2>&1 )
  cp -R openssl-root/opt/magnetar/ "$VENDOR/"
  echo "openssl done"
fi

if [[ ! -d "$VENDOR/include/boost" ]]; then
  ( cd boost && ./bootstrap.sh > bootstrap.log 2>&1 && ./b2 headers > headers.log 2>&1
    cp -RL boost "$VENDOR/include/boost" )
  echo "boost headers done"
fi

# The only compiled part of Boost that libtorrent needs: its JSON writes numbers with it.
if [[ ! -f "$VENDOR/lib/libboost_charconv.a" ]]; then
  mkdir -p charconv
  for unit in from_chars to_chars; do
    clang++ -std=c++17 -O2 "$HIDE" -arch arm64 -DNDEBUG -DBOOST_CHARCONV_SOURCE -I"$VENDOR/include" -c "boost/libs/charconv/src/$unit.cpp" -o "charconv/$unit.o"
  done
  libtool -static -o "$VENDOR/lib/libboost_charconv.a" charconv/from_chars.o charconv/to_chars.o
  echo "boost charconv done"
fi

cmake -S libtorrent -B libtorrent/build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_CXX_STANDARD=17 \
  -DCMAKE_C_FLAGS="$HIDE" -DCMAKE_CXX_FLAGS="$HIDE" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET \
  -Ddeprecated-functions=OFF -DOPENSSL_ROOT_DIR="$VENDOR" -DOPENSSL_USE_STATIC_LIBS=ON \
  -DBoost_INCLUDE_DIR="$VENDOR/include" -DBOOST_ROOT="$VENDOR" -DBoost_NO_BOOST_CMAKE=ON -DCMAKE_POLICY_DEFAULT_CMP0167=OLD \
  -DCMAKE_INSTALL_PREFIX="$VENDOR" -DCMAKE_INSTALL_LIBDIR=lib > libtorrent/configure.log 2>&1 \
  || { tail -30 libtorrent/configure.log; exit 1; }
cmake --build libtorrent/build -j "$JOBS" > libtorrent/build.log 2>&1 || { grep -m 20 -E 'error|Error' libtorrent/build.log; exit 1; }
cmake --install libtorrent/build > libtorrent/install.log
touch "$STAMP"
echo "libtorrent done"
