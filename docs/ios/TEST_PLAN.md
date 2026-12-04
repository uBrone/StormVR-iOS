# StormVR iOS — Plano de testes

> Fase 1 (2026-12-03), atualizado na Fase 3 (2026-12-04, §1.1). Define **como** cada funcionalidade será provada. Os níveis de evidência casam com os estados da matriz:
> - `IMPLEMENTED`: código escrito.
> - `BUILD_VERIFIED`: compila no CI (`iphoneos` arm64) e os testes automatizados do nível 1 (e do 2, quando aplicável) passam.
> - `DEVICE_VERIFIED`: o roteiro físico do nível 3 foi executado no iPhone SE 2020 pelo usuário, com evidência (vídeo, captura ou log) anexada.
>
> **Não há metas numéricas inventadas.** As métricas do nível 4 são medidas primeiro; as metas são acordadas depois, com o usuário.

## 1. Nível 1 — Testes unitários (automatizados, XCTest no simulador iOS do runner macOS; ver `BUILD_IOS.md` §3)

| Área | O que testar | Oráculo |
|---|---|---|
| Protocolo | Tamanho e offset de cada campo de STH1/KBH1/KBT1/KBQ1/KBP/Command/BLE(Q); little-endian; magics | `protocol.h` importado em C no alvo de teste (`MemoryLayout`, `offsetof`) + vetores de bytes fixos |
| Parser BLE | 14 B, 16 B e 18 B; desdobramento de `t16` | Lógica de `BleController.kt:204-238` |
| Conversões de cabeça | `viewToHeadQuat`, cena→SteamVR `(x, z, −y)`, recentro, predição | Vetores gerados pelo Kotlin original (harness JVM) |
| Mãos | Profundidade por escala, intrínsecos girados (0/90/180/270), retroprojeção, ratio, rejeição de fantasmas, lateralidade, `HandPrior`, `OneEuro`, máquina de pinça e cursor | Vetores gravados no Kotlin (mesmas entradas → mesmas saídas, tolerância 1e-5) |
| Pacote de mãos | palma/aim relativos à cabeça e alinhados pelo yaw | `PcLink.kt:126-175` |
| Tela virtual | `curveK`, `screenXf`, `intersectLocal` (plana/curva/limites), layout | `VrState.kt` |
| DotDetector | blobs, casamento e Umeyama em imagens sintéticas | Saída do Kotlin com as mesmas imagens |
| Saber | Parser v2/v3/v4 (ZIPs de exemplo), `fixNotes`, colisão, pontuação, ranks | `SongLibrary.kt`, `StormSaberPane.kt` com sequência de entradas fixa |
| ZIP | Proteção contra zip-slip | Arquivo malicioso de teste |
| Preferências | Chaves, padrões e limites de todas as suites | `AUDIT.md` Apêndice A |
| Moonlight HTTP | Montagem das URLs de `launch`/`resume` e parse de `serverinfo`/`applist` (XML gravado) | `NvHTTP.java:878-893` + respostas reais gravadas do Apollo e do Sunshine |
| Pareamento | Hash SHA-1/256, AES-ECB, desafios | Vetores calculados com o Java original (harness JVM) |
| Gamepad | Mapeamento para a tabela `padButton` e bits Xbox | `GamepadMap.kt`, `MoonPad.kt` |

**Harness de vetores dourados:** um pequeno projeto JVM/Kotlin em `Source/ios/Tests/golden/` que **copia** (não modifica) as funções puras do Kotlin e grava JSON com entradas e saídas. O código Android original continua intocado.

### 1.1 O que existe de fato (Fase 3, 2026-12-04)

| Arquivo (`Source/ios/Tests/`) | Cobre | Oráculo |
|---|---|---|
| `Golden/gen_vectors.py` + `protocol_vectors.json` | 18 vetores de todos os pacotes Kbt, offsets, tamanhos, constantes | `protocol.h` **original** compilado com g++ (`protocol_harness.cpp`, job `checks` do CI, `check-c`) |
| `Golden/pairing_vectors.json` + `PairingHarness.java` | assinaturas de certificado, hashes SHA-256/SHA-1, AES-ECB, desafios, otpauth | funções do `PairingManager.java` com o JCE (job `checks`, `check-java`) |
| `Unit/ProtocolVectorTests.swift` | encode/decode bit a bit, little-endian, rejeição de tamanho/magic, regras do driver | os vetores acima |
| `Unit/HeadTrackingTests.swift` (Fase 4) | conversões da cabeça (90°/180°, yaw/pitch/roll, paisagem esquerda/direita, lado errado), recentro, convenção do CoreMotion pela gravidade, NaN/∞/norma, `timeUs` crescente, flags 3DoF/6DoF, posição (movimento, alinhamento AR↔giroscópio, perda/relocalização, dados velhos, caixa, previsão limitada, suavização), hub de câmera sem fila e dono único, métricas, matemática do renderizador, socket só da cabeça e pacote real de 60 B | orientações montadas no próprio teste com um quaternion independente e esperado pelo raciocínio físico de cada movimento (não pela função testada) |
| `Unit/HandTrackingTests.swift` (Fase 5) | One Euro, HandPrior (comprimento e dobra), profundidade por escala, retroprojeção, giro 180° dos intrínsecos, razão da pinça e fantasma pequeno, validação após 2 detecções, lateralidade e votos, 1/2 mãos e duplicatas, fantasma além de 0,8 m, histerese da pinça, retenção de 200 ms, previsão (`updateHands`), pacote KBH1 relativo à cabeça, pose olho→cena (3DoF e ARKit), aviso de lado errado, conversão YCbCr→BGRA com redução e giro, MediaPipe real (CPU) numa imagem preta | mãos sintéticas projetadas no próprio teste (pinhole) e geometria escrita à mão; o MediaPipe real só prova o caminho, não a detecção (exige o aparelho) |
| `Unit/PCLinkTests.swift` | 4 canais UDP para um receptor local, `KbtCommand` → "confirmado pelo driver", seq por canal, parada segura, configuração inválida | receptor UDP do próprio teste (**não** é o driver) |
| `Unit/NvHTTPParsingTests.swift` | XML do `serverinfo`/`applist`, códigos de status, HTTP chunked/Content-Length, query exata do `launch` | `NvHTTP.java` (strings conferidas à mão) |
| `Unit/PairingVectorTests.swift` | criptografia do pareamento, identidade do cliente, Keychain | `pairing_vectors.json` |
| `Unit/ApolloMockIntegrationTests.swift` + `MockApolloServer.swift` | pareamento completo, PIN errado, cancelamento, outro cliente pareando, servidor indisponível, tempo esgotado, certificado trocado, reinício, persistência, desparear | servidor **simulado** (rotulado MOCK). **Não prova compatibilidade com o Apollo real** — isso só o roteiro `PHASE_3_DEVICE_TEST.md` Parte B prova |

## 2. Nível 2 — Integração (automatizada quando possível)

| Teste | Como | Onde |
|---|---|---|
| Driver SteamVR sem SteamVR | Compilar `linux_droiddeck/tools/test_host.cpp` (host simulado) no runner; os testes Swift enviam STH1/KBH1/KBT1 para `127.0.0.1` e verificam o estado do driver | CI (macOS ou Linux), se o driver compilar no ambiente; senão, manual no PC Windows |
| Driver real no Windows | App iOS → PC com SteamVR + driver original; conferir o HMD, as mãos e os controles no SteamVR | Manual |
| Apollo e Sunshine reais | Pareamento, applist, launch/resume/cancel, stream de 15 min | Manual (PC do usuário) |
| ESP32 real | BLE (2 aparelhos), comandos, relay ao PC | Manual |
| Build | `xcodebuild -sdk iphoneos` sem assinatura + empacotamento do IPA | CI |

## 3. Nível 3 — Roteiros físicos por funcionalidade (iPhone SE 2020)

Cada roteiro registra: versão do iOS, commit, passos, resultado e evidência. IDs conforme `FEATURE_PARITY.md`.

| ID | Roteiro resumido | Evidência |
|---|---|---|
| F-VR-01/02 | Óculos de papelão ou caixa VR; ajustar IPD, separação, k1 e FOV; conferir fusão estéreo e grade de distorção | Captura de tela + relato |
| F-VR-03/14 | Percorrer a sala; comparar com capturas do Android | Capturas lado a lado |
| F-VR-04 | Redimensionar e mover a tela pelos cantos e pela barra; curva/plana | Vídeo |
| F-VR-05 | Girar 360°, recentrar (Y, toolbar); medir drift em 5 min parado | Vídeo + valor de drift |
| F-VR-06 | Andar 50 cm medidos com fita; conferir a posição no SteamVR | Vídeo + medida |
| F-VR-07 | Inclinar e agachar 30 cm; conferir lean/drop no SteamVR | Vídeo |
| F-VR-08 | Passthrough alinhado ao movimento | Vídeo |
| F-VR-12 | Dwell 1,2 s em botão, sem controle nem mãos | Vídeo |
| F-HT-01..08 | Uma e duas mãos; lateralidade; profundidade com régua a 25/40/60 cm; pinça, arrasto, zoom e poke | Vídeo + tabela de medidas |
| F-HT-10 | Modo PC: mãos no SteamVR; pinça = trigger | Vídeo do SteamVR |
| F-PC-01..04 | 3DoF em primeiro plano; 6DoF; reiniciar o app (nova sessão aceita) | Vídeo |
| F-PC-DIAG (Fase 3) | `PHASE_3_DEVICE_TEST.md` Parte A: rajadas sintéticas nos 4 canais, log do `vrserver.txt`, `KbtCommand` do driver, rede caindo, segundo plano | Relatório copiado do app + linhas do `vrserver.txt` |
| F-ML-01/02/04 (Fase 3) | `PHASE_3_DEVICE_TEST.md` Parte B (B1–B13) com o Apollo real | Mensagens exatas + capturas |
| F-ML-02..14 | Parear (Apollo e Sunshine); listar apps; iniciar, retomar e encerrar; H.264/HEVC; áudio; 3 modos de mouse; teclado com acentos; gamepad; stream na sala por 15 min | Vídeo + log |
| F-CTL-01..10 | 2 ESP32 por BLE; relay ao PC; outro celular por UDP unicast; modo controle 3DoF/6DoF; gamepad Xbox/PS; Joy-Cons; mapeamento | Vídeo |
| F-UI-01 | Navegar, digitar, rolar e assistir a um vídeo no navegador VR | Vídeo + FPS medido |
| F-SAB-01..04 | Importar ZIP (pelo app Arquivos); jogar um mapa v2 e um v3 com áudio `.egg`; conferir pontuação | Vídeo |
| F-SET-01 | Alterar ajustes, fechar e reabrir o app | Capturas |

## 4. Nível 4 — Medições de desempenho (sem metas prévias)

Ferramentas: painel de diagnóstico do app (F-DIAG-01), `os_signpost` + Instruments (quando houver Mac disponível; senão, só a telemetria do app), `ProcessInfo.thermalState`, `UIDevice.batteryLevel`.

| Métrica | Como medir | Cenários |
|---|---|---|
| FPS de render e tempo de GPU por quadro | `MTLCommandBuffer.gpuStartTime`/`gpuEndTime`; contagem de `draw` | Sala só; + mãos; + Moonlight; + tudo; modo leve |
| Inferência de mãos (ms, por delegate) | Tempo em volta de `detect` | GPU vs CPU; meia resolução vs completa; 1 vs 2 mãos |
| Latência câmera→render das mãos | `ARFrame.timestamp` vs instante do quadro exibido | Com e sem Moonlight |
| Latência de decodificação | Entrada da unidade de acesso → `CVPixelBuffer` pronto | H.264 vs HEVC, 720p/1080p, 60 fps |
| Latência glass-to-glass do Moonlight | Cronômetro no PC filmado com câmera lenta junto ao iPhone | 1080p60 HEVC 20 Mbps |
| Taxa UDP efetiva | Contadores de pacotes no app e no driver (telemetria do driver) | STH1 120 Hz; KBH1 60 Hz |
| Térmica | `thermalState` registrado a cada 30 s | Sessão de 15 e 30 min, cenário completo |
| Bateria | `%` por hora | Cenário completo e modo leve |
| Memória | `os_proc_available_memory()` e pico | Cenário completo com navegador |

Formato do relatório: tabela por cenário com média, p95 e máximo, mais o estado térmico final. As metas (por exemplo, "60 FPS estáveis por 15 min no cenário X") são definidas **depois** da primeira rodada, junto com o usuário.

## 5. Regressão e critérios gerais
- Todo PR roda o nível 1 e o build `iphoneos` no CI.
- Uma funcionalidade só sobe para `DEVICE_VERIFIED` com o roteiro do nível 3 documentado.
- Divergências de comportamento em relação ao Android (inclusive bugs herdados, como o possível bug de rotação do `DotDetector`) são registradas, não corrigidas em silêncio.
