# StormVR iOS — Arquitetura proposta

> Fase 1 (2026-12-03): proposta. Atualizada na Fase 3 (2026-12-04): `StormCore/Protocol`, `StormCore/PCLink` e `StormStreaming/Moonlight` (HTTP e pareamento) estão **implementados**; o resto continua proposta. Cada decisão aponta a evidência no código original.
> Alvo: iPhone SE 2020 (A13), iOS 15 ou superior (mínimo exigido pelo MediaPipe Tasks iOS; o SE 2020 roda até o iOS 18 [I]).

## 1. Princípios

1. **Fidelidade ao original:** constantes, fórmulas, ordem das operações e formatos de pacote são portados 1:1. Desvios são documentados.
2. **Matemática e protocolo separados da plataforma:** tudo que é puro (filtros, geometria, serialização, parser de mapas) fica em pacotes Swift sem UIKit/ARKit, **testáveis no runner macOS do CI**.
3. **Uma fonte de câmera e pose:** o ARKit, como o original fazia com o ARCore (`VrRoomActivity.startAr`).
4. **Zero cópia na GPU** sempre que possível: `CVPixelBuffer` → `CVMetalTextureCache` para a câmera e para o vídeo do Moonlight. Isso substitui o salto VirtualDisplay → SurfaceTexture.
5. **"O último quadro vence"** em todos os estágios assíncronos (mãos, vídeo), como o `HandTracker` original.
6. **APIs públicas apenas.**

## 2. Estrutura de diretórios (implementada na Fase 2)

```text
StormVR-iOS/                        (raiz do repositório)
├── Source/
│   ├── android/  esp32_firmware/  pc_driver/  linux_droiddeck/   (INALTERADOS; SHA-256 em Tests/Preservation)
│   └── ios/
│       ├── project.yml             XcodeGen (gera StormVR.xcodeproj no CI; não versionado)
│       ├── App/                    alvo do app (UIKit + SwiftUI, Assets); Info.plist gerado pelo project.yml
│       ├── StormCore/              framework estático: protocolo, math, filtros, prefs, parsers (a partir da Fase 3)
│       ├── StormTracking/          framework estático: ARKit, Core Motion, MediaPipe, mãos
│       ├── StormStreaming/
│       │   ├── Sources/            Moonlight: HTTP/pareamento Swift
│       │   └── Native/             StormNative (C/C++): ponte com moonlight-common-c, Opus, OpenSSL, protocol.h
│       ├── StormRender/            framework estático: Metal (sala, tela, lente, mãos, lasers, painéis)
│       ├── StormInput/             framework estático: CoreBluetooth, GameController, UDP de controles
│       ├── StormSaber/             framework estático: jogo + biblioteca de músicas
│       ├── ThirdParty/             versions.env (versões + SHA-256), build_native.sh, fetch_resources.sh
│       ├── Resources/              hand_landmarker.task e licenças (gerados no build com SHA-256)
│       ├── Scripts/                manifesto dos originais, verificações do projeto e do IPA
│       └── Tests/                  XCTest (Unit), testes Python (Scripts), manifesto (Preservation)
├── docs/ios/                       esta documentação
└── .github/workflows/ios.yml
```

**Decisões tomadas na Fase 2** (detalhes em `BUILD_IOS.md` §2–3):
- **moonlight-common-c referenciado no mesmo caminho**, sem cópia: `build_native.sh` compila direto de `Source/android/moonlightcore/src/main/jni/moonlight-core/moonlight-common-c` (fork Apollo, `ControlStream.c:234-236`). Uma só cópia garante comportamento idêntico ao Android, e o diretório Android não é alterado.
- **Frameworks estáticos do XcodeGen em vez de pacotes SPM locais.** O MediaPipe só distribui binários iOS, então `swift test` no macOS não consegue ligar os módulos que o usam. Os testes rodam com `xcodebuild test` no simulador iOS arm64. O IPA continua sendo o build `iphoneos`.
- **Bibliotecas estáticas por plataforma em vez de XCFrameworks**, para evitar a colisão de cabeçalhos/module maps no `include/` do Xcode.
- **MediaPipe via SPM oficial**, fixado pelo commit da tag v1.2.3.

## 3. Módulos

### 3.1 `StormCore` (Swift puro, sem dependências de hardware; testado com XCTest no simulador)
- `Protocol/` **(Fase 3, implementado)**: `KbtProtocol.swift` (constantes, `LEWriter`/`LEReader`, `KbtQuat` w,x,y,z, `KbtVec3`), `KbtPackets.swift` (`KbtPacket`, `KbtPacketQ`, `KbtPacketP`, `KbtCommand`, `KbtHeadPacket`, `KbtHandSide`, `KbtHandPacket`, `KbtBlePacket`, `KbtBlePacketQ`, cada um com `encode()`/`decode(_:)`), `KbtDriverRules.swift` (regras de aceitação do `driver.cpp`). Serialização little-endian **campo a campo** (nunca reinterpretação de memória); `decode` exige tamanho e magic exatos, como o driver. Conferência: vetores dourados (`Tests/Golden`) verificados no CI contra o `protocol.h` original compilado com g++ e, no simulador, contra o código Swift; mais o `StormProtocolInfo` do `protocol.h` compilado para iOS.
- `PCLink/` **(Fase 3, implementado)**: `PCLink` (4 `NWConnection` UDP unicast: cabeça 5556, mãos 5557, controle 5555/5558; cada socket também recebe o `KbtCommand` do driver), `PcIdentity`/`KbtClock` (`deviceId`, `session`, `CLOCK_UPTIME_RAW` em µs, a base do CoreMotion/ARKit), `PCLinkDiagnostics` (níveis de evidência, pacotes sintéticos rotulados) e os contratos `HeadPoseProvider`/`HandsProvider` para as Fases 4 e 5.
- `Math/`: quaternions e matrizes (`simd`), conversões cena↔SteamVR `(x, z, −y)`, `viewToHeadQuat` (`VrRenderer.kt:992-1014`), geometria da tela curva e interseção (`VrState.kt`).
- `Filters/`: `OneEuro` (`HandTracker.kt:36-70`), EMA, velocidades, filtros de `HeadExtras`.
- `Hands/`: `HandSolver` (profundidade por escala, retroprojeção, ratio, rejeição de fantasmas, lateralidade), `HandPrior`, `PinchStateMachine`, `CursorStateMachine`, `DotDetector`. Tudo vem de `HandTracker.process`, `HandPrior.kt`, `DotDetector.kt` e `VrRoomActivity.updateHandsAndTriggers`.
- `Settings/`: modelo das preferências com chaves e padrões idênticos às suites Android (`AUDIT.md` Apêndice A).
- `Saber/`: parser de mapas Beat Saber v2/v3/v4 (`SongLibrary.kt`) e simulação do jogo (`StormSaberPane.step`), deterministas.

### 3.2 `StormTracking`
- `ARTrackingSource`: `ARSession` com `ARWorldTrackingConfiguration` (sem planos, sem semântica). Publica a pose da câmera, os intrínsecos, o timestamp e o `capturedImage`. Mesma configuração "mínima" de `VrRoomActivity.startAr` 1000-1009.
- `MotionSource`: `CMMotionManager` (`deviceMotion` com `.xArbitraryZVertical` em 100-200 Hz e giroscópio para a predição); `CMAltimeter`.
- `HeadPoseEstimator`: portado de `VrRenderer.updateHead`/`predictRotation`/fusão de yaw; gera a view matrix (render, com predição) e o quaternion para o PC (sem predição, em thread própria como `"StormVR-HeadSampler"`).
- `HandTrackerService`: thread dedicada (`.userInteractive`) com slot único; conversão `capturedImage` → BGRA reduzido (vImage/Metal, `CVPixelBufferPool`); `HandLandmarker` `.video`; auto-tune GPU/CPU e meia resolução. Depois chama `StormCore.Hands`. Publica `HandsFrame` atômico.

### 3.3 `StormStreaming`
- `StormNative` (alvo C/C++) + `libmoonlight-common-c.a` (moonlight-common-c + enet + reedsolomon), ligados a `libssl`/`libcrypto` (OpenSSL 3.5.10) e `libopus` (1.5.2), compilados por `ThirdParty/build_native.sh`. A ponte C substitui `simplejni.c`/`callbacks.c`: os callbacks de `DECODER_RENDERER_CALLBACKS`, `AUDIO_RENDERER_CALLBACKS` e `CONNECTION_LISTENER_CALLBACKS` encaminham para Swift.
- `Moonlight/NvHTTPClient` **(Fase 3, implementado)**: `serverinfo` (HTTPS com certificado fixado e queda para HTTP em certificado divergente ou 401, como o `NvHTTP.getServerInfo`), `applist`, `appasset`, `pair`/`unpair`, `launch`/`resume`/`cancel` (preparados e testados, fora da interface até a Fase 6). Transporte: **Network.framework** (`NWHTTPTransport` + `HTTPWire`), não `URLSession` — motivos na §6.
- `Moonlight/PairingManager` **(Fase 3, implementado)**: algoritmo de `PairingManager.java:187-316` (SHA-256 para servidor ≥ 7, senão SHA-1; AES-128-ECB sem padding; assinatura SHA256withRSA; verificação da assinatura do servidor). Primitivas em C sobre a OpenSSL 3.5.10 já ligada (`StormNative/StormCrypto.c`), sem CommonCrypto/BouncyCastle. Em falha, cancelamento ou erro de rede, o certificado fixado anterior é restaurado e o pareamento pendente é desfeito no servidor.
- `Moonlight/ClientIdentity` **(Fase 3)**: identidade como o `AndroidCryptoProvider` (RSA-2048, X.509 v3, CN "NVIDIA GameStream Client", 20 anos, SHA256withRSA), criada uma vez e guardada no **Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`); `SecIdentity` montada por PKCS#12 efêmero em memória (`SecPKCS12Import`).
- `VideoDecoder`: H.264/HEVC Annex-B → `CMVideoFormatDescription` (SPS/PPS/VPS) → `VTDecompressionSession` (saída IOSurface, `kVTDecompressionPropertyKey_RealTime`) → fila de um slot de `CVPixelBuffer` → textura Metal.
- `AudioRenderer`: Opus multistream → PCM16 → `AVAudioSourceNode` ou AudioUnit RemoteIO, com teto de 40 ms (`AndroidAudioRenderer.java:190`).
- `InputSender`: mouse, toque, teclado e gamepad → `LiSend*` (de `MoonMouse.kt`, `MoonPad.kt`, `TvApps.kt`).
- `MoonlightStore` **(Fase 3)**: suite `stormvr_moonlight` com as chaves do Android (`hosts` separados por vírgula, `uid` de 16 hex); certificado fixado de cada PC (`cert_<ip>`, DER) no Keychain.

### 3.4 `StormRender` (Metal)
- `VRRenderer`: `MTKView` (60 Hz; o SE 2020 não tem ProMotion) e uma passada por olho no mesmo command buffer, com viewport e scissor. Passe de lente opcional (render target intermediário). Fonte: `VrRenderer.onDrawFrame`.
- Shaders MSL traduzidos de `VrRenderer.kt`: `RoomShader` (uModes 1-8), `SurfaceShader` (tela curva), `LensShader`, `HandShader`, `LaserShader`, `PassthroughShader` (Y + CbCr), `FullscreenShader`.
- `PanelTextureCache`: painéis (teclado 1400×610, toolbar 3000×120, status 1400×120) desenhados com Core Graphics só quando sujos (de `VrUi.UiPanel`).
- `ScreenContent`: protocolo que substitui o `ScreenSource` original e a VirtualDisplay. Implementações: `BrowserContent` (WKWebView), `MoonlightContent` (textura do decodificador), `TvHomeContent`, `SaberContent`.

### 3.5 `StormInput`
- `BLEControllerManager` (CoreBluetooth) e `BLERelay` (equivalente ao `BtForward`).
- `UDPControllerListener` (`NWListener` 5555/5558) e `ControllerSender` (`NWConnection`).
- `GamepadService` (GameController + modelo de mapeamento de `GamepadMap.kt`), `ControllerHub`, `FingerAim`.
- `PCLink`: envio STH1/KBH1 (de `PcLink.kt`/`PoseSender.kt`), thread de alta prioridade, DSCP equivalente a `IPTOS_LOWDELAY` (`NWParameters.serviceClass = .interactiveVoice` [I]).

### 3.6 `StormSaber`
`SongLibrary` (Documents/Playlists, ZIP com proteção contra zip-slip, Ogg via libvorbis), `SaberRenderer` (Metal, mesmo visual) e integração com `StormCore.Saber`.

### 3.7 `App`
Telas: Início, Sala VR, Rastreamento (3DoF), Modo controle, Moonlight (hosts, pareamento, apps, stream), StormSaber, Mapeamento de gamepad, Configurações (SwiftUI `Form`), Licenças. Paisagem travada nas telas VR, conforme `Prefs.orientation` (topo à esquerda ou à direita).

## 4. Fluxos de dados

### 4.1 Câmera → mãos → render/PC
```
ARSession (delegate queue)
  └─ ARFrame{capturedImage, camera.transform, intrinsics, timestamp}
        ├─► PassthroughShader (CVMetalTextureCache, mesmo quadro)        [render thread]
        ├─► HeadPoseEstimator (posição 6DoF + fusão de yaw)              [motion/AR]
        └─► HandTrackerService.submit(slot único; copia/converte já)     [não retém ARFrame]
               └─ thread "hand-tracker": MPImage → HandLandmarker(.video)
                    → HandSolver (profundidade, retroprojeção com pose do MESMO quadro)
                    → HandPrior → OneEuro → Pinch/Cursor → HandsFrame (atômico)
                         ├─► VRRenderer.updateHands (predição por idade)    [render]
                         ├─► interação (laser/pinça/poke → ScreenContent)  [main]
                         └─► PCLink → KBH1 92 B → UDP 5557 (~60 Hz)        [rede]
```

### 4.2 Cabeça → PC
**Implementado na Fase 4** (ver `HEAD_TRACKING.md`): `HeadTrackingSession` (CoreMotion 100 Hz em fila própria
`StormVR-HeadMotion` + `ARCameraSource` na fila `StormVR-ARKit`) → `HeadTrackingEngine` (orientação `M·Rz(heading0)·R·C`,
`PositionTracker`, validação, `timeUs` monotônico) → `PCLink.sendHead` (só o socket 5556). Sem fila de poses; sem
previsão de rotação no app (o driver prevê). `CameraFrameHub`/`CameraOwnership` preparam a Fase 5. Diagrama original:
```
CMMotionManager (100-200 Hz) ─► HeadPoseEstimator ─► thread "HeadSampler" (headHz, padrão 120)
                                  └─ viewToHeadQuat, recentro, sem predição
                                      └─► PCLink → STH1 60 B → UDP 5556
```

### 4.3 Moonlight → tela virtual
```
Apollo/Sunshine ─RTSP/UDP─► moonlight-common-c (threads C) ─► DecoderRenderer callback (Annex-B)
   └─► VTDecompressionSession ─► CVPixelBuffer (IOSurface) ─► slot único ─► CVMetalTextureCache
         └─► SurfaceShader (tela curva/plana) no próximo quadro VR
Áudio: Opus ─► PCM ─► AVAudioSourceNode (≤ 40 ms pendentes)
Entrada: laser/pinça/teclado/gamepad ─► InputSender ─► LiSend*  (controle criptografado)
```

### 4.4 Controles
```
ESP32 ─BLE notify 18 B─► BLEControllerManager ─► ControllerHub ─► lasers / StormSaber
                                        └─► BLERelay ─► KBQ1 46 B ─► UDP 5555/5558 (PC)
Outro celular ─UDP unicast 42/54 B─► UDPControllerListener ─► ControllerHub
GameController ─► GamepadService ─► (sala) padButton | (Moonlight) LiSendControllerEvent
```

## 5. Threads e filas

| Contexto | Responsável | Prioridade | Origem no Android |
|---|---|---|---|
| Main | UIKit, interação, WKWebView | — | UI thread + `Choreographer` |
| Render | `MTKView` draw (main ou `CAMetalDisplayLink`) | alta | `GLSurfaceView` thread |
| AR delegate | `ARSessionDelegate` em fila serial própria | alta | thread GL (`updateAr`) |
| Hand tracker | `Thread` dedicada | `.userInteractive` | `"hand-tracker"` `URGENT_DISPLAY` |
| Head sampler | `Thread` dedicada | `.userInteractive` | `"StormVR-HeadSampler"` |
| PC link | fila serial `"StormVR-PCLink"` (`.userInteractive`) com os 4 `NWConnection`; a thread de amostragem da cabeça entra na Fase 4 | `.userInteractive` | `"StormVR-PoseSender"` `MAX_PRIORITY` |
| NvHTTP | uma fila serial por requisição (`NWConnection` TCP/TLS), API `async` | padrão | threads do OkHttp |
| Moonlight core | threads do `moonlight-common-c` (pthreads) | definidas pelo core | idem |
| Decodificação | callback do VideoToolbox | sistema | MediaCodec |
| Áudio | thread de render do Core Audio | tempo real | AudioTrack |
| BLE | fila serial do `CBCentralManager` | `.userInitiated` | binder BLE |

Sincronização: estados compartilhados com tipos imutáveis publicados atomicamente (`OSAllocatedUnfairLock` ou `ManagedAtomic`). Nenhum bloqueio na thread de render.

## 6. Decisões técnicas e justificativas

| Decisão | Alternativas | Justificativa (evidência) |
|---|---|---|
| **Metal** em vez de OpenGL ES | GLES (obsoleto desde o iOS 12), MoltenGL | O GLES está obsoleto no iOS. Os shaders originais são pequenos (GLSL ES 2.0, `VrRenderer.kt`) e traduzíveis à mão. O Metal permite zero cópia com `CVMetalTextureCache` para câmera e vídeo. |
| **ARKit como fonte única de câmera** | AVFoundation + ARKit | O ARKit trava a câmera; o original usa só o ARCore (`startAr`; ausência de Camera2/CameraX). |
| **MediaPipe Tasks iOS (SPM)** | Vision `VNDetectHumanHandPoseRequest`, Core ML próprio | O pedido exige investigar o MediaPipe primeiro. O mesmo modelo `.task` garante paridade de landmarks e `worldLandmarks` (necessários para a profundidade por escala). O Vision da Apple não entrega `worldLandmarks` métricos. |
| **`.video` mode** | `.liveStream` | Igual ao original (`RunningMode.VIDEO`). Mantém o controle síncrono do descarte e do timestamp. |
| **moonlight-common-c deste repositório** | Submódulo do moonlight-ios oficial | É o fork Apollo (extensões 0x3000-0x3002). O README do Apollo indica divergência futura com o Moonlight "OG" (consultado em 2026-12-03). |
| **HTTP/pareamento em Swift** | Portar o Java via J2ObjC, reaproveitar o Obj-C do moonlight-ios | Código pequeno (`NvHTTP`, `PairingManager`, cerca de 1.300 linhas); Swift testável. O moonlight-ios (GPL-3.0, compatível) serve de referência. |
| **Network.framework para o NvHTTP** (Fase 3) | `URLSession` + `URLSessionDelegate` | (1) Certificado de cliente e pinning ficam explícitos no `sec_protocol_options` (`set_local_identity` + `set_verify_block`), com a MESMA regra do `trustManager` do NvHTTP.java:131-175 — cadeia de 1 certificado igual ao fixado, senão só cadeia válida pelas ACs do sistema; nada de aceitar qualquer certificado. (2) Tempos de conexão e de leitura separados (3/5 s e 7 s, sem leitura no `getservercert`/`launch`), como o OkHttp; o `URLSession` só tem tempo total/ociosidade. (3) Sem exceções de ATS para IP local nem cache/cookies. (4) "Conexão recusada" falha na hora, como no Android. Custo: um HTTP/1.1 mínimo (`HTTPWire`: só GET, `Connection: close`, `Content-Length`/chunked), coberto por testes. |
| **Criptografia do pareamento na OpenSSL** (Fase 3) | CommonCrypto + Security | A OpenSSL 3.5.10 já é obrigatória (moonlight-common-c). Gera o mesmo X.509 do Android, faz AES-ECB sem padding e expõe `getSignature()` do certificado, que o Security.framework não oferece. |
| **UDP unicast com `NWConnection`** (Fase 3) | sockets BSD | Mesma semântica do `DatagramSocket.connect` do Android, recepção da resposta do driver no mesmo socket e estado de rede (`waiting`/`ready`) para o diagnóstico; dispara o pedido de Rede Local do iOS. Sem broadcast/multicast (exigiriam entitlement). |
| **VideoToolbox `VTDecompressionSession`** | `AVSampleBufferDisplayLayer` | É preciso textura para a tela VR (curva e estéreo); a camada não serve para isso. |
| **UIKit no shell + SwiftUI nas configurações** | Só SwiftUI | As telas VR e de stream exigem controle fino de views Metal, gestos e orientação. |
| **XcodeGen** | `.xcodeproj` versionado | Gerado no CI e legível em diffs; sem precisar de Mac local para editar o projeto. |
| **UserDefaults com suites com o mesmo nome** | Core Data, JSON | Equivalência direta com `SharedPreferences` e as mesmas chaves (`AUDIT.md` §18). |
| **Empacotar `hand_landmarker.task`** | Download na primeira execução (como o Android) | Robustez offline. O download continua como fallback para manter o comportamento original. |

## 7. Orçamento de desempenho (a medir; sem números inventados)
O que medir em cada subsistema no iPhone SE 2020 (`TEST_PLAN.md` §4):
- tempo de quadro da GPU (estéreo + lente);
- tempo de inferência (GPU e CPU);
- latência câmera→mãos renderizadas;
- latência de decodificação;
- latência glass-to-glass do Moonlight;
- taxa efetiva do UDP;
- `thermalState` ao longo de 15 e 30 min;
- consumo de bateria por hora;
- pico de memória (Instruments).

Política inicial, sujeita a ajuste após a medição:
- **render:** 60 FPS como prioridade;
- **mãos:** `handMaxFps` = 30 (padrão original), com auto-tune;
- **vídeo:** descartar quadros atrasados (slot único);
- **térmica:** em `.serious`, ligar o modo leve e reduzir `handMaxFps`; em `.critical`, avisar o usuário.
