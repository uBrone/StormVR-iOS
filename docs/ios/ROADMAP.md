# StormVR iOS — Roadmap de implementação

> Fase 1 concluída com esta documentação (2026-12-03). **Nenhuma fase seguinte começa sem autorização do usuário.**
> As estimativas estão em **dias de engenharia focada** e foram justificadas pelo volume do código original (linhas medidas com `wc -l`) e pela incerteza técnica. São faixas, não promessas, e não incluem o tempo de espera por testes no aparelho feitos pelo usuário.
> Toda fase termina com evidências: build no CI, testes automatizados e, quando aplicável, um **roteiro de teste no aparelho** executado pelo usuário (ver `TEST_PLAN.md`). Uma funcionalidade só vira `DEVICE_VERIFIED` com o retorno do usuário.

## Volume do original (referência das estimativas)

| Arquivo | Linhas |
|---|---|
| `vrroom/VrRoomActivity.kt` | 2.322 |
| `vrroom/VrRenderer.kt` | 1.836 |
| `vrroom/StormSaberPane.kt` | 968 |
| `nvstream/http/NvHTTP.java` | 938 |
| `vrroom/HandTracker.kt` | 877 |
| `vrroom/VrUi.kt` / `VrState.kt` | 386 / 362 |
| `nvstream/http/PairingManager.java` | 356 |
| `vrroom/TvApps.kt` | 352 |
| Total do app e do core em Kotlin/Java | cerca de 25.400 (sendo 9.800 no núcleo VR + Moonlight do app) |

## Ordem por dependências

```
F2 Infra/CI ─► F3 Protocolos+Apollo(HTTP) ─► F4 Cabeça ─► F5 Mãos ─┐
                    │                                              ├─► F7 Render VR ─► F8 UI/Saber/extras ─► F9 Integração ─► F10 Otimização/validação
                    └──────────────► F6 Streaming (core C, VT, áudio) ┘
```

Ajuste em relação à ordem sugerida no pedido: a **Fase 3** fica só com protocolo e HTTP/pareamento, que não dependem de vídeo. O **streaming (F6)** pode correr em paralelo com F4/F5, porque não depende de sensores. Um **renderizador mínimo** (estéreo sem sala) entra em F4 para permitir validar a cabeça visualmente, e o renderizador completo vem em F7.

---

## Fase 2 — Infraestrutura iOS e compilação automatizada
**Entregas**
- `Source/ios/` com `project.yml` (XcodeGen), alvo do app e módulos (`StormCore`, …) como frameworks estáticos.
- `.github/workflows/ios.yml`: runner `macos-26` (Xcode 26.6); testes XCTest no simulador (o `swift test` foi descartado porque o MediaPipe só tem binários iOS); `xcodegen`; `xcodebuild -sdk iphoneos` sem assinatura; `.ipa` sem assinatura como artefato.
- Scripts de build de OpenSSL e Opus para iOS arm64, gerando bibliotecas estáticas por plataforma (decisão da Fase 2, em vez de XCFrameworks; ver `BUILD_IOS.md` §2.2) com cache no CI.
- `moonlight-common-c` do repositório compilado para iOS e ligado ao app por uma ponte mínima (`StormNative`), usada só pelos testes de integração e pelo diagnóstico.
- MediaPipe via SPM resolvendo no CI.
- App "casca" com a tela inicial e o Info.plist (permissões de câmera, Rede Local, Bluetooth e movimento).

**Evidências:** CI verde; `.ipa` baixável; instalação pelo Sideloadly ou SideStore e abertura no iPhone SE 2020 (retorno do usuário).
**Estimativa:** 3–6 dias. A incerteza vem da compilação cruzada de OpenSSL/Opus/core e da integração SPM do MediaPipe no CI.
**Riscos:** R3.

## Fase 3 — Comunicação com SteamVR (protocolo) e Apollo (HTTP/pareamento)
**Entregas**
- `StormCore/Protocol`: todos os structs; testes de bytes contra `protocol.h` (tamanhos 60/92/42/46/54/8/14/18, magics, little-endian).
- `PCLink` (UDP) com `deviceId`/`session`/`seq`/`timeUs`.
- Ferramenta de teste: `linux_droiddeck/tools/test_host.cpp`, compilado no runner, recebe pacotes gerados pelos testes Swift.
- `NvHTTPClient` + `PairingManager` + Keychain; telas de hosts, pareamento e lista de apps com capas.

**Evidências:** testes unitários; teste de integração com o driver real no Windows (pose estática enviada → HMD aparece no SteamVR); pareamento real com Apollo **e** Sunshine.
**Estimativa:** 5–9 dias. Cerca de 1.300 linhas de Java de HTTP e pareamento, mais criptografia sem BouncyCastle.
**Riscos:** R4, R5.

**Situação (2026-12-04):** código **BUILD_VERIFIED** (CI 47261096669: 74 testes, 0 falhas; vetores dourados OK); IPA em `artifacts/StormVR-f30a0c5a07db-unsigned.ipa`; validação física **pendente** (roteiro `PHASE_3_DEVICE_TEST.md`). Desvios em relação ao plano:
- o `test_host.cpp` do `linux_droiddeck` não foi usado: no lugar, **vetores dourados** conferidos contra o `protocol.h` original compilado (g++) e contra o `PairingManager.java` (JCE) no CI — mais forte para bytes e criptografia; a integração com o driver real fica para o roteiro físico;
- Sunshine: o código é o mesmo caminho do GameStream, mas só o **Apollo** está no roteiro desta fase (é o que o usuário tem); Sunshine continua a validar;
- `launch`/`resume`/`cancel` implementados e testados contra o servidor simulado, **fora** da interface até a Fase 6;
- busca automática de PCs (v0.4) pendente (`LIMITATIONS.md` L-20).

**Revisão e consolidação (2026-12-04, `PHASE_3_REVIEW.md`):** Partes A e B validadas no aparelho antes da revisão. A revisão corrigiu os 7 problemas do teste físico, mais 1 defeito achado na auditoria (recepção UDP não rearmada após erro). Também:
- despareamento: remoto separado do local;
- B13 com teste isolado (segunda instância do Apollo);
- `IP:porta`;
- busca mDNS `_nvstream._tcp`.

Código BUILD_VERIFIED (CI 47323308764; correções do roteiro físico em 3440e0b, CI 47335455197). Roteiro físico executado em 2026-12-04 (`PHASE_3_REVIEW_DEVICE_RESULTS.md`): R1–R4, R5b, R6, R7 e R8 DEVICE_VERIFIED; R5a (busca no Wi-Fi de casa) PENDING. Driver v0.4 testado na configuração padrão e restaurado. Sunshine: compatível pelo código, sem teste físico.

**Encerramento (2026-12-04): Fase 3 CONCLUÍDA COM RESSALVAS** (aprovação do usuário). Referência estável validada fisicamente: commit **3440e0b**, build 8, CI **47335455197**, tag `v0.2.0-ios-phase3`, IPA `artifacts/phase3-final/StormVR-3440e0b-unsigned.ipa` (SHA-256 `0e542e802e1b1b71b9d18a04cd63bea75a562157e23e36b30baa8dfda74c25e0`). Todas as melhorias da revisão (diagnóstico do PCLink, despareamento dividido, `IP:porta`, busca Bonjour, tela de diagnóstico SteamVR) ficam preservadas.

Pendências explícitas da Fase 3. **Nenhuma está resolvida ou validada fisicamente:**

| # | Pendência | Estado (não resolvida, não validada fisicamente) | Referência |
|---|---|---|---|
| P3-1 | **R5a:** descoberta Bonjour (`_nvstream._tcp`) pelo Wi-Fi doméstico | PENDING. Validada só pelo Acesso Pessoal USB (R5b). Se falhar, vira limitação; o cadastro por IP continua | `PHASE_3_REVIEW_DEVICE_RESULTS.md` R5 |
| P3-2 | **R5c:** recuperação automática da busca após `DefunctConnection` (-65569) | BUILD_VERIFIED (CI 47335455197). O erro foi visto no aparelho em c6fd26c, mas não se repetiu no reteste com 3440e0b: **recuperação não observada fisicamente** | `PHASE_3_REVIEW_DEVICE_RESULTS.md` R5 |
| P3-3 | **Driver v0.4** com o agente instalado e autorização obrigatória (`ctl_require_auth`) | PENDING. Só a configuração padrão foi testada (R8: aceitou sem autorização). O app não contorna nem imita o agente | `LIMITATIONS.md` L-19 |
| P3-4 | **Sunshine:** validação física | PENDING, prevista para a **Fase 9**. Compatível só pela leitura do código | Fase 9 |
| P3-5 | **Keychain:** o teste automatizado continua pulado no CI (bundle de testes sem app hospedeiro) | Limitação do ambiente de testes automatizados. No aparelho só há evidência indireta: o pareamento persistiu após atualizar o IPA e fechar o app | `LIMITATIONS.md` L-22 |
| P3-6 | **TCP na rede Wi-Fi de visitantes:** o UDP chegava ao PC, mas nenhum TCP chegava ao Apollo | Provável restrição externa (isolamento de clientes), **não comprovada** | `LIMITATIONS.md` L-23 |

**A Fase 4 foi autorizada pelo usuário em 2026-12-04** e está em andamento (ver abaixo). As pendências P3-1..P3-6 continuam abertas.

## Fase 4 — Rastreamento da cabeça
**Entregas**
- `MotionSource`, `HeadPoseEstimator` (3DoF, predição, recentro, extras lean/barômetro).
- `ARTrackingSource` (6DoF + fusão de yaw + acelerômetro).
- Tela "Rastreamento" (substitui o `PoseService` em primeiro plano).
- Renderizador mínimo estéreo (grade de referência) para validar visualmente.

**Evidências:** testes das conversões (vetores tirados do Kotlin); no aparelho, HMD no SteamVR em 3DoF e 6DoF, recentro e extras.
**Estimativa:** 4–7 dias. Lógica de cabeça em `VrRenderer` (cerca de 400 linhas relevantes) + `HeadTracker`/`HeadExtras`/`PoseSender`, mais o mapeamento de eixos em paisagem.
**Riscos:** R7.

**Estado (2026-12-04):** IMPLEMENTED — 3DoF (CoreMotion), 6DoF (ARKit), recentro, validação e envio pelo `PCLink`,
hub de câmera para a Fase 5, renderizador estéreo de diagnóstico, tela de rastreamento e testes (`HEAD_TRACKING.md`,
`PHASE_4_REPORT.md`). Extras de inclinação/barômetro (flags 2) ficaram para a Fase 8. **A Fase 4 só será considerada
concluída após a validação física do usuário** (`PHASE_4_DEVICE_TEST.md`). **Encerrada com ressalvas em 2026-12-04**
(`PHASE_4_DEVICE_RESULTS.md`; pendências P4-1..P4-6 em `VALIDATION_SUMMARY.md`). Fase 5 autorizada. Estratégia a partir
daqui: paridade funcional de todas as fases primeiro; testes físicos longos e casos de borda ficam como pendências para a
integração final e o Pull Request.

## Fase 5 — Rastreamento das mãos
**Entregas**
- `StormCore/Hands` (solver, prior, filtros, pinça, cursor, DotDetector), com testes de vetor gerados a partir do Kotlin original. Para isso, um pequeno harness JVM roda as funções Kotlin puras com entradas gravadas. Esse harness fica **fora** de `Source/android`, em `Source/ios/Tests/golden/`.
- `HandTrackerService` (ARKit → BGRA → MediaPipe `.video`, GPU/CPU, auto-tune).
- Renderização das mãos no renderizador mínimo; envio KBH1 para 5557.

**Evidências:** testes de vetor; no aparelho, 2 mãos, lateralidade, profundidade com régua, pinça → trigger no SteamVR (driver sem modificação); FPS de inferência medido.
**Estimativa:** 6–10 dias. `HandTracker.kt` tem 877 linhas, mais `HandPrior`/`DotDetector`, conversão de imagem e ajuste fino no aparelho.
**Riscos:** R1, R6, R7.

**Estado (2026-12-04): ENCERRADA COM RESSALVAS pelo usuário.** Build 15 (3570621, CI 47393848402, 165 testes): no iPhone SE 2,
3DoF, 2 mãos com lados corretos, imagem em pé, 59/60 qps (9 ms/quadro na GPU), pinça liga/solta; no SteamVR o controle segue a
mão. Pendências P5-2..P5-9 (`PHASE_5_REPORT.md`). Feito: núcleo
portado 1:1 (`StormTracking/Hands`), MediaPipe `.video` com GPU→CPU e auto-ajuste, quadros do ARKit (6DoF) e da
AVFoundation (3DoF), envio KBH1, diagnóstico 2D. Ficou para depois: cursor/arrastar/zoom, toque no teclado e mãos em 3D
(Sala VR, Fase 7); controle de pontos (F-HT-09); harness JVM (os testes usam esperados independentes).

## Fase 6 — Streaming de vídeo e áudio (Moonlight/Apollo)
**Entregas**
- Ponte C (callbacks de decodificação, áudio e conexão).
- `VideoDecoder` VideoToolbox (H.264/HEVC; AV1 só se houver hardware).
- `AudioRenderer` Opus.
- `InputSender` (mouse, toque, teclado, gamepad); keep-alive por IDR.
- Tela de stream em tela cheia (F-ML-13) com os 3 modos de mouse.

**Evidências:** stream de 15 min a 1080p60 HEVC sem travar; latência medida; entradas validadas no PC.
**Estimativa:** 6–10 dias. O núcleo C é reaproveitado; o trabalho está na ponte, no decodificador e no áudio (equivalente ao `MediaCodecDecoderRenderer`, ao `AndroidAudioRenderer` e ao glue JNI).
**Riscos:** R3, R1.

**Estado (2026-12-04): ENCERRADA COM RESSALVAS pelo usuário.** Referência: commit **030cfe7**, build 0.1.0 (20), CI 47407427286, 182 testes. Validada no iPhone SE 2: HEVC
1080p, áudio, mouse absoluto e touchpad, Desktop e Big Picture, sair/encerrar (`PHASE_6_REPORT.md`). Pendentes:
15 min a 1080p60, latência ponta a ponta, gamepad, toque nativo (P6-2..P6-5). Gamepad → PC (MoonPad) fica para a fase dos controles.

## Fase 7 — Renderização VR completa
**Estado (2026-12-04): ENCERRADA COM RESSALVAS pelo usuário.** Referência 8d9c61d (CI 47412428245, 195 testes); pendentes P7-1..P7-4 (`PHASE_7_REPORT.md`).

**Entregas**
- Shaders MSL: sala (uModes 1-8), tela curva/plana, lente, lasers, passthrough, tela cheia, SBS.
- `ScreenContent` com a textura do Moonlight na tela virtual.
- Painéis com Core Graphics (teclado, toolbar, status); modo leve.
- **Protótipo do navegador em textura** (comparar as técnicas de L-08 e medir).

**Evidências:** comparação visual com capturas do Android (o usuário fornece capturas do app original); FPS e tempo de GPU medidos.
**Estimativa:** 7–12 dias. `VrRenderer.kt` tem 1.836 linhas, incluindo cerca de 400 de shaders.
**Riscos:** R2, R1.

## Fase 8 — Interface e funcionalidades adicionais
**Estado (2026-12-05): CÓDIGO CONCLUÍDO, testes no aparelho pendentes.** Implementado: interação completa da sala, teclado, passthrough, gamepad/MoonPad, extras do 3DoF, tela inicial da Sala, Home da telona (navegador, Moonlight, StormSaber), StormSaber avulso e na telona com o ponteiro do sabre, controles ESP32 (UDP/BLE), modo controle 3DoF com editor de botões, controle 6DoF com bolinhas, controles como lasers, abas de ajustes e licenças. Fora: posição do celular-controle pela câmera dele (ARCore) e os apps do Android na TV (sem equivalente no iOS). Testes: `PHASE_8_CHECKLIST.md`. Relatório: `PHASE_8_REPORT.md`.

**Entregas**
- Interação completa da sala (`VrRoomActivity`: 2.322 linhas; pick, interact, cursor, teclado, poke, dwell, tela cheia, gamepad/`padButton`).
- Navegador VR final (de acordo com o resultado do protótipo).
- `MoonlightPane` na sala (laser → mouse/toque).
- StormSaber (lógica, render Metal, biblioteca ZIP, Ogg).
- Modo controle 3DoF/6DoF; BLE ESP32 + relay; UDP de controles; GameController/Joy-Con + tela de mapeamento.
- Configurações e licenças.

**Evidências:** roteiro físico por funcionalidade (`TEST_PLAN.md` §3).
**Estimativa:** 12–20 dias. É a fase de maior volume: `VrRoomActivity`, `StormSaberPane` (968 linhas), `ControllerActivity` (31 KB), `TvApps`, `GamepadMap`, `BleController`.
**Riscos:** R2, R9.

## Fase 9 — Integração completa
**Estado (2026-12-08): CÓDIGO CONCLUÍDO, testes no aparelho pendentes.** `EXTRA_TRACK_ONLY` portado: no 6DoF, "Abrir rastreamento 6DoF" abre a Sala em `trackSession` (tela cheia, Modo PC ligado, Moonlight na telona pelo painel; Voltar fecha), como no `MainActivity.toggle`. Saiu o "Abrir em: Modo PC" da tela Moonlight, que o original não tem. A sessão de 30 min no SteamVR e o Sunshine dependem do aparelho e do PC.

**Entregas:** todos os fluxos juntos (sala + mãos + Moonlight + Modo PC + controles); `EXTRA_TRACK_ONLY` (SteamVR jogável via Apollo); persistência completa; diagnóstico.
**Evidências:** sessão de 30 min jogando um título SteamVR via Apollo com cabeça 6DoF e mãos. Inclui a validação física com **Sunshine** (pendência P3-4 da Fase 3).
**Estimativa:** 4–8 dias.

## Fase 10 — Testes, otimização e validação física
**Estado (2026-12-08): REVISÃO DE CÓDIGO CONCLUÍDA; parte física pendente.** Todos os setores comparados com o Android (tabela de auditoria do `REGISTRO_DO_PORT.md`), invenções corrigidas e o relatório em `RELATORIO_ORIGINAL_X_INVENTADO.md`. Faltam os testes no aparelho com o óculos, Instruments e a política térmica.

**Entregas:** campanha de medição (`TEST_PLAN.md` §4); otimizações guiadas por Instruments; política térmica; atualização da matriz para `DEVICE_VERIFIED` onde houver evidência; relatório final de incompatibilidades.
**Estimativa:** 5–10 dias, fortemente dependentes de rodadas de teste no aparelho.

---

## Total estimado
**52–92 dias de engenharia** (Fases 2–10). A faixa larga reflete riscos ainda abertos: navegador em textura, térmica do A13 e compilação cruzada. Ela será revista ao fim da Fase 2 e da Fase 5, os dois pontos de maior incerteza.

## Pontos de decisão do usuário
1. Ao fim da Fase 2: confirmar a instalação do IPA e o método de assinatura (Apple ID gratuito ou pago).
2. Ao fim do protótipo do navegador (Fase 7): aceitar a técnica escolhida e suas limitações.
3. F-ML-16 (`Stereo3DRenderer`, código morto): portar como recurso novo ou não.
4. F-HT-11 e F-ML-15 (extras não existentes no original): incluir ou não.
5. Se a térmica no SE 2020 impedir o uso simultâneo de todos os subsistemas: definir quais combinações priorizar. O escopo **não** é reduzido sem essa autorização.
