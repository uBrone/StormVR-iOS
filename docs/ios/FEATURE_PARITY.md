# StormVR — Matriz de equivalência funcional Android → iOS

> Fase 1 (2026-12-03), revisada na Fase 2 (2026-12-03) e na Fase 3 (2026-12-04: protocolo, PCLink, HTTP/pareamento — ver `PHASE_3_REPORT.md`, `PHASE_3_REVIEW.md` e `PHASE_3_REVIEW_DEVICE_RESULTS.md`; Fase 3 **concluída com ressalvas**, referência 3440e0b / build 8 / CI 47335455197 / tag `v0.2.0-ios-phase3`). Na Fase 2 só foram implementados itens de casca (tela inicial parcial, apoio, preferências básicas, diagnóstico e licenças), sem nenhuma validação de compilação ainda; o resto continua `NOT_STARTED`. As funcionalidades sem caminho técnico legítimo no iOS aparecem como `BLOCKED`, com justificativa e alternativa em `LIMITATIONS.md`.
> Estados: `NOT_STARTED` · `IN_PROGRESS` · `IMPLEMENTED` · `BUILD_VERIFIED` · `DEVICE_VERIFIED` · `BLOCKED`.
> Viabilidade: **Alta** (equivalente direto), **Média** (equivalente com trabalho ou risco relevante), **Baixa** (só parcial), **Nenhuma**.
> Caminhos curtos: `vr/` = `Source/android/app/src/main/java/com/stormvr/app/vrroom/`, `app/` = `.../com/stormvr/app/`, `mlc/` = `Source/android/moonlightcore/src/main/`.

## Resumo

| Grupo | Itens | Alta | Média | Baixa | Nenhuma (BLOCKED) |
|---|---|---|---|---|---|
| VR (F-VR) | 14 | 13 | 1 | 0 | 0 |
| Mãos (F-HT) | 11 | 8 | 3 | 0 | 0 |
| SteamVR / PC (F-PC) | 4 | 3 | 1 | 0 | 0 |
| Moonlight / Apollo (F-ML) | 16 | 13 | 2 | 0 | 1 |
| Controles (F-CTL) | 11 | 7 | 2 | 1 | 1 |
| Interface (F-UI) | 6 | 4 | 1 | 1 | 0 |
| StormSaber (F-SAB) | 4 | 3 | 1 | 0 | 0 |
| Config / diag. (F-SET, F-DIAG) | 3 | 3 | 0 | 0 | 0 |
| Android-only (F-AND) | 3 | 0 | 0 | 1 | 2 |

## Estado consolidado na Fase 8 (2026-12-04), atualizado na Fase 10 (2026-12-08)

> **Fase 10 (2026-12-08):** revisão de código concluída; o que é igual ao original, o que foi inventado e corrigido e o que o iOS obriga a adaptar está em `RELATORIO_ORIGINAL_X_INVENTADO.md`. Nesta tabela, as linhas F-HT-09, F-CTL-05, F-UI-02, F-SAB-04 e F-ML-08 foram atualizadas. Todas as funções do original que o iPhone permite estão portadas; ficam de fora só as BLOCKED (L-02, L-03, L-04, L-07) e o AV1 (L-10). Nada novo foi testado no aparelho.

> Esta tabela **substitui** as linhas "Impl./Valid." das seções 1–9 abaixo para os itens listados. Essas linhas ficaram congeladas no estado da Fase 5. Termos: `IMPLEMENTED` = está no código; `BUILD_VERIFIED` = compila no CI e tem testes automáticos (CI 47456920800, 80b1416: 249 testes); `DEVICE_VERIFIED` = validado no aparelho (só o que o usuário confirmou nos roteiros das Fases 6 e 7); `PENDING` = falta a validação física. Detalhes: `PHASE_8_REPORT.md`.

| Item | Implementação | Validação física |
|---|---|---|
| F-VR-01 Estéreo, IPD, separação | BUILD_VERIFIED (Fase 7) | parcial (Fase 7, sem VR Box); IPD e separação PENDING (P7-3) |
| F-VR-02 Lente e FOV | BUILD_VERIFIED (Fase 7) | PENDING (P7-3, precisa do VR Box) |
| F-VR-03 Sala 3D | BUILD_VERIFIED (Fase 7) | DEVICE_VERIFIED (Fase 7, item 1) |
| F-VR-04 Telona: curva/plana, órbita, redimensionar, mover | BUILD_VERIFIED (Fase 8: cantos, barra de mover, curva) | PENDING (P8-1) |
| F-VR-05 Cabeça 3DoF e recentro | BUILD_VERIFIED (Fase 4) | DEVICE_VERIFIED (Fase 7, item 2) |
| F-VR-06 6DoF (ARKit) | BUILD_VERIFIED (Fase 4) | PENDING (P4-1, P4-2) |
| F-VR-07 Extras 3DoF (inclinar, barômetro) | BUILD_VERIFIED (Fase 8; barômetro = `CMAltimeter`) | PENDING (P8-4) |
| F-VR-08 Passthrough | BUILD_VERIFIED (Fase 8, **monocular**) | PENDING (P8-1) |
| F-VR-09 Modo leve | BUILD_VERIFIED (Fase 8, escala 0,7) | PENDING |
| F-VR-10 Tela cheia com multitoque | BUILD_VERIFIED (Fase 8) | PENDING |
| F-VR-11 Conteúdo 3D SBS | BUILD_VERIFIED (Fase 8) | PENDING |
| F-VR-12 Dwell 1200 ms | BUILD_VERIFIED (Fase 8) | PENDING (P8-1) |
| F-VR-13 Teclado VR (F-keys, Win, poke) | BUILD_VERIFIED (Fase 8) | PENDING (P8-1) |
| F-VR-14 Barra de ferramentas e painéis | BUILD_VERIFIED (Fase 8) | PENDING (P8-1) |
| F-HT-05 Pinça, cursor, arrastar | BUILD_VERIFIED (Fase 8: One Euro, congelamento, zona morta) | clique DEVICE_VERIFIED (Fase 7, item 4); mira nova PENDING (P7-1) |
| F-HT-06 Digitar com o indicador | BUILD_VERIFIED (Fase 8) | PENDING |
| F-HT-07 Mãos em 3D | BUILD_VERIFIED (Fase 7) | DEVICE_VERIFIED (Fase 7, item 3) |
| F-HT-09 Controle de pontos 6DoF | BUILD_VERIFIED (Fase 8: 14 bolinhas `DotPattern` no controle, `DotDetector` na Sala, calibração) | PENDING |
| F-PC-02 Modo PC na sala | BUILD_VERIFIED (Fase 7) | PENDING (P7-2, `P7-2_ROTEIRO_STEAMVR.md`) |
| F-ML-05 Iniciar/retomar/encerrar | BUILD_VERIFIED (Fase 6) | DEVICE_VERIFIED (Fase 6) |
| F-ML-06 Vídeo por hardware | BUILD_VERIFIED (Fase 6) | HEVC 1080p DEVICE_VERIFIED (Fase 6); 15 min PENDING (P6-2) |
| F-ML-07 Áudio Opus | BUILD_VERIFIED (Fase 6) | DEVICE_VERIFIED (Fase 6) |
| F-ML-08 Resolução, FPS, bitrate | BUILD_VERIFIED (Fase 10: mesmas opções do `MoonlightActivity`: 720p/1080p/1440p/nativa, 30–120 fps, 10–80 Mbps) | PENDING |
| F-ML-09 Mouse e toque nativo | BUILD_VERIFIED (Fases 6 e 8) | mouse DEVICE_VERIFIED (Fase 6); toque nativo PENDING (P6-5) |
| F-ML-10 Teclado para o PC | BUILD_VERIFIED (Fase 8: texto e VK pela sala) | PENDING (P8-1) |
| F-ML-11 Gamepad → Xbox 360 (Start 2×) | BUILD_VERIFIED (Fase 8, `StreamPad`) | PENDING (P6-4) |
| F-ML-12 Stream na telona + laser/pinça | BUILD_VERIFIED (Fases 7 e 8) | DEVICE_VERIFIED (Fase 7, itens 1 e 4) |
| F-ML-13 Tela cheia fora da VR | BUILD_VERIFIED (Fase 6) | DEVICE_VERIFIED (Fase 6) |
| F-ML-14 Keep-alive por IDR (1,2 s) | BUILD_VERIFIED (Fase 6) | PENDING |
| F-CTL-01 ESP32 por BLE | BUILD_VERIFIED (Fase 8; parser testado; comando de calibrar não portado) | PENDING (P8-3) |
| F-CTL-02 BtForward | BUILD_VERIFIED (Fase 8; pacotes testados byte a byte) | PENDING (P8-3) |
| F-CTL-03 Controles por UDP | BUILD_VERIFIED (Fase 8, unicast 5555/5558) | PENDING (P8-3) |
| F-CTL-04 Modo controle 3DoF | BUILD_VERIFIED (Fase 8) | PENDING (P8-3) |
| F-CTL-05 Modo controle 6DoF | BUILD_VERIFIED (Fase 10: pela câmera do controle com ARKit no lugar do ARCore, `ArPose6`; pelas bolinhas na Fase 8; pacote de 54 B para o PC) | PENDING |
| F-CTL-06 Botões de volume | BLOCKED (L-07) | — |
| F-CTL-07 Gamepad | BUILD_VERIFIED (Fase 8; remapeamento pelos Ajustes do iOS) | PENDING |
| F-CTL-08 Joy-Cons | IMPLEMENTED pelo GameController (como qualquer gamepad; sem código específico) | PENDING |
| F-CTL-09 Dedos como controles (FingerAim) | BUILD_VERIFIED (Fase 8, StormSaber) | PENDING |
| F-CTL-10 ControllerHub | BUILD_VERIFIED (Fase 8; também como lasers na sala) | PENDING (P8-3) |
| F-UI-01 Navegador na tela VR | BUILD_VERIFIED (Fase 8: `WKWebView` capturado + JavaScript, L-08); barra e URL com testes | PENDING (P8-1) |
| F-UI-02 TV (TvHome) | BUILD_VERIFIED (Home da telona com Navegador, Moonlight e StormSaber; a peça Apps mostra "não disponível no iOS", L-02) | PENDING |
| F-UI-04 Abas de configuração | BUILD_VERIFIED (Fase 8) | PENDING |
| F-UI-06 Tela imersiva | BUILD_VERIFIED (barras ocultas nas telas VR) | DEVICE_VERIFIED (Fase 7) |
| F-SAB-01 Músicas e ZIP | BUILD_VERIFIED (Fase 8) | PENDING (P8-2) |
| F-SAB-02 Jogabilidade | BUILD_VERIFIED (Fase 8) | PENDING (P8-2) |
| F-SAB-03 Áudio sincronizado | BUILD_VERIFIED (Fase 8, stb_vorbis + AVAudioEngine) | PENDING (P8-2) |
| F-SAB-04 StormSaber + atribuição | BUILD_VERIFIED (avulso e dentro da telona, ponteiro do sabre nos menus, revisado na Fase 10) | PENDING (P8-2) |
| F-DIAG-02 Licenças | BUILD_VERIFIED (stb_vorbis e OpenSaberVR na Fase 8) | PENDING |

## Pendências explícitas do encerramento da Fase 3

Referência estável: commit **3440e0b**, build 8, CI **47335455197**, tag `v0.2.0-ios-phase3`, IPA `artifacts/phase3-final/StormVR-3440e0b-unsigned.ipa` (SHA-256 `0e542e802e1b1b71b9d18a04cd63bea75a562157e23e36b30baa8dfda74c25e0`). **Nenhuma pendência abaixo está resolvida ou validada fisicamente.**

| # | Pendência | Estado (não resolvida, não validada fisicamente) | Referência |
|---|---|---|---|
| P3-1 | **R5a:** descoberta Bonjour (`_nvstream._tcp`) pelo Wi-Fi doméstico | PENDING. Validada só pelo Acesso Pessoal USB (R5b). Se falhar, vira limitação; o cadastro por IP continua | `PHASE_3_REVIEW_DEVICE_RESULTS.md` R5 |
| P3-2 | **R5c:** recuperação automática da busca após `DefunctConnection` (-65569) | BUILD_VERIFIED (CI 47335455197). O erro foi visto no aparelho em c6fd26c, mas não se repetiu no reteste com 3440e0b: **recuperação não observada fisicamente** | `PHASE_3_REVIEW_DEVICE_RESULTS.md` R5 |
| P3-3 | **Driver v0.4** com o agente instalado e autorização obrigatória (`ctl_require_auth`) | PENDING. Só a configuração padrão foi testada (R8: aceitou sem autorização). O app não contorna nem imita o agente | `LIMITATIONS.md` L-19 |
| P3-4 | **Sunshine:** validação física | PENDING, prevista para a **Fase 9**. Compatível só pela leitura do código | Fase 9 |
| P3-5 | **Keychain:** o teste automatizado continua pulado no CI (bundle de testes sem app hospedeiro) | Limitação do ambiente de testes automatizados. No aparelho só há evidência indireta: o pareamento persistiu após atualizar o IPA e fechar o app | `LIMITATIONS.md` L-22 |
| P3-6 | **TCP na rede Wi-Fi de visitantes:** o UDP chegava ao PC, mas nenhum TCP chegava ao Apollo | Provável restrição externa (isolamento de clientes), **não comprovada** | `LIMITATIONS.md` L-23 |

## Classificação dos itens (revisão da Fase 2)

Os 72 itens da matriz não são todos "funcionalidades do original". Separação:

| Categoria | Itens | Conta para a paridade? |
|---|---|---|
| **Funcionalidades do código publicado** (Android, `main` = código de `Source/`) | **64 itens** = 72 menos os 8 das linhas abaixo (F-AND-01/02/03, F-CTL-11, F-ML-16, F-ML-15, F-DIAG-02, F-HT-11); F-ML-03 continua, como IP manual | Sim |
| **Somente Android** (sem caminho técnico no iOS; `BLOCKED`) | F-AND-01, F-AND-02, F-AND-03 *(este parcial)*, F-CTL-11 (S Pen), F-ML-16 (2D→3D: código morto no original) | Não; justificativa em `LIMITATIONS.md` |
| **Melhorias opcionais** (não existem no código publicado) | F-ML-15 (extensões do Apollo presentes no core, sem uso), parte mDNS de F-ML-03 | Não |
| **Obrigação de licença** (não é funcionalidade) | F-DIAG-02 (tela de licenças, exigida pela AGPL-3.0/GPL-3.0 e pelas licenças de terceiros) | Não; obrigatória |
| **Existe só no binário v0.4** (fonte não publicado) | F-HT-11 e os itens V04-xx abaixo | Ver decisão pendente |

### Funcionalidades da release v0.4 sem código-fonte publicado (verificado na Fase 2)
O código de `Source/` é idêntico ao `main` do GitHub (433 arquivos conferidos por SHA-1 de blob), mas **está atrás das releases v0.2–v0.4**. O APK `StormVR.SEM.ARcore.apk` da release v0.4 (27/11/2026) declara **25 classes de nível superior que não existem no fonte**. O método está em `AUDIT.md` §19. Por grupo:

| ID provisório | Funcionalidade (inferida pelo nome da classe e pelas strings; **não** verificada em execução) | Classes no APK v0.4 |
|---|---|---|
| V04-01 | Mãos sem ARCore (câmera comum + pose 3DoF) | `HandCameras`, `SimpleHand`, `HandStabilizer`, `HandPrefs`, `HandsSettingsUi`, `CursorFilter` |
| V04-02 | Descoberta do PC por broadcast UDP (255.255.255.255) e lista de aparelhos | `net/Discovery`, `moonlight/PcDiscovery`, `net/DevicesSection` |
| V04-03 | Autorização do celular no PC (agente `stormvr_agent.exe` do driver v0.4) | `net/AuthPrompt`, `net/AuthorizedUi` |
| V04-04 | Fluxo guiado do SteamVR e ajuda de pareamento | `SteamVrFlow`, `PairingHelp`, `FirstRunTip`, `WelcomeText` |
| V04-05 | Joy-Con (seção própria de configuração) | `JoyConSection` |
| V04-06 | Modo desenvolvedor, registro de falhas, verificação de atualização | `DevUi`, `CrashLog`, `UpdateChecker` |
| V04-07 | Outros (navegação, atitude da cabeça, câmera no StormSaber, root) | `AppNav`, `StormActivity`, `HeadAttitude`, `StormSaberCamera`, `RootAccess`, `shizuku/IShellService` |
| V04-08 | 4 músicas padrão do StormSaber (`assets/stormsaber/songs/*/song.ogg`) | recursos |

Estado: **BLOCKED (falta o código-fonte)**. Portar a partir do comportamento observado seria inventar implementação e, no caso do V04-03, **inventar protocolo**, o que é vedado. Caminhos legítimos, a decidir pelo usuário:
1. pedir ao autor o fonte correspondente da v0.4. A AGPL-3.0 obriga quem distribui o binário a oferecer o fonte;
2. o usuário autorizar a análise do APK/driver v0.4 (descompilação para interoperabilidade) e só então documentar e portar.

Até lá, a paridade-alvo é o **código publicado**. O risco prático está em `LIMITATIONS.md` L-19: se o driver v0.4 exigir a autorização do agente, um cliente que só fala o protocolo publicado pode ser bloqueado.

Formato de cada item: **ID — Nome** · Descrição · Originais · Dependências · Proposta iOS · Viabilidade · Riscos · Aceitação · Impl. · Valid.

---

## 1. Realidade virtual (F-VR)

**F-VR-01 — Renderização estereoscópica SBS, IPD e separação**
- Descrição: duas viewports lado a lado; olho deslocado ±IPD/2; separação entre as imagens em mm convertida pelo DPI físico.
- Originais: `vr/VrRenderer.kt` `onDrawFrame` 834-890, `renderEye` 1016-1025, `updateSepFrac` 231-235; `vr/VrState.kt` (`ipd`, `sep`).
- Dependências: F-VR-05, F-SET-01.
- iOS: `MTKView` em paisagem, duas viewports e scissor no mesmo encoder; DPI do iPhone SE 2020 = 326 ppi (constante por modelo, porque o iOS não expõe `xdpi`).
- Viabilidade: Alta.
- Riscos: tabela de DPI por modelo.
- Aceitação: IPD de 50-80 mm altera a paralaxe medida em captura de tela; `sep` desloca as imagens exatamente `sep/2` mm em cada lado (régua na tela).
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-02 — Correção de distorção da lente e FOV**
- Descrição: passe de pós-processamento `sc = 1 + k1·r² + k2·r⁴` com aspecto e separação; FOV de 60-120°.
- Originais: `VrRenderer.kt` `LENS_FS` 58-81, `makeLensTarget` 737-768, `lensPass` 802-826; UI k2 = 1,6·k1 (`VrRoomActivity.kt:538-541`).
- Dependências: F-VR-01.
- iOS: render-to-texture + passe de tela cheia em MSL com a mesma fórmula.
- Viabilidade: Alta.
- Riscos: nenhum relevante.
- Aceitação: captura de tela iOS e Android com os mesmos k1/k2 sobre uma grade de teste, com diferença de pixel abaixo de 1%.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-03 — Sala virtual 3D procedural**
- Descrição: piso, paredes, teto, tapete, janela noturna, estante, móveis, iluminação "ambilight" da tela.
- Originais: `VrRenderer.kt` `ROOM_FS` 1587-1708, `drawRoom` 1476-1524.
- Dependências: F-VR-01.
- iOS: tradução GLSL → MSL dos `uMode` 1-8 e da geometria em caixas.
- Viabilidade: Alta.
- Riscos: precisão de `sin`-hash diferente na GPU Apple (visual).
- Aceitação: comparação visual lado a lado aprovada pelo usuário.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-04 — Tela virtual curva/plana, órbita, redimensionar e mover**
- Descrição: curvatura `K = 1/(dist·1.25)`, 48 colunas, interseção de raio, cantos, barra de mover, órbita (az/el) e rotação (yaw/pitch/roll).
- Originais: `vr/VrState.kt` (`curveK` 195, `screenXf` 211-225, `intersectLocal` 282-315, `updateGeom` 317-342); `SURF_VS` 1711-1742; `VrRoomActivity.interact` 1834-1912.
- Dependências: F-VR-01, entrada (F-HT-05, F-CTL-*).
- iOS: portar a matemática para Swift `simd`; vertex shader MSL.
- Viabilidade: Alta.
- Riscos: nenhum relevante.
- Aceitação: testes unitários de interseção com os mesmos resultados do Kotlin (tolerância 1e-5); no aparelho, arrastar cantos e barra.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-05 — Rastreamento de cabeça 3DoF, predição e recentro**
- Descrição: game rotation vector, remapeamento por orientação, predição pelo giroscópio (`predms`), recentro por yaw (botão Y, toolbar, PcLink).
- Originais: `VrRenderer.kt` `startSensors` 124-129, `predictRotation` 212-239, `updateHead` 902-972; `app/HeadTracker.kt`.
- Dependências: nenhuma.
- iOS: `CMMotionManager.deviceMotion` com referência `.xArbitraryZVertical` (sem magnetômetro, equivalente ao "game rotation vector"), `CMMotionManager` a 100-200 Hz e predição com `rotationRate`.
- Viabilidade: Alta.
- Riscos: drift de yaw diferente do Android [D].
- Aceitação: teste unitário da conversão para quaternion SteamVR; no aparelho, recentro alinha o yaw em até 2°; drift medido em 5 min (registrar, sem meta prévia).
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-06 — Rastreamento 6DoF (ARCore → ARKit) com fusão IMU**
- Descrição: posição da câmera AR, fusão de yaw AR×IMU, velocidade assistida pelo acelerômetro, limites de ±1,6 m.
- Originais: `VrRenderer.kt` `updateAr` 325-426, `updateHead` 935-955, 246-275; `VrRoomActivity.startAr` 986-1033.
- Dependências: F-VR-05.
- iOS: `ARWorldTrackingConfiguration`; `ARCamera.transform` (mesmos eixos do ARCore); manter a fusão de yaw e o filtro.
- Viabilidade: Alta.
- Riscos: térmica (R1); recentro em paisagem invertida.
- Aceitação: deslocamento de 50 cm medido com fita, com erro de até 5 cm [D]; posição publicada no pacote STH1 com `flags = 1` e `trackingMode = 1`.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-07 — Extras 3DoF: inclinação lateral e altura por barômetro**
- Originais: `app/HeadExtras.kt`; `VrRoomActivity.tickExtras` 1218-1227.
- Dependências: F-VR-05.
- iOS: lean pelo quaternion (Core Motion); `CMAltimeter.relativeAltitude` (o iPhone SE 2020 tem barômetro).
- Viabilidade: Alta.
- Riscos: `CMAltimeter` entrega cerca de 1 Hz, contra `SENSOR_DELAY_GAME` no Android; resposta mais lenta [D].
- Aceitação: agachar 30 cm altera `pos[1]` do pacote EXTRA no sentido correto.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-08 — Passthrough (modo câmera)**
- Originais: `VrRenderer.kt` 352-364, `drawBackground` 1028-1045.
- Dependências: F-VR-06.
- iOS: `ARFrame.capturedImage` → `CVMetalTextureCache` (Y + CbCr) → shader; projeção de `ARCamera.projectionMatrix`.
- Viabilidade: Alta.
- Riscos: nenhum relevante.
- Aceitação: imagem da câmera em estéreo alinhada ao movimento da cabeça, sem atraso visível perceptível [D].
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-09 — Modo leve**
- Originais: `VrRenderer.applyLite` 926-935; `uLite`.
- iOS: `MTKView.drawableSize` a 70% + flag no shader + mãos em meia resolução.
- Viabilidade: Alta.
- Aceitação: FPS e temperatura medidos com e sem o modo leve.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-10 — Tela cheia (página no celular inteiro, multitoque)**
- Originais: `VrRenderer.drawFullscreen` 771-800; `VrRoomActivity.forwardFullscreenTouch` 1989-2006.
- Dependências: F-UI-01.
- iOS: mostrar o `WKWebView` (ou o stream) diretamente na hierarquia de views, o que dispensa a textura nesse modo.
- Viabilidade: Alta.
- Aceitação: pinça de zoom e rolagem nativas na página.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-11 — Conteúdo 3D SBS (cada olho vê uma metade)**
- Originais: `VrRenderer.kt` 1329-1334.
- iOS: ajuste de UV por olho.
- Viabilidade: Alta.
- Aceitação: vídeo SBS de teste aparece em 3D.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-12 — Clique por olhar (dwell de 1200 ms)**
- Originais: `VrRenderer.updateGaze` 1358-1373, `updateDwell` 1375-1384.
- iOS: portar 1:1.
- Viabilidade: Alta.
- Aceitação: sem controle nem mãos, 1,2 s sobre um botão o aciona uma única vez.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-13 — Teclado virtual VR (ABNT, F-keys, Win, poke)**
- Originais: `vr/VrUi.kt`; `VrRoomActivity.updatePoke` 1710-1751.
- Dependências: F-UI-01, F-ML-10.
- iOS: desenho com Core Graphics para `MTLTexture`. A saída para a página é injetada via JS (`document.execCommand('insertText')` ou `InputEvent`), e para o Moonlight via `LiSendUtf8TextEvent`/`LiSendKeyboardEvent`.
- Viabilidade: Média.
- Riscos: inserir texto em campos de páginas complexas por JS (R2).
- Aceitação: digitar em `<input>` e `<textarea>` de 3 sites de teste; teclas Esc, F5 e Enter funcionam no Moonlight.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-VR-14 — Toolbar, painel de status e painéis de UI VR**
- Originais: `vr/VrUi.kt` (`UiPanel`, toolbar 3000×120, status 1400×120).
- iOS: Core Graphics → textura, atualizada só quando suja.
- Viabilidade: Alta.
- Aceitação: todos os botões da toolbar funcionam pelo laser, pelas mãos e pelo dwell.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

## 2. Rastreamento das mãos (F-HT) — detalhes em `HAND_TRACKING.md`

**F-HT-01 — Captura da câmera traseira + inferência MediaPipe**
- Originais: `vr/HandTracker.kt` 82-84, 215-439, 452-554; `VrRenderer.submitHandFrame` 503-531.
- Dependências: F-VR-06.
- iOS: `ARFrame.capturedImage` → pool BGRA → `MPImage` → `HandLandmarker(.video)`, GPU com fallback para CPU, fila de um slot, auto-tune.
- Viabilidade: Alta.
- Riscos: R1, R6.
- Aceitação: inferência estável no limite `handMaxFps` configurado; FPS medido e registrado.
- Impl.: IMPLEMENTED (Fase 5: quadros do ARKit em 6DoF / AVFoundation em 3DoF → vImage 640×360 BGRA → `HandLandmarker(.video)`, GPU→CPU, fila de um slot, auto-ajuste) · Valid.: PENDING (`PHASE_5_REPORT.md` §6)

**F-HT-02 — Coordenadas 3D estimadas (profundidade por escala, retroprojeção, pose olho→cena)**
- Originais: `HandTracker.process` 660-730.
- iOS: portar 1:1 com intrínsecos do ARKit.
- Viabilidade: Alta.
- Riscos: R7.
- Aceitação: testes de vetor iguais ao Kotlin; erro da palma de até ±5 cm entre 25 e 60 cm [D].
- Impl.: IMPLEMENTED (Fase 5: port 1:1 em `HandCore.swift`; pose olho→cena pelo ARKit ou pelo giroscópio) · Valid.: PENDING (régua 25–60 cm)

**F-HT-03 — Duas mãos simultâneas e identificação esquerda/direita**
- Originais: `HandTracker` 586-606, 749-795.
- iOS: portar o algoritmo de votação e continuidade.
- Viabilidade: Alta.
- Aceitação: lateralidade correta em pelo menos 95% dos quadros de um roteiro gravado [D].
- Impl.: IMPLEMENTED (Fase 5: votação do rótulo, continuidade e posição; opção "2 mãos") · Valid.: PENDING

**F-HT-04 — Suavização (One Euro, HandPrior, velocidade, predição)**
- Originais: `HandTracker` 36-70, 192, 810-824; `vr/HandPrior.kt`; `VrRenderer.updateHands` 534-569.
- Viabilidade: Alta.
- Aceitação: testes unitários com séries gravadas, com saída igual ao Kotlin.
- Impl.: IMPLEMENTED (Fase 5: One Euro, HandPrior, velocidade e `updateHands` no laço de envio; testes com esperados independentes, sem o harness JVM previsto no ROADMAP) · Valid.: PENDING

**F-HT-05 — Gestos: pinça com histerese, cursor, arrastar, zoom com duas mãos**
- Originais: `HandTracker` 92-96, 826-867; `VrRoomActivity.updateHandsAndTriggers` 1567-1700, `handAimPoint` 1524-1559, `interact` 1834-1912.
- iOS: portar a máquina de estados. O "toque multiponto" na página vira eventos JS `pointer*`/`touch*` sintéticos (ver F-UI-01).
- Viabilidade: Média.
- Riscos: zoom por pinça em páginas via JS (R2).
- Aceitação: pinçar = clique; pinçar e arrastar = rolagem; duas mãos = zoom em página de teste.
- Impl.: IN_PROGRESS (Fase 5: pinça com histerese, "fechando" e retenção ao perder a mão; cursor, arrastar e zoom dependem da Sala VR — Fase 7) · Valid.: PENDING

**F-HT-06 — Digitação por toque do indicador no teclado**
- Originais: `VrRoomActivity.updatePoke` 1710-1751.
- Viabilidade: Alta.
- Aceitação: digitar "stormvr" só com o dedo.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-HT-07 — Renderização das mãos (ossos, juntas, palma, bola da pinça)**
- Originais: `VrRenderer.drawHands` 1171-1285; `HAND_FS`.
- iOS: malhas instanciadas em Metal.
- Viabilidade: Alta.
- Aceitação: visual equivalente aprovado pelo usuário.
- Impl.: IN_PROGRESS (Fase 5: só o desenho 2D de diagnóstico dos 21 pontos; mãos em 3D no renderizador VR — Fase 7) · Valid.: NOT_STARTED

**F-HT-08 — Calibração (`handScale`; calibração pelo controle de pontos)**
- Originais: pref `hscale`; `VrRoomActivity` 691-697.
- Viabilidade: Alta.
- Aceitação: o slider muda a profundidade proporcionalmente; o valor é persistido.
- Impl.: IN_PROGRESS (Fase 5: `hscale` persistido, controle 80–130% como o Android; calibração pelo controle de pontos depende de F-HT-09) · Valid.: PENDING

**F-HT-09 — Controle 6DoF de pontos (DotDetector/DotPattern)**
- Originais: `vr/DotDetector.kt`, `app/DotPattern.kt`, `HandTracker.processDots` 617-645.
- iOS: detector portado + tela de padrão de pontos no modo controle do iPhone.
- Viabilidade: Média.
- Riscos: possível bug de rotação no original (R11).
- Aceitação: comportamento igual ao Android com o mesmo padrão; desvio documentado.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-HT-10 — Envio das mãos ao driver (KBH1, 92 B, porta 5557)**
- Originais: `vr/PcLink.kt` 126-176.
- iOS: serializador Swift + `NWConnection` UDP.
- Viabilidade: Alta.
- Aceitação: teste de bytes contra `protocol.h`; no SteamVR, a mão aparece e a pinça vira trigger com o driver **sem modificação**.
- Impl.: IMPLEMENTED (Fase 5: KBH1 92 B pela 5557 no mesmo `PCLink`, ≤ 60 pacotes/s, relativo à cabeça e alinhado ao giro dela, `pcpos`/`pcpinch`) · Valid.: PENDING (mão e trigger no SteamVR)

**F-HT-11 — Modo "NoARKit" (AVFoundation + Core Motion)** *(não existe no código publicado; existe um equivalente **no binário** do APK v0.4 "SEM ARcore": V04-01)*
- Proposta: `AVCaptureSession` traseira + pose 3DoF; útil como fallback térmico.
- Viabilidade: Média.
- Aceitação: mãos funcionam sem ARKit, com profundidade por escala.
- Impl.: IMPLEMENTED (Fase 5, extra: `AVCameraSource` + giroscópio no 3DoF; intrínsecos da câmera ou estimados pelo campo de visão) · Valid.: PENDING

## 3. SteamVR / PC (F-PC) — protocolos em `PROTOCOLS.md`

**F-PC-01 — Envio da cabeça 3DoF (modo "Rastreamento SteamVR")**
- Originais: `app/PoseService.kt`, `app/PoseSender.kt`, `app/HeadTracker.kt`.
- iOS: tela dedicada que envia STH1 em primeiro plano (`isIdleTimerDisabled`) a 120 Hz, com heartbeat de 25 ms.
- Viabilidade: Média, porque sem segundo plano o app precisa ficar aberto (ver `LIMITATIONS.md` L-05).
- Aceitação: o SteamVR mostra o HMD girando; recentro pelo `recenterCount`.
- Impl.: IMPLEMENTED (Fase 4: CoreMotion `.xArbitraryZVertical` → conversões do `HeadTracker.kt` → STH1 pelo `PCLink`, só a porta 5556, recentro no app; `HEAD_TRACKING.md`) · Valid.: PENDING (`PHASE_4_DEVICE_TEST.md` §1)

**F-PC-02 — "Modo PC" na sala VR (cabeça + mãos)**
- Originais: `vr/PcLink.kt`; `VrRoomActivity.kt:1174`.
- Viabilidade: Alta.
- Aceitação: o driver recebe a cabeça 6DoF e as mãos ao mesmo tempo, sem duplicar a cabeça se F-PC-01 estiver ativo.
- Impl.: IN_PROGRESS (Fase 5: cabeça 6DoF e mãos reais saem juntas pelo mesmo `PCLink` na tela de rastreamento; falta a Sala VR, Fase 7) · Valid.: PENDING

**F-PC-03 — Modo "só rastreamento 6DoF" (EXTRA_TRACK_ONLY + Moonlight na tela)**
- Originais: `VrRoomActivity.kt:293-299`.
- Dependências: F-VR-06, F-ML-12.
- Viabilidade: Alta.
- Aceitação: jogo SteamVR jogável com a imagem via Apollo e pose 6DoF [D].
- Impl.: IN_PROGRESS (Fase 4: pose 6DoF da cabeça pelo ARKit com fallback 3DoF explícito — IMPLEMENTED; mãos na Fase 5; Moonlight na tela na Fase 6) · Valid.: PENDING (`PHASE_4_DEVICE_TEST.md` §2)

**F-PC-04 — Identidade (`deviceId`, `session`, `seq`, `timeUs` monotônico)**
- Originais: `app/Prefs.kt` (deviceId), `PoseSender`, `PcLink`.
- Viabilidade: Alta.
- Aceitação: o driver aceita a reconexão após reiniciar o app (nova sessão).
- Impl.: BUILD_VERIFIED (Fase 3, CI 47261096669: `PcIdentity`/`KbtClock`, nova sessão a cada abertura, seq por canal; vetores dourados) · Valid.: **DEVICE_VERIFIED** (A5: sessão nova aceita pelo driver)

## 4. Moonlight / Apollo / Sunshine (F-ML)

**F-ML-01 — Cadastro manual de hosts (IP)**
- Originais: `app/moonlight/MoonlightActivity.kt:45-52`, `MoonlightStore.java:20-34`.
- Viabilidade: Alta.
- Aceitação: adicionar e remover hosts; persistência.
- Impl.: BUILD_VERIFIED (Fase 3, CI 47261096669: adicionar/remover por IP, suite `stormvr_moonlight`, persistência; revisão: `IP:porta` como o Moonlight, certificado por endereço, "Remover" com confirmação quando há pareamento — CI 47323308764) · Valid.: **DEVICE_VERIFIED** com Apollo 0.4.6 (B1, B7, B12); `IP:porta` DEVICE_VERIFIED (R6, `PHASE_3_REVIEW_DEVICE_RESULTS.md`)

**F-ML-02 — Pareamento por PIN (cert RSA-2048, SHA-256/SHA-1, pinning)**
- Originais: `mlc/java/com/limelight/nvstream/http/PairingManager.java:187-316`; `binding/crypto/AndroidCryptoProvider.java`; `NvHTTP.java:138-175`.
- iOS: portar para Swift com Security.framework, ou usar a OpenSSL já necessária ao core. Cert e chave no Keychain.
- Viabilidade: Média.
- Riscos: R4.
- Aceitação: parear com Apollo **e** Sunshine reais; o certificado fixado sobrevive ao reinício.
- Impl.: BUILD_VERIFIED (Fase 3, CI 47261096669: PIN, SHA-256/SHA-1, identidade no Keychain, certificado fixado, restauração em falha; testado contra servidor simulado e vetores do Java) · Valid.: **DEVICE_VERIFIED** com Apollo 0.4.6 (B2–B5, B8, B9, B11); B10: o Apollo não implementa `/unpair` (L-21). Revisão (`PHASE_3_REVIEW.md` itens 7–9, CI 47323308764): "Desparear no PC" confere antes/depois como o Moonlight oficial e, no 404, não apaga nada e orienta o painel; "Apagar só neste celular" separado; aviso distingue certificado do PC trocado de aparelho apagado no painel — **DEVICE_VERIFIED** (R4). B13: **DEVICE_VERIFIED** em instância isolada do Apollo (R6). Sunshine: compatível pelo código, não testado (PENDING)

**F-ML-03 — Descoberta de computadores**
- Original (código publicado): **não existe** mDNS (só IP manual) [V]. O APK v0.4 tem descoberta por broadcast UDP (V04-02), sem fonte publicado.
- iOS: IP manual (paridade) + busca mDNS via `NWBrowser` (`_nvstream._tcp`, o que o Apollo e o Sunshine anunciam [V]), com `NSBonjourServices`; sem entitlement de multicast. O broadcast da v0.4 não foi portado (protocolo sem fonte e exigiria o entitlement).
- Viabilidade: Alta.
- Aceitação: IP manual funcional.
- Impl.: BUILD_VERIFIED (revisão da Fase 3, CI 47323308764: `PCDiscovery`, IP manual mantido) · Valid.: IP manual DEVICE_VERIFIED; busca automática DEVICE_VERIFIED pelo Acesso Pessoal USB com Apple ID gratuito (R5b); Wi-Fi de casa PENDING (R5a); recriação após -65569 BUILD_VERIFIED (CI 47335455197)

**F-ML-04 — Lista de aplicativos + capas (box art)**
- Originais: `NvHTTP.java:783-816`; `vr/TvApps.kt:135-187`.
- Viabilidade: Alta.
- Aceitação: lista e capas iguais às do Android para o mesmo host.
- Impl.: BUILD_VERIFIED (Fase 3, CI 47261096669: `applist` + `appasset` com capas na tela de apps) · Valid.: **DEVICE_VERIFIED** com Apollo 0.4.6 (B6: lista real com capas)

**F-ML-05 — Iniciar, retomar e encerrar sessão**
- Originais: `NvHTTP.java:849-920`; `NvConnection.java:313-373`; `MoonlightSession.endSession`.
- iOS: HTTP em Swift + `LiStartConnection`/`LiStopConnection` do core C.
- Viabilidade: Alta.
- Aceitação: launch, resume e cancel funcionam; os erros 470, 525 e 599 são tratados como no original.
- Impl.: IN_PROGRESS (Fase 3: `launch`/`resume`/`cancel` HTTP implementados e testados contra o simulado, sem interface; a sessão de stream é da Fase 6) · Valid.: NOT_STARTED

**F-ML-06 — Decodificação de vídeo H.264/HEVC/AV1 (8 bits) por hardware**
- Originais: `mlc/java/com/limelight/binding/video/MediaCodecDecoderRenderer.java`, `MediaCodecHelper.java`; `MoonlightSession.java:55-57`.
- iOS: `VTDecompressionSession` com saída em `CVPixelBuffer` IOSurface → `CVMetalTextureCache`. H.264 e HEVC por hardware no A13.
- Viabilidade: Alta (H.264/HEVC); AV1 sem decodificação por hardware no A13.
- Riscos: não anunciar AV1 no A13 (inferência: o hardware AV1 da Apple começa no A17 Pro) [I].
- Aceitação: stream 1080p60 HEVC sem artefatos por 15 min; latência de decodificação medida.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-07 — Áudio Opus estéreo, baixa latência, "tocar no PC"**
- Originais: `mlc/jni/moonlight-core/callbacks.c:203-275`; `binding/audio/AndroidAudioRenderer.java`.
- iOS: Opus (lib C) → `AVAudioEngine`/`AVAudioSourceNode` ou AudioUnit RemoteIO; `AVAudioSession` `.playback` com buffer IO curto; teto de 40 ms de áudio pendente.
- Viabilidade: Alta.
- Aceitação: áudio sincronizado e sem cortes em 15 min.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-08 — Configuração de resolução, FPS e bitrate**
- Originais: `MoonlightStore.java:62-68`; `MoonlightActivity.kt:62-73`.
- Viabilidade: Alta.
- Aceitação: os valores aparecem no `mode=` do `launch` e no painel do Apollo.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-09 — Mouse (absoluto, touchpad, toque nativo)**
- Originais: `app/moonlight/MoonMouse.kt`.
- Viabilidade: Alta.
- Aceitação: os três modos; fallback para absoluto em caso de `-5501`.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-10 — Teclado (UTF-8 e VK) para o PC**
- Originais: `vr/TvApps.kt:199-206`.
- Viabilidade: Alta.
- Aceitação: digitar acentos e "ç"; atalhos como Win.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-11 — Gamepad → Xbox 360 no PC (Start duplo alterna)**
- Originais: `app/moonlight/MoonPad.kt`; `app/GamepadMap.kt:147`.
- Dependências: F-CTL-07.
- iOS: GameController → `LiSendControllerEvent`.
- Viabilidade: Alta.
- Aceitação: o testador de gamepad do Windows mostra todos os eixos e botões.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-12 — Stream na TV da sala VR + laser/pinça → mouse/toque**
- Originais: `vr/TvApps.kt:75-351`; `VrRoomActivity.buildBrowser` 790-888.
- iOS: textura do VideoToolbox desenhada **diretamente** na tela virtual, sem a VirtualDisplay. Elimina um salto de composição; a latência ainda precisa ser medida [D].
- Viabilidade: Alta.
- Aceitação: clicar e arrastar no desktop do PC pelo laser e pela pinça.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-13 — Stream em tela cheia (fora da VR), ajustar ou esticar**
- Originais: `app/moonlight/MoonlightStreamActivity.kt`.
- iOS: `UIViewController` com a camada Metal do vídeo e os gestos de `MoonMouse`.
- Viabilidade: Alta.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-14 — Keep-alive por IDR (1,2 s)**
- Originais: `MoonlightSession.java:89-98`; `mlc/jni/moonlight-core/simplejni.c:274-278`.
- iOS: timer chamando `LiRequestIdrFrame()`.
- Viabilidade: Alta.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-15 — Extensões do Apollo presentes no core e não usadas (virtual display, permissões, server commands, clipboard, OTP)** *(extra opcional)*
- Originais: `NvHTTP.java:412-569, 922-937`; `PairingManager.java:212-227`; `ControlStream.c:234-236, 2054`.
- iOS: expor como opções avançadas depois da paridade.
- Viabilidade: Média.
- Riscos: API do Apollo em evolução (R5).
- Aceitação: `virtualDisplay=1` cria um monitor virtual no Apollo [D].
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-ML-16 — Conversão 2D→3D por IA (`Stereo3DRenderer`, MiDaS)**
- Originais: `mlc/java/com/limelight/utils/Stereo3DRenderer.java`.
- Situação: **código morto no original** (nunca instanciado; o modelo não está nos assets).
- iOS: não há funcionalidade a portar. Fica pendente de decisão do usuário se deve virar recurso novo.
- Viabilidade: Nenhuma (nada a portar).
- Impl.: BLOCKED (decisão do usuário) · Valid.: NOT_STARTED

## 5. Controles (F-CTL)

**F-CTL-01 — Controles ESP32 por BLE (até 2, mão por flag, comandos)**
- Originais: `app/BleController.kt`; `app/ControllerHub.kt`; `esp32_firmware/src/main.cpp:176-199`.
- iOS: `CBCentralManager` com scan filtrado pelo serviço, notify e write sem resposta; desdobramento do `t16`.
- Viabilidade: Alta.
- Riscos: MTU negociado pelo iOS (18 B cabem no mínimo de 20).
- Aceitação: dois ESP32 conectados, cada um na mão correta; o comando de calibrar funciona.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-02 — Relay ESP32-BLE → PC (BtForward)**
- Originais: `app/BtForward.kt`.
- Viabilidade: Alta (em primeiro plano).
- Aceitação: o SteamVR recebe o controle ESP32 conectado ao iPhone.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-03 — Receber controles por UDP na sala (outro celular / ESP32 Wi-Fi)**
- Originais: `app/ControllerUdp.kt:25-80`; `VrRoomActivity.kt:1187`.
- iOS: `NWListener` UDP 5555/5558. Unicast funciona; **broadcast** exige o entitlement de multicast.
- Viabilidade: Média.
- Riscos: L-06.
- Aceitação: um celular em modo controle, enviando para o IP do iPhone, move o laser.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-04 — Modo controle 3DoF (o iPhone vira controle)**
- Originais: `app/ControllerActivity.kt`, `app/PadView.kt`, `app/PhoneOrientation.kt`, `app/ControllerSender.kt`.
- iOS: `CMDeviceMotion` + pad na tela (UIKit) + `KbtPacket` 42 B a 100 Hz.
- Viabilidade: Alta.
- Aceitação: o controle aparece no SteamVR e na sala de outro celular.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-05 — Modo controle 6DoF (ARCore → ARKit, KbtPacketP 54 B)**
- Originais: `app/ArPose6.kt`; `ControllerSender.kt:43,81`.
- Viabilidade: Alta.
- Aceitação: a posição muda no SteamVR com o mapeamento padrão do driver.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-06 — Botões de volume como botões do controle**
- Originais: `ControllerActivity.kt:487-526`.
- iOS: **sem API pública para interceptar.** Observar `AVAudioSession.outputVolume` via KVO é um contorno frágil que altera o volume.
- Viabilidade: Baixa.
- Alternativa: botões grandes na tela e gamepad/ESP32.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-07 — Gamepad Bluetooth com mapeamento editável**
- Originais: `app/GamepadMap.kt`, `app/GamepadMapActivity.kt`; tabela de botões em `VrRoomActivity.padButton` 2191-2206.
- iOS: `GCController`/`GCExtendedGamepad` + tela de mapeamento. As origens `k:`/`a:` do Android viram nomes de elementos do `GCPhysicalInputProfile`.
- Viabilidade: Média (o formato das origens muda).
- Aceitação: controle Xbox/PS conectado; todas as ações da tabela funcionam.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-08 — Joy-Cons**
- Original: só detecção por vendor `0x057e`, sem tratamento especial [V].
- iOS: o GameController suporta Joy-Cons (par combinado ou individual) a partir do iOS 16 [I].
- Viabilidade: Alta.
- Aceitação: o par de Joy-Cons funciona como gamepad.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-09 — Dedos na tela como controles virtuais (FingerAim)**
- Originais: `vr/FingerAim.kt`.
- Viabilidade: Alta.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-10 — ControllerHub (troca de mãos, inversão yaw/pitch, segundo controle na mão livre)**
- Originais: `app/ControllerHub.kt:46-62`.
- Viabilidade: Alta.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-CTL-11 — S Pen como controle**
- Originais: `app/SPenBridge.kt`, `SPenUi.kt`, `SPenActivity.kt`.
- iOS: nenhum equivalente (o SDK é Samsung).
- Viabilidade: Nenhuma.
- Impl.: BLOCKED · Valid.: NOT_STARTED

## 6. Interface (F-UI)

**F-UI-01 — Navegador integrado na tela VR (curva ou plana, interativo)**
- Originais: `VrRoomActivity.buildBrowser` 790-888 (WebView, UA desktop Chrome 124, `HOOK_JS`, `VR.onFocus`).
- iOS: `WKWebView` fora da tela (1600×900), com `customUserAgent` desktop. A captura para `MTLTexture` vem de `CALayer.render(in:)` ou `takeSnapshot` a uma taxa limitada. Ponteiro, clique, rolagem e zoom são injetados via JS. A ponte `VR.onFocus` vira `WKScriptMessageHandler`.
- Viabilidade: Baixa/Média. É o maior risco de interface (R2): vídeo em `<video>` pode não aparecer na captura de camada e o custo de captura precisa ser medido.
- Aceitação: navegar, clicar, digitar, rolar e assistir a um vídeo na tela VR a uma taxa de atualização medida [D].
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-UI-02 — "TV" (TvHome) com Navegador, Moonlight, StormSaber e Apps**
- Originais: `vr/TvApps.kt`.
- iOS: painel nativo em textura; a entrada "Apps" depende de F-AND-01.
- Viabilidade: Alta.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-UI-03 — Tela inicial (IP do PC, 3DoF/6DoF, atalhos, status)**
- Originais: `app/MainActivity.kt`.
- Viabilidade: Alta.
- Impl.: IN_PROGRESS (Fase 2: estrutura da tela, IP e 3DoF/6DoF persistidos; o botão de iniciar fica desativado até a Fase 4) · Valid.: NOT_STARTED (compilação ainda não executada)

**F-UI-04 — Configurações (abas Headset, Sala VR, Controles, Moonlight, Apoie)**
- Originais: `app/SettingsActivity.kt`, `ExtrasUi.kt`.
- iOS: SwiftUI `Form`. As abas S Pen e Shizuku ficam ausentes, com explicação na tela.
- Viabilidade: Alta.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-UI-05 — Apoie e redes sociais**
- Originais: `app/SupportUi.kt`.
- iOS: links abertos com `UIApplication.open`.
- Viabilidade: Alta.
- Impl.: IMPLEMENTED (Fase 2: `SupportView`, mesmos links de `SupportUi.kt`) · Valid.: NOT_STARTED (compilação ainda não executada)

**F-UI-06 — Tela imersiva (sem barras, recorte)**
- Originais: `app/Immersive.kt`, `StormApp`.
- iOS: `prefersStatusBarHidden`, `prefersHomeIndicatorAutoHidden`, `preferredScreenEdgesDeferringSystemGestures`, travado em paisagem.
- Viabilidade: Média (o indicador de Home não some de vez em aparelhos sem botão; o iPhone SE 2020 tem botão Home e não tem esse problema).
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

## 7. StormSaber (F-SAB)

**F-SAB-01 — Biblioteca de músicas e importação de ZIP (Beat Saber v2/v3/v4)**
- Originais: `vr/SongLibrary.kt`.
- iOS: pasta `Documents/Playlists`, visível no app Arquivos (`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`), importação por `UIDocumentPickerViewController` e descompactação com proteção contra zip-slip. O iOS não tem descompactador público de alto nível: usar uma lib (ZIPFoundation, MIT) ou `Compression`/`AppleArchive` com parser próprio.
- Viabilidade: Alta.
- Aceitação: os mesmos ZIPs de teste carregam as mesmas notas e paredes que no Android (teste unitário do parser).
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-SAB-02 — Jogabilidade (notas, cortes, pontuação, combos, vidas, paredes, ranks)**
- Originais: `vr/StormSaberPane.kt` (constantes, `fixNotes` 408-424, `setSaber` 458-473, `step` 515-606).
- iOS: lógica 1:1 em Swift. O desenho em Canvas "falso 3D" é reproduzido com Core Graphics (paridade visual) ou Metal.
- Viabilidade: Média (o desenho estéreo em Canvas é custoso; Metal é recomendado, mantendo o visual).
- Aceitação: a mesma sequência de entradas gera a mesma pontuação (teste determinístico).
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-SAB-03 — Áudio da música sincronizado (clock com correção 0,2, prévia aos 40 s)**
- Originais: `StormSaberPane` (MediaPlayer).
- iOS: `AVAudioPlayer`/`AVPlayer` (formatos `.ogg`/`.egg` são comuns em mapas Beat Saber e o **AVFoundation não decodifica Ogg Vorbis**; é preciso uma lib Vorbis, por exemplo `libvorbis` com licença BSD).
- Viabilidade: Alta, com essa ressalva.
- Riscos: formato do áudio [I: o Android decodifica Ogg nativamente].
- Aceitação: música `.egg` toca sincronizada com as notas.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

**F-SAB-04 — StormSaber independente e dentro da sala VR, com atribuição OpenSaberVR**
- Originais: `app/StormSaberActivity.kt`; painel na sala; `assets/opensaber/*`.
- Viabilidade: Alta.
- Aceitação: a atribuição MIT aparece na tela, como no original.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED

## 8. Configuração e diagnóstico (F-SET, F-DIAG)

**F-SET-01 — Persistência de todas as preferências (mesmas chaves e padrões)**
- Originais: ver `AUDIT.md` §18 e Apêndice A.
- iOS: `UserDefaults(suiteName:)` por arquivo; certificados no Keychain.
- Viabilidade: Alta.
- Aceitação: teste unitário de padrões e faixas para cada chave.
- Impl.: IN_PROGRESS (Fase 2: `host`, `port`, `sixdof` com as chaves e padrões do Android; demais chaves entram com cada função) · Valid.: NOT_STARTED

**F-DIAG-01 — Painel de status e diagnóstico (FPS, estado do AR e das mãos, rede)**
- Originais: painel de status do `VrUi`, mensagens de `HandTracker`/`VrRoomActivity`.
- iOS: mesmo painel + `os_signpost` + estado térmico (`ProcessInfo.thermalState`).
- Viabilidade: Alta.
- Impl.: IN_PROGRESS (Fase 2: tela Diagnóstico com build, aparelho, bibliotecas nativas, modelo, sensores e permissões; FPS/AR/mãos chegam com as funções) · Valid.: NOT_STARTED

**F-PC-DIAG — Teste de conexão com o SteamVR** *(ferramenta de diagnóstico da Fase 3, não é funcionalidade do original)*
- iOS: `PCLinkDiagnosticsView` — pacotes **sintéticos** rotulados nos 4 canais; níveis de evidência separados; reação a mudança de rede e ao segundo plano.
- Impl.: BUILD_VERIFIED (Fase 3, CI 47261096669) · Valid.: **DEVICE_VERIFIED** para A1–A4 (cabeça, mãos e os 2 controles chegaram ao driver do fonte publicado; log do `vrserver.txt` e `KbtCommand` — `PHASE_3_REPORT.md` §6.1); A5–A8 também DEVICE_VERIFIED (A6: erros contados durante a queda e o driver voltou a receber na mesma sessão após a rede voltar); validado também pelo Acesso Pessoal via USB; driver v0.4 **DEVICE_VERIFIED** na configuração padrão (R8: 4 canais, `SET_MODE` nos controles, sem autorização; agente instalado não testado). Revisão (itens 1–5, CI 47323308764): rede do Acesso Pessoal, rota por canal, registro agrupado, erro ativo × histórico, estado na falha, recepção rearmada após erro, histórico de 5 sessões — **DEVICE_VERIFIED** (R1 após a correção 3440e0b, R2, R3; `PHASE_3_REVIEW_DEVICE_RESULTS.md`)

**F-DIAG-02 — Tela de licenças de terceiros** *(obrigação legal, não é funcionalidade do original)*
- Viabilidade: Alta.
- Impl.: IMPLEMENTED (Fase 2: tela Sobre → Licenças; textos copiados no build) · Valid.: NOT_STARTED (compilação ainda não executada)

## 9. Somente Android (F-AND)

**F-AND-01 — Rodar apps Android instalados dentro da VR (AppLauncher)**
- Originais: `app/applauncher/*`.
- iOS: impossível. O iOS não permite iniciar outros apps em displays virtuais nem capturar ou injetar entradas neles.
- Viabilidade: Nenhuma.
- Alternativa: "apps web" (PWAs) no navegador VR e apps do PC via Moonlight.
- Impl.: BLOCKED · Valid.: NOT_STARTED

**F-AND-02 — Shizuku / root / shell privilegiado**
- Originais: `app/shizuku/*`, `aidl/IShellService.aidl`, `applauncher/RootHelper*.kt`.
- Viabilidade: Nenhuma (sem jailbreak, por requisito).
- Impl.: BLOCKED · Valid.: NOT_STARTED

**F-AND-03 — Serviços em segundo plano (PoseService/KeepAliveService com notificação, wake e Wi-Fi locks)**
- Originais: `app/PoseService.kt`, `app/KeepAliveService.kt`.
- iOS: sem execução contínua em segundo plano para sensores e UDP. Equivalente **parcial**: manter o app em primeiro plano com a tela apagada por overlay preto e `isIdleTimerDisabled` (ver L-05).
- Viabilidade: Baixa.
- Impl.: NOT_STARTED · Valid.: NOT_STARTED
