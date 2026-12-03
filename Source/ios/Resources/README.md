# Resources

Recursos do app que são **baixados ou copiados no build** (não versionados), sempre com
verificação de integridade. Quem gera: `ThirdParty/fetch_resources.sh`.

| Arquivo (no bundle do app) | Origem | Verificação |
|---|---|---|
| `Models/hand_landmarker.task` | Modelo oficial do MediaPipe Hand Landmarker (float16/1), o mesmo que o Android baixa (`HandTracker.kt:84`) | SHA-256 e tamanho fixados em `ThirdParty/versions.env` |
| `Licenses/generated/StormVR-LICENSE.txt` | `LICENSE` da raiz (AGPL-3.0) | cópia do original |
| `Licenses/generated/MediaPipe-LICENSE.txt` | LICENSE do MediaPipe na revisão fixada | SHA-256 |
| `Licenses/generated/OpenSSL-LICENSE.txt`, `Opus-COPYING.txt` | tarballs oficiais (verificados por SHA-256) | — |
| `Licenses/generated/moonlight-common-c-LICENSE.txt`, `enet-LICENSE.txt` | pasta original do moonlight-common-c | cópia do original |

O IPA é conferido por `Scripts/verify_ipa.py`, que reprova o build se o modelo ou alguma
licença estiver ausente.
