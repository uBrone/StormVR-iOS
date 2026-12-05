#!/usr/bin/env bash
# =============================================================================
# StormVR iOS — recursos baixados no build (não versionados no Git):
#   * hand_landmarker.task (modelo do MediaPipe, o mesmo usado pelo Android)
#   * LICENSE do MediaPipe na revisão fixada
# Ambos são conferidos por SHA-256 (versions.env). O modelo é embutido no app,
# ao contrário do Android, que o baixa na primeira execução (HandTracker.kt:333-355):
# no iOS isso evita depender de rede no primeiro uso das mãos.
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS="$(cd "$HERE/.." && pwd)"
# shellcheck source=versions.env
source "$HERE/versions.env"

get() {   # get <url> <sha256> <destino>
  local url="$1" sum="$2" dst="$3"
  mkdir -p "$(dirname "$dst")"
  if [ -f "$dst" ] && echo "$sum  $dst" | shasum -a 256 -c - >/dev/null 2>&1; then
    echo "ok (cache): $dst"; return
  fi
  curl --fail --location --retry 3 --silent --show-error -o "$dst.part" "$url"
  mv "$dst.part" "$dst"
  echo "$sum  $dst" | shasum -a 256 -c - || { rm -f "$dst"; echo "ERRO: SHA-256 de $dst não confere" >&2; exit 1; }
}

get "$HAND_MODEL_URL" "$HAND_MODEL_SHA256" "$IOS/Resources/Models/hand_landmarker.task"
size=$(wc -c < "$IOS/Resources/Models/hand_landmarker.task" | tr -d ' ')
[ "$size" = "$HAND_MODEL_SIZE" ] || { echo "ERRO: tamanho do modelo $size != $HAND_MODEL_SIZE" >&2; exit 1; }

get "$MEDIAPIPE_LICENSE_URL" "$MEDIAPIPE_LICENSE_SHA256" "$IOS/Resources/Licenses/generated/MediaPipe-LICENSE.txt"

# Licença do próprio StormVR (AGPL-3.0), copiada do arquivo original da raiz.
cp "$IOS/../../LICENSE" "$IOS/Resources/Licenses/generated/StormVR-LICENSE.txt"

# stb_vorbis (incluído no repositório, StormStreaming/Native/third_party): o texto da licença vem do próprio arquivo.
sed -n '/^This software is available under 2 licenses/,$p' "$IOS/StormStreaming/Native/third_party/stb_vorbis.c"   > "$IOS/Resources/Licenses/generated/stb_vorbis-LICENSE.txt"
# OpenSaberVR (MIT), base do StormSaber: a mesma licença que o app Android embute.
cp "$IOS/../android/app/src/main/assets/opensaber/LICENSE_OpenSaberVR.txt" "$IOS/Resources/Licenses/generated/OpenSaberVR-LICENSE.txt"

# Licenças das bibliotecas nativas (copiadas por build_native.sh) vão para o app.
if [ -d "$HERE/build/licenses" ]; then
  cp "$HERE/build/licenses/"*.txt "$IOS/Resources/Licenses/generated/"
fi
echo "recursos prontos."
