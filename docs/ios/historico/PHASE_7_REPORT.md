# Fase 7 — Renderização VR e Sala VR

Commit: 8d9c61d. Estado: **ENCERRADA COM RESSALVAS pelo usuário (2026-12-04)**. SteamVR estéreo não validado (P7-2).

## O que o Android faz (referência lida)

| Peça | Android (`vrroom/`) | iOS |
|---|---|---|
| Estéreo | `renderEye`: metade/metade, `shift = ±ipdMm/2000`, `perspectiveM(fov, w/h, 0,05, 60)`; mono com FOV 75 | `VRMath.view/perspective/eyeShift`, mesmo cálculo |
| Lente | `LENS_FS` num FBO só com k1 ou k2 > 0,005: `centro + (p−centro)·(1+k1r²+k2r⁴)` | `vr_lens_f`, mesma fórmula e limiar |
| Deslocamento das imagens | `sepMm` → `sepOffFrac` (cada imagem anda metade) | `VROptics.sepOffFrac` |
| Cabeça | `rotMap · rotZ(−heading0) · translate(−cabeça)` | `HeadTrackingEngine.eyeInScene` (a mesma matriz que alimenta o envio ao SteamVR) |
| Telona | `VrState.surfPoint/intersectSurface`, curva com R = 1,25 × distância, 3,6 m a 3 m | `VRScreen`, mesmos padrões |
| Cursor das mãos | `handAim` 0: raio do olho pela pinça; `clickFreezeMs` 120 | `VRHandCursor` + `VRPointer` |
| Tela cheia | `drawFullscreen` com `fsFill` | `VRRenderer.mode = .fullscreen` |
| Chaves | `ipd`, `sep`, `fov`, `k1`, `k2`, `fsfill` (prefs "vrroom") | mesmas chaves e faixas |

## SteamVR / Apollo (sem alterar o driver)

- O driver é **modo estendido** (`IsDisplayOnDesktop` = true): o compositor do SteamVR abre uma janela que cobre um
  monitor inteiro (`PrepareHeadsetMonitor`: prefere um monitor que não seja o principal). Nessa janela já estão
  **os dois olhos lado a lado e a lente do driver** (`ComputeDistortion`, `hmd_k1` = 0,34 por padrão, `hmd_sep`).
- O Apollo precisa capturar **esse** monitor; o celular só mostra o vídeo. Por isso o **Modo PC** desenha o vídeo em
  tela cheia **sem lente e sem rotação** — a cabeça vai ao driver pelo UDP (mesma pose da Sala) e o SteamVR já
  renderiza com ela. Aplicar a lente ou girar de novo no celular seria duplicar.
- PC com um monitor só: o compositor cobre o principal (o que o usuário vê como "tela do SteamVR" no monitor). Use um
  monitor virtual (o do Apollo) como monitor do headset. Com `hmd_monitor_mode` o driver vira imagem única sem lente.
- **Tela vermelha/preta no monitor ao iniciar**: é a janela do compositor que o Windows 11 congela em segundo plano;
  o driver já trata com `KeepAlive` (driver.cpp ~1175). Nada a mudar no iOS nem no driver.

## Arquitetura (iOS)

- `StormRender/VRMath.swift`: matemática pura e testada (projeção, view, lente, tela, cursor, ponteiro).
- `StormRender/VRRenderer.swift`: `MTKView` na frequência máxima da tela; vídeo pelo `CVMetalTextureCache` (planos
  Y e CbCr do `CVPixelBuffer` como texturas, **sem cópia**, só o quadro mais recente); YCbCr BT.709 limitado → RGB
  no shader; chão, telona, mãos (esferas instanciadas + ossos), cursor; lente num segundo passe com textura reaproveitada.
- `App/Sources/VRRoomView.swift`: `VRSessionModel` é o dono único — transmissão (vídeo, áudio, entrada),
  `HeadTrackingSession` (cabeça, mãos pela câmera compartilhada, envio ao PC). Sai e encerra tudo junto.
- Lista de apps do Moonlight: **Tela cheia / Sala VR / Modo PC (SteamVR)**. Toque na tela abre o menu: recentralizar,
  alternar sala/tela cheia, IPD, FOV, k1/k2, distância entre imagens, distância/largura/curva da telona, sair, encerrar.

## Diferenças em relação ao Android (ainda não portado)

Passthrough da câmera, teclado virtual, barra de ferramentas/navegador, arrastar/redimensionar a telona com as mãos,
órbita/giro da tela, lasers, dwell, gamepad, StormSaber, extras do 3DoF (inclinar/barômetro). A pinça faz clique e
arrasto no PC; zoom/redimensionar estão nos ajustes do menu. Ficam para a continuação da Fase 7 ou fases seguintes.

## Testes

- 13 novos (`VRRenderTests.swift`): projeção, view por olho, IPD, cabeça virada, lente (identidade, centro fixo,
  fator radial, cantos pretos), deslocamento das imagens, tela plana e curva (ida e volta do raio), malha, pinça,
  raio olho→pinça, clique que congela e vira arrasto. Esperados calculados pela geometria.
- Simulado = testes de unidade. Nada da Fase 7 foi validado fisicamente ainda.

## Roteiro curto (aparelho)

1. Moonlight → PC → "Sala VR" → app Desktop: aparece a telona com o desktop.
2. Mover a cabeça: a telona fica parada no mundo (perspectiva muda). Menu → Recentralizar.
3. Mãos na frente da câmera: esqueleto 3D (azul = esquerda, laranja = direita).
4. Pinça apontando para a telona: cursor branco, clique/arrasto no PC.
5. "Modo PC (SteamVR)" com o Apollo capturando o monitor do headset: os dois olhos do SteamVR na tela, sem lente dupla.
6. Vídeo + áudio + cabeça + mãos ao mesmo tempo (anotar o qps e a GPU do menu).
7. Sair e Encerrar sessão: volta à lista; câmera desligada.

## CI e IPA

- CI 47412428245 (8d9c61d): verificações estáticas e preservação dos 433 originais ✅; 195 testes (182 + 13), 0 falhas,
  1 pulado; build Release arm64 ✅.
- IPA: `artifacts/phase7-ci-47412428245/StormVR-8d9c61d54e4d-unsigned-ipa/StormVR-8d9c61d54e4d-unsigned.ipa`
  SHA-256 `8e7c60a2e0d49fca2ed0ffca592eace4b0a7c584344adca55c5d321193995adc`.

## Resultado no aparelho (IPA 8d9c61d, sem VR Box)

| Item | Resultado |
|---|---|
| 1. Sala VR mostra o desktop | ✅ |
| 2. Perspectiva acompanha a cabeça | ✅ |
| 3. Mãos em 3D | ✅ |
| 4. Interagir com a tela (pinça → clique) | ✅ funciona, mas a mira é difícil para usar o desktop (melhorar na Fase 8: interação completa da sala) |
| 5. SteamVR estéreo | ⏳ abriu, mas pareceu igual à tela cheia: falta confirmar com o SteamVR ativo e o Apollo capturando o monitor do headset (dois olhos com lente) |
| 6. Vídeo, áudio, cabeça e mãos juntos | ✅ (sem VR Box: conforto óptico, IPD e lente não avaliados) |
| 7. Sair/encerrar | ✅ |

Pendências da Fase 7: P7-1 mira das mãos; P7-2 Modo PC com SteamVR real; P7-3 ajuste óptico no VR Box (IPD, FOV, k1/k2,
distância entre imagens); P7-4 métricas de desempenho no SE 2020; teclado, arrastar/redimensionar com as mãos,
passthrough e demais controles (Fase 8).
