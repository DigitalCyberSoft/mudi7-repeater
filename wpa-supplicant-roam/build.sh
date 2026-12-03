#!/bin/sh
# Build upstream wpa_supplicant (hostap) as a static aarch64 musl binary for
# the GL.iNet Mudi 7 (GL-E5800). Output: out/wpa_supplicant and its sha256.
#
# Downloads go to cache/ and are checked against the sha256 pins below; the
# pins were taken after verifying each project's signature (README.md).
# build/ is recreated on every run. Logs: build/*.log.
set -eu

H=$(cd "$(dirname "$0")" && pwd)
C=$H/cache
B=$H/build
S=$B/stage
O=$H/out
J=$(nproc)

TC=openwrt-toolchain-23.05.4-mediatek-filogic_gcc-12.3.0_musl.Linux-x86_64
TC_URL=https://downloads.openwrt.org/releases/23.05.4/targets/mediatek/filogic/$TC.tar.xz
TC_SHA=a3611bfd9863dac18492f06932853a3e6ce151fac6a4662aae87fa7dde50d55c
WPAS=wpa_supplicant-2.12.1
WPAS_URL=https://w1.fi/releases/$WPAS.tar.gz
WPAS_SHA=0685fa6cdc89e22e0c90d94f6ae90b12c8f52dbfc41178d61336950e3c8d23da
OSSL=openssl-3.5.10
OSSL_URL=https://github.com/openssl/openssl/releases/download/$OSSL/$OSSL.tar.gz
OSSL_SHA=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
NLT_URL=https://git.openwrt.org/project/libnl-tiny.git
NLT_REV=bc92a280186f9becc53c0f17e4e43cfbdeec7e7b # pinned by OpenWrt v23.05.4

fetch() { # url file sha256
    if [ ! -f "$C/$2" ]; then
        curl -fsSL --retry 5 --retry-all-errors -o "$C/$2.part" "$1"
        mv "$C/$2.part" "$C/$2"
    fi
    echo "$3  $C/$2" | sha256sum -c --quiet -
}

mkdir -p "$C" "$O"
fetch "$TC_URL" "$TC.tar.xz" "$TC_SHA"
fetch "$WPAS_URL" "$WPAS.tar.gz" "$WPAS_SHA"
fetch "$OSSL_URL" "$OSSL.tar.gz" "$OSSL_SHA"
[ -d "$C/libnl-tiny.git" ] || git clone -q --bare "$NLT_URL" "$C/libnl-tiny.git"
[ "$(git -C "$C/libnl-tiny.git" rev-parse "$NLT_REV^{commit}")" = "$NLT_REV" ]

rm -rf "$B"
mkdir -p "$B" "$S/include" "$S/lib"
tar -xJf "$C/$TC.tar.xz" -C "$B"
# the OpenWrt toolchain warns on every call without STAGING_DIR
export STAGING_DIR="$B/$TC"
PATH=$(echo "$B/$TC"/toolchain-*/bin):$PATH
export PATH
X=aarch64-openwrt-linux-musl-
FLAGS="-O2 -pipe -mcpu=cortex-a53"
# OpenSSL embeds its build time ("built on:"); fix it (2026-12-02 00:00 UTC)
# so two builds from the same inputs are byte-identical
export SOURCE_DATE_EPOCH=1796169600

echo "== OpenSSL $OSSL (static; providers built in, MSCHAPv2 needs MD4/DES from legacy)"
tar -xzf "$C/$OSSL.tar.gz" -C "$B"
(
    cd "$B/$OSSL"
    ./Configure linux-aarch64 --cross-compile-prefix=$X --prefix="$S" --libdir=lib \
        no-shared no-module no-dso no-async no-tests $FLAGS
    make -j"$J" build_libs
    make install_dev
) > "$B/openssl.log" 2>&1

echo "== libnl-tiny $NLT_REV (flags from its CMakeLists.txt)"
mkdir "$B/libnl-tiny"
git -C "$C/libnl-tiny.git" archive "$NLT_REV" | tar -x -C "$B/libnl-tiny"
(
    cd "$B/libnl-tiny"
    for f in attr cache cache_mngt error genl genl_ctrl genl_family genl_mngt \
        handlers msg nl object socket unl; do
        ${X}gcc $FLAGS -Wall -Werror -Wextra -Wno-unused-parameter -Iinclude -c $f.c
    done
    ${X}ar rcs "$S/lib/libnl-tiny.a" ./*.o
    mkdir -p "$S/include/libnl-tiny"
    cp -R include/. "$S/include/libnl-tiny/"
) > "$B/libnl-tiny.log" 2>&1

echo "== $WPAS"
tar -xzf "$C/$WPAS.tar.gz" -C "$B"
# Mudi 7 fixes (2026-12-03), applied in name order; each file explains itself
for p in "$H"/patches/*.patch; do
    echo "   patch $(basename "$p")"
    patch -s -p1 -d "$B/$WPAS" < "$p"
done
cp "$H/wpa_supplicant.config" "$B/$WPAS/wpa_supplicant/.config"
make -C "$B/$WPAS/wpa_supplicant" -j"$J" CC=${X}gcc PKG_CONFIG=true \
    EXTRA_CFLAGS="$FLAGS -I$S/include -I$S/include/libnl-tiny" \
    LDFLAGS="-static -L$S/lib" wpa_supplicant > "$B/wpa_supplicant.log" 2>&1

${X}strip -o "$O/wpa_supplicant" "$B/$WPAS/wpa_supplicant/wpa_supplicant"
(cd "$O" && sha256sum wpa_supplicant > wpa_supplicant.sha256)
file "$O/wpa_supplicant"
cat "$O/wpa_supplicant.sha256"
