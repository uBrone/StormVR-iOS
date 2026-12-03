#!/usr/bin/env bash
# =============================================================================
# StormVR iOS — compila as bibliotecas nativas para iOS arm64.
#
#   OpenSSL 3.5.10   -> libssl.a, libcrypto.a       (exigido pelo moonlight-common-c)
#   Opus 1.5.2       -> libopus.a                   (áudio do Moonlight)
#   moonlight-common-c (fork Apollo do StormVR) + enet + reedsolomon
#                    -> libmoonlight-common-c.a
#
# O moonlight-common-c é compilado DIRETAMENTE da pasta original do app Android
# (Source/android/.../moonlight-common-c), sem cópia e sem nenhuma alteração.
# A lista de fontes é a mesma do Android.mk original; as macros HAS_* são as que o
# CMakeLists.txt do enet detectaria numa plataforma Apple.
#
# Uso: build_native.sh [iphoneos|iphonesimulator ...]   (padrão: iphoneos iphonesimulator)
# Saída: ThirdParty/build/<plataforma>/{lib,include}, ThirdParty/build/licenses,
#        ThirdParty/build/NATIVE_MANIFEST.txt
# Requer macOS com Xcode (xcrun), cmake, perl, make, shasum, curl.
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
# shellcheck source=versions.env
source "$HERE/versions.env"

DL="$HERE/downloads"
OUT="$HERE/build"
WORK="$OUT/work"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
PLATFORMS=("$@")
[ ${#PLATFORMS[@]} -eq 0 ] && PLATFORMS=(iphoneos iphonesimulator)

log() { printf '\n==> %s\n' "$*"; }

# ---------------------------------------------------------------------------
# Download com verificação de integridade (SHA-256 fixado em versions.env)
# ---------------------------------------------------------------------------
fetch() {   # fetch <url> <sha256> <arquivo>
  local url="$1" sum="$2" file="$DL/$3"
  mkdir -p "$DL"
  if [ ! -f "$file" ] || ! echo "$sum  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
    log "baixando $url"
    rm -f "$file"
    curl --fail --location --retry 3 --silent --show-error -o "$file.part" "$url"
    mv "$file.part" "$file"
  fi
  if ! echo "$sum  $file" | shasum -a 256 -c - ; then
    echo "ERRO: SHA-256 de $3 não confere (esperado $sum)." >&2
    rm -f "$file"
    exit 1
  fi
}

sdk_flags() {   # sdk_flags <plataforma>  -> flags de compilação C
  local p="$1" sysroot
  sysroot="$(xcrun --sdk "$p" --show-sdk-path)"
  case "$p" in
    iphoneos)        echo "-arch arm64 -isysroot $sysroot -miphoneos-version-min=$IOS_DEPLOYMENT_TARGET" ;;
    iphonesimulator) echo "-arch arm64 -isysroot $sysroot -mios-simulator-version-min=$IOS_DEPLOYMENT_TARGET" ;;
    *) echo "plataforma desconhecida: $p" >&2; exit 2 ;;
  esac
}

# ---------------------------------------------------------------------------
build_openssl() {   # build_openssl <plataforma>
  local p="$1" prefix="$OUT/$1" target minflag
  case "$p" in
    iphoneos)        target=ios64-xcrun;              minflag="-miphoneos-version-min=$IOS_DEPLOYMENT_TARGET" ;;
    iphonesimulator) target=iossimulator-arm64-xcrun; minflag="-mios-simulator-version-min=$IOS_DEPLOYMENT_TARGET" ;;
  esac
  if [ -f "$prefix/lib/libcrypto.a" ] && [ -f "$prefix/lib/libssl.a" ]; then log "OpenSSL $p já compilado"; return; fi
  log "OpenSSL $OPENSSL_VERSION -> $p ($target)"
  local src="$WORK/$p/openssl"
  rm -rf "$src"; mkdir -p "$src"
  tar -xzf "$DL/openssl-$OPENSSL_VERSION.tar.gz" -C "$src" --strip-components 1
  ( cd "$src"
    ./Configure "$target" no-shared no-tests no-dso no-engine "$minflag" \
        --prefix="$prefix" --openssldir="$prefix/ssl" --libdir=lib
    make -j"$JOBS" build_libs >/dev/null
    make install_dev >/dev/null )
}

build_opus() {   # build_opus <plataforma>
  local p="$1" prefix="$OUT/$1"
  if [ -f "$prefix/lib/libopus.a" ]; then log "Opus $p já compilado"; return; fi
  log "Opus $OPUS_VERSION -> $p"
  local src="$WORK/$p/opus"
  rm -rf "$src"; mkdir -p "$src"
  tar -xzf "$DL/opus-$OPUS_VERSION.tar.gz" -C "$src" --strip-components 1
  cmake -S "$src" -B "$src/_build" -G "Unix Makefiles" \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$p" -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_DEPLOYMENT_TARGET" -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF \
    -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib >/dev/null
  cmake --build "$src/_build" -j "$JOBS" >/dev/null
  cmake --install "$src/_build" >/dev/null
}

# Fontes iguais às do Android.mk original (exceto simplejni.c, callbacks.c e minisdl.c,
# que são a ponte JNI do Android e serão substituídos pela camada Swift na Fase 6).
MLC_SOURCES=(
  src/AudioStream.c src/ByteBuffer.c src/Connection.c src/ConnectionTester.c
  src/ControlStream.c src/FakeCallbacks.c src/InputStream.c src/LinkedBlockingQueue.c
  src/Misc.c src/Platform.c src/PlatformCrypto.c src/PlatformSockets.c
  src/RtpAudioQueue.c src/RtpVideoQueue.c src/RtspConnection.c src/RtspParser.c
  src/SdpGenerator.c src/SimpleStun.c src/VideoDepacketizer.c src/VideoStream.c
  reedsolomon/rs.c
  enet/callbacks.c enet/compress.c enet/host.c enet/list.c enet/packet.c
  enet/peer.c enet/protocol.c enet/unix.c enet/win32.c
)

build_moonlight() {   # build_moonlight <plataforma>
  local p="$1" prefix="$OUT/$1" mlc="$REPO/$MOONLIGHT_COMMON_C_DIR"
  local obj="$WORK/$p/moonlight-obj" warnlog="$OUT/$p/moonlight-common-c.warnings.log"
  log "moonlight-common-c (fork Apollo, $MOONLIGHT_COMMON_C_DIR) -> $p"
  rm -rf "$obj"; mkdir -p "$obj" "$prefix/lib"
  : > "$warnlog"
  # shellcheck disable=SC2207
  local flags=($(sdk_flags "$p"))
  # Mesmas definições do Android.mk (HAS_SOCKLEN_T) + o que o CMake do enet detecta no Darwin.
  # NDEBUG como no CMakeLists.txt (build Release). -Werror do CMakeLists não é usado para não
  # depender de avisos de compiladores mais novos num código que não pode ser alterado;
  # os avisos ficam registrados em $warnlog.
  local defs=(-DNDEBUG -DHAS_SOCKLEN_T=1 -DHAS_FCNTL=1 -DHAS_IOCTL=1 -DHAS_POLL=1
              -DHAS_GETADDRINFO=1 -DHAS_GETNAMEINFO=1 -DHAS_INET_PTON=1 -DHAS_INET_NTOP=1
              -DHAS_MSGHDR_FLAGS=1)
  local incs=(-I"$mlc/enet/include" -I"$mlc/reedsolomon" -I"$mlc/src" -I"$prefix/include")
  local objs=()
  for s in "${MLC_SOURCES[@]}"; do
    local o="$obj/$(echo "$s" | tr '/' '_').o"
    if ! xcrun --sdk "$p" clang "${flags[@]}" -std=gnu11 -O2 -fPIC -fvisibility=default \
         -Wall -Wextra -Wno-unused-parameter "${defs[@]}" "${incs[@]}" \
         -c "$mlc/$s" -o "$o" 2>>"$warnlog"; then
      echo "ERRO ao compilar $s:" >&2; tail -n 60 "$warnlog" >&2; exit 1
    fi
    objs+=("$o")
  done
  rm -f "$prefix/lib/libmoonlight-common-c.a"
  xcrun --sdk "$p" libtool -static -o "$prefix/lib/libmoonlight-common-c.a" "${objs[@]}"
  echo "   avisos do compilador: $(grep -c 'warning:' "$warnlog" || true) (ver $warnlog)"
}

verify_arch() {   # verify_arch <plataforma>: todas as libs só com arm64
  local p="$1"
  for lib in "$OUT/$p"/lib/libssl.a "$OUT/$p"/lib/libcrypto.a "$OUT/$p"/lib/libopus.a "$OUT/$p"/lib/libmoonlight-common-c.a; do
    local archs; archs="$(xcrun lipo -archs "$lib")"
    echo "   $(basename "$lib"): $archs"
    [ "$archs" = "arm64" ] || { echo "ERRO: $lib não é arm64 puro" >&2; exit 1; }
  done
  # Plataforma registrada no Mach-O (<mach-o/loader.h>: PLATFORM_IOS = 2,
  # PLATFORM_IOSSIMULATOR = 7) no primeiro objeto de cada lib. O otool pode imprimir
  # o número ou o nome, então os dois são aceitos.
  local want_num=2 want_name=IOS
  [ "$p" = iphonesimulator ] && { want_num=7; want_name=IOSSIMULATOR; }
  for lib in libssl libcrypto libopus libmoonlight-common-c; do
    local plat
    plat="$(xcrun otool -l "$OUT/$p/lib/$lib.a" | awk '/LC_BUILD_VERSION/{f=1} f&&$1=="platform"&&!d{print $2; d=1}')"
    echo "   $lib.a: plataforma Mach-O $plat"
    [ "$plat" = "$want_num" ] || [ "$plat" = "$want_name" ] || {
      echo "ERRO: $lib.a tem plataforma Mach-O '$plat', esperado $want_num/$want_name ($p)" >&2; exit 1; }
  done
}

collect_licenses() {
  local L="$OUT/licenses"
  rm -rf "$L"; mkdir -p "$L"
  # Direto dos tarballs verificados (funciona mesmo quando a compilação veio do cache).
  tar -xzf "$DL/openssl-$OPENSSL_VERSION.tar.gz" -O "openssl-$OPENSSL_VERSION/LICENSE.txt" > "$L/OpenSSL-LICENSE.txt"
  tar -xzf "$DL/opus-$OPUS_VERSION.tar.gz" -O "opus-$OPUS_VERSION/COPYING" > "$L/Opus-COPYING.txt"
  cp "$REPO/$MOONLIGHT_COMMON_C_DIR/LICENSE.txt"      "$L/moonlight-common-c-LICENSE.txt"
  cp "$REPO/$MOONLIGHT_COMMON_C_DIR/enet/LICENSE"     "$L/enet-LICENSE.txt"
}

write_manifest() {
  local m="$OUT/NATIVE_MANIFEST.txt"
  {
    echo "StormVR iOS — bibliotecas nativas"
    echo "data (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "xcode: $(xcodebuild -version | tr '\n' ' ')"
    echo "OpenSSL $OPENSSL_VERSION sha256(tar)=$OPENSSL_SHA256"
    echo "Opus $OPUS_VERSION sha256(tar)=$OPUS_SHA256"
    echo "moonlight-common-c: $MOONLIGHT_COMMON_C_DIR (fonte do repositório, sem alterações)"
    echo "iOS mínimo: $IOS_DEPLOYMENT_TARGET"
    for p in "${PLATFORMS[@]}"; do
      for lib in "$OUT/$p"/lib/*.a; do
        echo "$p $(basename "$lib") $(xcrun lipo -archs "$lib") sha256=$(shasum -a 256 "$lib" | cut -d' ' -f1)"
      done
    done
  } > "$m"
  cat "$m"
}

# ---------------------------------------------------------------------------
fetch "$OPENSSL_URL" "$OPENSSL_SHA256" "openssl-$OPENSSL_VERSION.tar.gz"
fetch "$OPUS_URL"    "$OPUS_SHA256"    "opus-$OPUS_VERSION.tar.gz"

for p in "${PLATFORMS[@]}"; do
  build_openssl "$p"
  build_opus "$p"
  build_moonlight "$p"
  log "verificando arquiteturas ($p)"
  verify_arch "$p"
done
collect_licenses
write_manifest
log "bibliotecas nativas prontas em $OUT"
