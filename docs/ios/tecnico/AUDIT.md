# StormVR — Auditoria técnica completa (Fase 1)

> Data: 2026-12-03. Escopo: tudo em `Source/` (app Android, `moonlightcore`, driver Windows, driver Linux/DroidDeck, firmware ESP32).
> Nada foi modificado em `Source/`. Arquivos gerados (`build/`, `.cxx`, `.gradle`, `.idea`), binários pré-compilados e headers vendorizados (openssl, enet) foram ignorados, exceto para identificar versões.
> Convenção: **[V]** = verificado no código; **[I]** = inferência; **[D]** = depende de validação em dispositivo.
> Documentos irmãos: `PROTOCOLS.md` (bytes e portas), `HAND_TRACKING.md` (mãos), `FEATURE_PARITY.md` (matriz), `LIMITATIONS.md`, `ARCHITECTURE.md`, `ROADMAP.md`, `BUILD_IOS.md`, `TEST_PLAN.md`.

---

## 1. Visão geral do repositório

| Componente | Caminho | Tamanho | Papel |
|---|---|---|---|
| App Android | `Source/android/app` | 70 arquivos Kotlin/Java no app e no core, cerca de 25 mil linhas | Headset, sala VR, mãos, Moonlight, StormSaber, modo controle |
| Núcleo Moonlight | `Source/android/moonlightcore` | Java (Artemis reduzido) + C (`moonlight-common-c` fork Apollo, enet, reedsolomon) + OpenSSL/Opus pré-compilados | Streaming GameStream/Apollo |
| Driver SteamVR Windows | `Source/pc_driver` | `driver.cpp` 138 KB, `common.h`, `protocol.h`, `orient.h`, `index_skeleton.h`, painel Python/Tk, painel web, ponte de gamepad ViGEm | HMD + controles + mãos no SteamVR |
| Driver Linux/DroidDeck | `Source/linux_droiddeck` | Mesmo protocolo; sem HMD próprio | Controles StormVR no DroidDeck |
| Firmware ESP32 | `Source/esp32_firmware` | PlatformIO/Arduino, `main.cpp` 22 KB | Controle físico (MPU6050 + botões), BLE + Wi-Fi UDP |

O README da raiz declara a licença GPL-3.0, mas o arquivo `LICENSE` da raiz é a **GNU Affero GPL v3.0 (AGPL-3.0)** **[V]**. *(Corrigido na Fase 2: a Fase 1 repetiu o README.)* Vale o texto do `LICENSE`. `Source/android/README.txt` descreve a versão "v0.3", mas o `build.gradle.kts` está em `versionName 0.4.0` **[V]**. Dois documentos citados no README, `MOONLIGHT_PLANO.md` e `AUDITORIA_CONFIGURACOES.md`, **não existem** na árvore **[V]**. Partes do README estão defasadas: ele diz que o Moonlight "ainda não está embutido" na sala, mas o código já o embute via `MoonlightPane` em `TvApps.kt` **[V]**.

---

## 2. Funcionalidades do aplicativo Android (item 1)

### 2.1 Tela inicial (`MainActivity.kt`)
- Campo de IP do PC (`Prefs.host`), seletor 3DoF/6DoF e iniciar/parar:
  - 3DoF inicia o `PoseService` (serviço em primeiro plano que envia a cabeça por UDP 5556);
  - 6DoF abre `VrRoomActivity` com `EXTRA_TRACK_ONLY` (ARCore + "Modo PC").
- Atalhos: Sala VR, StormSaber, Modo controle, Moonlight, Aplicativos (AppLauncher), Gamepad (mapeamento).
- Botões ⚙ (Configurações) e 💜 (Apoie). Status atualizado a cada 300 ms.

### 2.2 Sala VR (`vrroom/VrRoomActivity.kt` 2.322 linhas, `VrRenderer.kt` 81 KB, `VrState.kt`, `VrUi.kt`)
- **Estéreo SBS** com IPD (pref `ipd` 64 mm, 50-80), separação entre imagens (`sep` ±20 mm), FOV (`fov` 90°, 60-120) e **distorção de lente** k1/k2 num passe de pós-processamento (desligada por padrão) (`VrRenderer.kt:58-81, 737-826`).
- **Sala 3D procedural** em shader (piso de madeira, paredes ripadas, teto com luzes, tapete, janela noturna com cidade, estante, móveis em caixas, "ambilight" da tela). Sem texturas de arquivo (`ROOM_FS` 1587-1708, `drawRoom` 1476-1524).
- **Tela virtual** curva ou plana (largura 3,6 m, distância 3,0 m), com órbita/rotação (`screenXf`), redimensionamento pelos cantos e barra de mover (`VrState.kt`, `SURF_VS` 1711-1742).
- **Conteúdo da tela** (VirtualDisplay de 1600×900 + `Presentation`): navegador WebView, "TV" (TvHome), Moonlight, StormSaber e Aplicativos (`buildBrowser` 790-888).
- **Teclado virtual** desenhado em Canvas (Esc, F1-F12, ABNT com "ç", Win, ".com"), com digitação por laser, gamepad (D-pad) ou toque com o dedo (poke) (`VrUi.kt`, `updatePoke`).
- **Rastreamento de cabeça:**
  - 3DoF com `GAME_ROTATION_VECTOR`, predição pelo giroscópio e recentro;
  - 6DoF com ARCore + acelerômetro;
  - extras 3DoF: inclinação lateral (lean) e altura por barômetro (`HeadExtras.kt`).
- **Rastreamento de mãos** por MediaPipe sobre a câmera do ARCore: pinça = clique, arrastar, zoom com duas mãos, digitação por toque (ver `HAND_TRACKING.md`).
- **Passthrough** ("Câmera"): fundo com a câmera do ARCore e projeção da câmera.
- **Modo leve:** sombreamento plano, resolução de 70% e mãos em meia resolução.
- **Clique por olhar** (dwell de 1200 ms) quando não há controle nem mãos.
- **Tela cheia:** só a página, com toque direto multidedo e opção "esticar".
- **Conteúdo 3D SBS:** cada olho vê uma metade da textura.
- **Controles na sala:** até dois controles 3DoF (ESP32 por BLE ou Wi-Fi, outros celulares), um por mão, com laser; gamepad Bluetooth (tabela de botões única); teclado físico.
- **Modo PC (SteamVR):** envia a cabeça (60 B, porta 5556) e as mãos (92 B, porta 5557) ao driver (`PcLink.kt`).
- **Controle de pontos 6DoF** (prévia): outro celular mostra 14 pontos, detectados pela câmera (`DotDetector.kt`, `DotPattern.kt`).
- Ajustes persistidos em `SharedPreferences "vrroom"` (lista em §6).

### 2.3 Moonlight (`moonlight/*`, `moonlightcore`)
- Tela própria: hosts por IP manual, pareamento por PIN, lista de apps, resolução/FPS/bitrate, áudio local, modo de mouse e preenchimento.
- Stream em tela cheia (`MoonlightStreamActivity`) com mouse (absoluto, touchpad ou toque nativo), gamepad e teclado.
- Dentro da sala VR (`MoonlightPane` em `TvApps.kt`): primeiro PC pareado, app padrão "Desktop" ou seletor com capas, laser → mouse/toque, teclado virtual → `sendUtf8Text`/VK, gamepad → Xbox 360 no PC.

### 2.4 StormSaber
- Port do **OpenSaberVR** (MIT, © 2019 Daniel Isenmann) (`StormSaberPane.kt:37-49`, `assets/opensaber/LICENSE_OpenSaberVR.txt`).
- Renderização 2D em Canvas com "falso 3D" estéreo (não é GL).
- Mapas Beat Saber v2/v3/v4 importados de ZIP em `Android/data/com.stormvr.app/files/Playlists/` (`SongLibrary.kt`). Áudio por `MediaPlayer`. Pontuação de 115 por corte, combos, vidas, paredes e ranks SS..F.
- Duas entradas: `StormSaberActivity` (sabres por controles BLE/UDP e cabeça por `HeadTracker`) e o painel na sala VR (mãos, controles ou dedos).

### 2.5 Modo controle (`ControllerActivity.kt` 31 KB, `PadView.kt`, `ControllerSender.kt`, `PhoneOrientation.kt`, `ArPose6.kt`)
- O celular vira um controle 3DoF: orientação + botões na tela (analógico, Trigger, R2, Grip, A, B, X, Y, Start, L3) + botões de volume mapeáveis.
- Opcionalmente vira 6DoF via ARCore (`ArPose6`, pacote `KbtPacketP` de 54 B).
- Envia `KbtPacket` a 100 Hz para até dois destinos: PC (5555/5558) e/ou celular do headset.

### 2.6 Controles e gamepad
- **ESP32 por BLE** (`BleController.kt`), até 2 aparelhos; relay ao PC (`BtForward.kt`).
- **Gamepad/Joy-Con** (`GamepadMap.kt`, `GamepadMapActivity.kt`): mapeamento editável (`k:`, `a:`, `auto`) e detecção de Joy-Con/Pro (vendor `0x057e`), sem tratamento especial.
- **S Pen** (`SPenBridge.kt`, Samsung): a caneta vira controle (air motion → yaw/pitch).
- `ControllerHub.kt`: arbitra as mãos, troca e inversões.

### 2.7 Aplicativos Android dentro da VR (`applauncher/*`, `shizuku/*`)
- Lista apps instalados e tenta abri-los numa VirtualDisplay mostrada na sala:
  - sem root: `setLaunchDisplayId`, prova de conceito documentada no próprio código como provavelmente bloqueada;
  - com root ou Shizuku: `app_process` auxiliar + `am start --display` + injeção de toque/tecla por reflection.

### 2.8 Configurações, serviços e diagnóstico
- `SettingsActivity` com abas Headset, Sala VR, Controles, S Pen, Moonlight, Apoie e Shizuku.
- `PoseService`/`KeepAliveService`: serviços em primeiro plano com wake lock e Wi-Fi lock de baixa latência.
- **Diagnóstico:** painel de status na sala VR (`VrUi` status panel 1400×120), estado do Shizuku, `LaunchReport` do AppLauncher, overlay de desempenho do Moonlight (desativado pelo StormVR: `enablePerfOverlay=false`). Não há um "modo desenvolvedor" separado no código **[V]**; as opções avançadas ficam nas telas de configuração.

### 2.9 Funcionalidades removidas ou ausentes (declaradas no README e verificadas)
Modo TV antigo, painel de configuração dentro da VR (antigo) e Cardboard SDK foram removidos. O `ScreenSource` (`VrRoomActivity.kt:1945-1957`) é um ponto de ligação **declarado e nunca atribuído**: só é lido em `touchTarget`.

---

## 3. Módulos e responsabilidades (item 2)

| Módulo | Arquivos | Responsabilidade |
|---|---|---|
| App shell | `StormApp`, `MainActivity`, `SettingsActivity`, `Ui`, `ExtrasUi`, `SupportUi`, `Immersive`, `Prefs` | Ciclo de vida, UI 100% em código (sem XML de layout), tela cheia imersiva, preferências globais |
| Cabeça | `HeadTracker`, `HeadExtras`, `PoseService`, `PoseSender`, `VrRenderer` (cabeça da sala) | Orientação, extras, envio ao PC |
| Sala VR | `VrRoomActivity`, `VrRenderer`, `VrState`, `VrUi`, `TvApps` | Renderização, interação, conteúdo |
| Mãos | `HandTracker`, `HandPrior`, `FingerAim`, `DotDetector`, `DotPattern` | Inferência, 3D, filtros e gestos |
| Ponte PC | `PcLink`, `ControllerUdp`, `ControllerSender`, `BtForward` | Pacotes UDP |
| Controles | `BleController`, `ControllerHub`, `CtlState`, `ControllerActivity`, `PadView`, `PhoneOrientation`, `ArPose6`, `GamepadMap*`, `SPen*` | Entradas |
| Streaming | `moonlight/*`, `moonlightcore` | GameStream/Apollo |
| StormSaber | `StormSaberPane`, `StormSaberActivity`, `SongLibrary`, `assets/opensaber` | Jogo de ritmo |
| Android-only avançado | `applauncher/*`, `shizuku/*`, `aidl/IShellService.aidl` | Apps em VirtualDisplay, shell privilegiado |

Dependências entre módulos (item 11):
```
MainActivity ─┬─ PoseService ── PoseSender ── HeadTracker/HeadExtras ──► UDP 5556
              │                └─ ControllerHub ── BleController ── BtForward ──► UDP 5555/5558
              ├─ VrRoomActivity ─┬─ VrRenderer (ARCore, sensores, GL) ── HandTracker (MediaPipe) ── HandPrior/DotDetector
              │                  ├─ VrState / VrUi
              │                  ├─ PcLink ──► UDP 5556/5557
              │                  ├─ ControllerHub / ControllerUdp (recebe 5555/5558) / GamepadMap / FingerAim
              │                  └─ Presentation(VirtualDisplay): WebView | TvHome | MoonlightPane(moonlightcore) | StormSaberPane(SongLibrary) | AppLauncherPane(applauncher, shizuku)
              ├─ ControllerActivity ── PadView/PhoneOrientation/ArPose6/GamepadMap ── ControllerSender ──► UDP
              ├─ StormSaberActivity ── StormSaberPane, HeadTracker, ControllerHub, BleController
              └─ MoonlightActivity / MoonlightStreamActivity ── MoonlightSession ── moonlightcore (JNI)
```

---

## 4. Dependências (item 3)

| Item | Versão | Uso | iOS |
|---|---|---|---|
| AGP / Gradle / Kotlin | 8.5.2 / 8.7 / 1.9.24 | Build | — |
| compile/min/target SDK | 34 / 26 / 34 (`moonlightcore` compileSdk 35) | — | — |
| `com.google.ar:core` | 1.44.0 | 6DoF, câmera, passthrough | ARKit |
| `com.google.mediapipe:tasks-vision` | 0.10.14 | Mãos | MediaPipeTasksVision iOS (SPM) |
| `dev.rikka.shizuku:api/provider` | 13.1.5 | Shell privilegiado | Sem equivalente |
| `app/libs/spenremote-v1.0.1.jar`, `sdk-v1.0.0.jar` | Samsung | S Pen | Sem equivalente |
| BouncyCastle bcprov/bcpkix | 1.81 | Certificados e AES do pareamento | Security.framework / OpenSSL |
| jcodec | 0.2.5 | Patch de SPS H.264 | Avaliar se é necessário com VideoToolbox |
| okhttp / gson | 4.12.0 / 2.13.1 | HTTP / JSON | URLSession / Codable |
| LiteRT + LiteRT-GPU / OpenCV | 1.4.0 / 4.12.0 | Só `Stereo3DRenderer` (código morto) | Não portar |
| androidx.preference / annotation | 1.2.1 / 1.9.1 | Preferências do Artemis | UserDefaults |
| NDK | 27.0.12077973, ABIs arm64-v8a e armeabi-v7a | moonlight-core | Clang/Xcode arm64 |
| OpenSSL pré-compilado | 1.1.1q (EOL) | moonlight-common-c | Recompilar para iOS (versão suportada a decidir) |
| Opus pré-compilado | versão não registrada | Áudio | Recompilar para iOS |
| Modelo MediaPipe | `hand_landmarker.task` float16 v1 (download) | Mãos | Empacotar no bundle |

---

## 5. APIs exclusivas do Android (item 4)

| API | Onde | Equivalente iOS |
|---|---|---|
| ARCore (`Session`, `Frame`, `CameraIntrinsics`, `transformCoordinates2d`, `getProjectionMatrix`) | `VrRenderer`, `VrRoomActivity`, `ArPose6` | ARKit (`ARSession`, `ARFrame`, `ARCamera`) |
| `SensorManager` (game rotation vector, giroscópio, aceleração linear, pressão), `remapCoordinateSystem` | `VrRenderer`, `HeadTracker`, `HeadExtras`, `PhoneOrientation` | Core Motion (`CMDeviceMotion`, `CMAltimeter`) |
| `GLSurfaceView`, GLES 2.0, `GLES11Ext` OES, `SurfaceTexture` | `VrRenderer`, `ArPose6`, `AppWindowSurface` | Metal/MetalKit, `CVMetalTextureCache` |
| `DisplayManager.createVirtualDisplay` + `Presentation` | `VrRoomActivity:800`, `ExternalAppSession:184`, `RootAppSession:108` | **Não existe.** Renderizar UIViews/WKWebView em textura (ver `LIMITATIONS.md`) |
| `WebView` + `@JavascriptInterface` + `MotionEvent` sintético | `VrRoomActivity` | `WKWebView` + `WKScriptMessageHandler` + eventos via JS |
| `MediaCodec` (low-latency flags de fornecedores) | `MediaCodecDecoderRenderer`, `MediaCodecHelper` | VideoToolbox |
| `AudioTrack` low-latency | `AndroidAudioRenderer` | AVAudioEngine / AudioUnit |
| `MediaPlayer` | `StormSaberPane` | AVAudioPlayer / AVPlayer |
| Bluetooth LE (`BluetoothLeScanner`, `BluetoothGatt`) | `BleController` | Core Bluetooth |
| `InputDevice`, `KeyEvent`, `MotionEvent` de gamepad | `GamepadMap`, `VrRoomActivity`, `ControllerActivity` | GameController.framework |
| Botões de volume como entrada | `ControllerActivity:487-526` | Sem API pública (ver `LIMITATIONS.md`) |
| Foreground services, wake/Wi-Fi locks, notificações com ações | `PoseService`, `KeepAliveService` | Sem equivalente; `isIdleTimerDisabled` em primeiro plano |
| `WifiManager.MulticastLock` | `VrRoomActivity:1187` | Entitlement de multicast (restrito) |
| `SharedPreferences` | todo o app | UserDefaults (suites) |
| Shizuku, `su`/`app_process`, `InputManager.injectInputEvent`, `am`, `dumpsys` | `shizuku/*`, `applauncher/*` | Sem equivalente |
| Samsung S Pen Remote SDK | `SPenBridge` | Sem equivalente |
| Canvas/Bitmap/Paint/`GLUtils.texImage2D` | `VrUi`, `StormSaberPane` | Core Graphics/Core Text → `MTLTexture` |
| `Choreographer` | `VrRoomActivity` | `CADisplayLink` / `MTKView` |
| `getExternalFilesDir` | `SongLibrary` | Diretório Documents (com `UIFileSharingEnabled` e Files app) |

---

## 6. Bibliotecas multiplataforma e recursos reaproveitáveis (itens 5 e 8)

**Reaproveitamento direto (código C/C++ e recursos):**
- `moonlight-common-c` (fork Apollo), enet, reedsolomon: C portável. O moonlight-ios oficial compila a mesma base para iOS **[I]**.
- `pc_driver/common/protocol.h`: os structs podem ser incluídos via bridging header no Swift **ou** usados para gerar vetores de teste dourados. Recomendado: serializador Swift + teste que compara com `MemoryLayout` do struct C importado.
- Modelo `hand_landmarker.task` (o mesmo arquivo).
- `assets/opensaber/Gugi-Regular.ttf`, `Title.png`, `LICENSE_OpenSaberVR.txt`.
- Ícones `res/mipmap-*/ic_launcher.png`, de onde se gera o AppIcon (o maior tem 192 px; um ícone de 1024 px para iOS precisará ser ampliado ou refeito, a decidir).
- `linux_droiddeck/tools/test_host.cpp`: host SteamVR simulado, útil para testar os pacotes iOS contra o driver real sem SteamVR.

**Portar 1:1 (lógica pura em Kotlin, sem dependência de Android):**
- Matemática das mãos: `HandTracker.process`, `OneEuro`, `HandPrior`, máquina de pinça, `DotDetector`/`DotPattern`.
- `VrState`: geometria da tela curva, interseção de raio, layout.
- `PcLink` e `ControllerSender`: serialização.
- `SongLibrary`: parser de mapas Beat Saber.
- Lógica de jogo do `StormSaberPane`: constantes, colisão, pontuação.
- `GamepadMap`: modelo de mapeamento.
- `FingerAim`.
- Lógica do `MoonMouse`/`MoonPad`/`TvApps` (mapeamento de entradas).

**Shaders GLSL ES 2.0 → MSL** (tradução manual, mantendo a matemática): `LENS_FS`, `ROOM_FS`, `SURF_VS`, `HAND_FS` e os shaders de laser, passthrough e tela cheia em `VrRenderer.kt`.

---

## 7. Componentes que precisam ser reescritos (item 9)
- Renderização inteira: GL → Metal.
- Camada de sensores: SensorManager → Core Motion.
- ARCore → ARKit.
- UI das Activities → UIKit/SwiftUI.
- Pipeline de vídeo: `MediaCodec` + VirtualDisplay → VideoToolbox + Metal.
- Áudio: AudioTrack → AVAudioEngine.
- Camada HTTP/criptografia do Moonlight (Java, BouncyCastle, OkHttp) → Swift + Security/CommonCrypto ou OpenSSL.
- `WebView` → `WKWebView` (renderização em textura, injeção de entrada).
- BLE → Core Bluetooth; gamepad → GameController.
- `MediaPlayer` → AVFoundation.
- Painéis Canvas → Core Graphics.

---

## 8. Protocolos, portas e formatos (itens 6 e 7)
Ver **`PROTOCOLS.md`**. Resumo:
- UDP little-endian empacotado, com tamanho exato: cabeça 60 B "STH1" na porta 5556; mãos 92 B "KBH1" na 5557; controle 42/46/54 B "KBT1"/"KBQ1" na 5555 (direita) e 5558 (esquerda); comando 8 B na 4210.
- BLE GATT `7d0e0001/2/3-5354-4f52-4d56-525f43544c30`.
- GameStream: HTTP 47989, HTTPS 47984, RTSP 48010, UDP 47998-48000, PIN na 47990.
- Painel web na TCP 8787 (não usada pelo app).
- **Sem descoberta, sem checksum, sem haptics** no código publicado. *(A release v0.4 tem descoberta por broadcast e um agente de autorização no PC; ver §19.)*

---

## 9. Integração com Apollo (item 14)
- `moonlightcore` = Artemis reduzido + `moonlight-common-c` do fork Apollo **[V]** (`ControlStream.c:234-236`, `Input.h:198`, campos `Permission`/`VirtualDisplayCapable`/`ServerCommand` em `NvHTTP.java`).
- O StormVR **usa**: pareamento por PIN, `serverinfo`, `applist`, `appasset`, `launch`/`resume`/`cancel`, H.264/HEVC/AV1 8-bit, Opus estéreo, mouse/toque/gamepad/teclado, keep-alive por IDR a cada 1,2 s (`MoonlightSession.java:89-98`, exportado em `simplejni.c:274-278`).
- O StormVR **não usa**: virtual display (envia sempre `virtualDisplay=0`), permissões, server commands, clipboard, OTP, HDR/10-bit, surround, mDNS, WoL.
- No fluxo SteamVR, o Apollo/Sunshine captura o monitor (de preferência virtual) onde o compositor SteamVR desenha a imagem SBS já distorcida (`driver.cpp:1012-1145`). **O vídeo VR chega ao celular pelo Moonlight**, e a pose segue por UDP separado.
- Checagem web em 2026-12-03: o README do Apollo diz que o Artemis só existe para Android e que, no futuro, o Apollo deixará de ser compatível com o Moonlight "OG". O README do moonlight-ios oficial não menciona nenhuma extensão do Apollo. **Conclusão:** o iOS deve compilar o `moonlight-common-c` deste repositório (fork Apollo), e não o submódulo do moonlight-ios. As partes de UI e decodificação do moonlight-ios (GPL-3.0) servem de **referência**.

## 10. Integração com SteamVR (item 15)
- O driver (`pc_driver/driver/driver.cpp`) expõe:
  - um HMD em modo estendido (monitor, FOV 90/90, IPD 0,063, distorção k1 0,34 / k2 0,55 aplicada pelo compositor);
  - dois controles (perfil genérico ou Index, com esqueleto sintetizado por curls);
  - mãos (posição da palma, direção e pinça = trigger).
- Recebe cabeça (5556), mãos (5557) e controles (5555/5558). Responde só com `KbtCommand`.
- Configuração por `default.vrsettings`, painel Tk, overlay `stormvr_config.exe` e painel web na 8787 (memória compartilhada `Local\StormVRLive`).
- **O porte iOS não exige nenhuma mudança no driver** **[V]**: basta gerar pacotes byte a byte idênticos. O `deviceId`, a `session` e o `timeUs` monotônico precisam seguir as mesmas regras.

## 11. Rastreamento das mãos (item 16)
Ver **`HAND_TRACKING.md`**. Pontos-chave **[V]**:
- Só existe o caminho ARCore. O `HandLandmarker` roda em VIDEO, com 1 ou 2 mãos, GPU com fallback para CPU.
- Profundidade por escala com intrínsecos; One Euro (2,2/28/1,0); `HandPrior` anatômico; pinça com histerese 0,40/0,46-0,58.
- Lateralidade por votação; predição no render; pacote de 92 B sem esqueleto.

## 12. ARKit + MediaPipe compartilhando quadros (item 17)
**Viável** **[I, D]**: `ARFrame.capturedImage` (CVPixelBuffer) → conversão/redução num pool → `MPImage` → `HandLandmarker` `.video`, com `ARCamera.intrinsics` e `ARCamera.transform` do **mesmo** quadro. É o mesmo desenho do original com ARCore. Custo térmico e de FPS no A13 **a medir**. Detalhes em `HAND_TRACKING.md` §3-4.

## 13. Compilação e assinatura do IPA (item 18)
Ver **`BUILD_IOS.md`**. Resumo:
- Runner `macos` do GitHub Actions, Xcode, `xcodebuild -sdk iphoneos` com `CODE_SIGNING_ALLOWED=NO`, montagem de `Payload/StormVR.app` → `.ipa` sem assinatura.
- O Sideloadly/SideStore reassina com o Apple ID do usuário: certificado gratuito de 7 dias, sem entitlements especiais.
- Dependências nativas (OpenSSL, Opus, moonlight-common-c) compiladas no CI como bibliotecas estáticas arm64 por plataforma (decisão da Fase 2; ver `BUILD_IOS.md` §2.2).

---

## 14. Limitações do iOS (item 10)
Ver **`LIMITATIONS.md`**. As principais:
- sem VirtualDisplay/Presentation;
- sem rodar apps de terceiros na VR;
- sem Shizuku/root e sem S Pen;
- sem serviço em segundo plano para a cabeça 3DoF;
- recepção de broadcast UDP restrita (entitlement);
- botões de volume sem API pública;
- injeção de toque no WKWebView só via JavaScript;
- certificado de sideload de 7 dias.

## 15. Riscos técnicos (item 12)

| # | Risco | Prob. | Impacto | Mitigação |
|---|---|---|---|---|
| R1 | Desempenho e térmica no A13 com ARKit + MediaPipe + VideoToolbox + Metal estéreo simultâneos | Alta | Alto | Orçamento por subsistema, auto-tune, modo leve, medição contínua (TEST_PLAN) |
| R2 | Navegador WebView em textura sem VirtualDisplay | Alta | Alto | Protótipo cedo (Fase 7/8): captura de camada vs snapshot; medir FPS |
| R3 | Compilar moonlight-common-c + OpenSSL + Opus para iOS no CI | Média | Alto | Seguir o padrão do moonlight-ios; cache no CI |
| R4 | Pareamento e criptografia (BouncyCastle → iOS) | Média | Alto | Portar `PairingManager` com testes de vetor; validar contra Apollo real |
| R5 | Compatibilidade futura do Apollo com clientes não-Artemis | Média | Médio | Usar o core fork Apollo deste repositório; fixar versões testadas |
| R6 | MediaPipe iOS: formato de pixel e custo de conversão | Média | Médio | Pool BGRA; medir |
| R7 | Eixos e orientação ARKit × ARCore (paisagem esquerda/direita) | Média | Alto | Testes unitários de transformações + teste físico de recentro |
| R8 | Limites de sideload (7 dias, 3 apps, sem entitlements) | Certa | Médio | Documentar; não depender de entitlements pagos |
| R9 | Memória (3 GB) com WKWebView + stream 1080p + ARKit | Média | Alto | Liberar subsistemas inativos; medir com Instruments |
| R10 | Ausência de testes no projeto original | Certa | Médio | Criar vetores dourados a partir do código Kotlin antes de portar |
| R11 | `DotDetector` com possível bug de rotação | Média | Baixo | Portar fiel, validar, corrigir só com evidência |
| R12 | Credenciais Wi-Fi reais em `esp32_firmware/include/config.h` | Certa | Segurança | Não reproduzir; recomendar ao autor removê-las do repositório público e trocar a senha |

## 16. Restrições de licenciamento (item 13)

| Componente | Licença | Consequência |
|---|---|---|
| StormVR (todo o repo) | **AGPL-3.0** (arquivo `LICENSE`; o README diz GPL-3.0) | O app iOS é obra derivada: AGPL-3.0, com o código-fonte correspondente oferecido a quem receber o IPA |
| moonlight-common-c / Artemis / Moonlight | GPL-3.0 | Compatível com o StormVR; incompatível com a App Store (não se aplica, pois a distribuição é por sideload) |
| enet (cgutman) | MIT | Manter o aviso |
| reedsolomon `rs.c` | Estilo BSD | Manter o aviso |
| `minisdl.c`, `controller_list.h` | zlib | Manter o aviso |
| OpenSSL 1.1.1q | OpenSSL/SSLeay | Se migrar para OpenSSL 3.x: Apache-2.0 |
| Opus | BSD | Manter o aviso |
| MediaPipe + modelo | Apache-2.0 | Manter NOTICE e licença |
| OpenSaberVR (assets e lógica) | MIT © 2019 Daniel Isenmann | Manter a atribuição na tela do jogo e o arquivo de licença |
| Fonte Gugi | Sem licença no repo (normalmente OFL) **[I]** | Verificar e incluir o OFL antes de distribuir |
| Samsung S Pen SDK | Proprietário | Não portar e não redistribuir |
| ARCore SDK | Apache-2.0 + termos Google | Não usado no iOS |

O app iOS deverá ter uma tela "Licenças de terceiros" e incluir `LICENSE` (AGPL-3.0) no bundle. *(Feito na Fase 2: tela Sobre → Licenças.)*

## 17. Defeitos e inconsistências encontrados no original (registro, sem correção)
1. `PoseSender.kt:12` diz "48 bytes"; o pacote tem 60.
2. `esp32_firmware/LEIA-ME.txt`: tamanhos de pacote e biblioteca BLE (NimBLE) desatualizados.
3. `pc_driver/LEIA-ME.txt`: o firewall libera só 5555 e 5556; faltam 5557 e 5558.
4. `KeepAliveService.kt:51` usa `FOREGROUND_SERVICE_TYPE_SPECIAL_USE` a partir do SDK 29, mas o tipo só existe no 34 (`PoseService.kt:124` faz certo).
5. `MediaCodecHelper.initialize` é chamado duas vezes seguidas (`MoonlightSession.java:44,46`; inofensivo).
6. `ScreenSource` declarado e nunca atribuído; `Stereo3DRenderer` nunca instanciado (código morto que arrasta LiteRT e OpenCV).
7. `DotDetector` usa intrínsecos sem rotação (possível bug; ver `HAND_TRACKING.md` §2.10).
8. `PcLink` recebe `rateHz` e `orientationMode`, mas não os usa.
9. Callbacks do Moonlight sem implementação: rumble, LED, `setHdrMode`, `onPerfUpdate` (`MoonlightSession.java:133-140`). `stageFailed` não tenta de novo.
10. Documentos citados no README (`MOONLIGHT_PLANO.md`, `AUDITORIA_CONFIGURACOES.md`) ausentes.
11. Credenciais Wi-Fi reais em `esp32_firmware/include/config.h:5-6` (não reproduzidas aqui).

> Nota de verificação: um dos agentes da auditoria apontou que `requestIdrFrame()` não teria export JNI. A conferência manual mostrou que **existe** (`simplejni.c:274-278`). O item foi descartado.

## 18. Persistência (chaves → UserDefaults)
Suites do Android, a reproduzir 1:1 no iOS:
- `stormvr`: `host`, `port`, `rate`, `orient`, `sixdof`, `predms`, `btfwd`, `leanon`, `leancm`, `baroon`, `barogain`, `extrassteam`, `saberfixed`, `deviceId`.
- `vrroom`: `ipd`, `sep`, `tol`, `fov`, `k1`, `k2`, `sbs`, `fingerctl`, `dwell`, `fsfill`, `pcmode`, `pcpos`, `pcpinch`, `swap`, `iy`, `ip`, `hscale`, `hsrc`, `dleft`, `dscrw`, `dscrh`, `imupos`, `handfps`, `scraz`, `screl`, `scryaw`, `scrpitch`, `scrroll`, `pinchsmooth`, `clickfreeze`.
- `stormvr_moonlight`: `hosts`, `cert_<ip>` (vai para o Keychain), `uid`, `w`, `h`, `fps`, `kbps`, `fill`, `tvapp`, `askapp`, `localaudio`, `mousemode`, `ptrsame`, `ptrmode0`, `ptrmode1`, `padtopc`.
- `stormvr_saber`: `hand_d`, `len`, `hand_x`, `hand_z`, `aim_gain`, `walls`, `finger`.
- `stormvr_ctl`: `pc`, `hmd`, `left`, `spen_*` (S Pen não se aplica).
- Preferências do Artemis (`PreferenceConfiguration`/`ProfilesManager`): só os valores sobrescritos pelo StormVR são relevantes.

Defaults e faixas estão no Apêndice A.

---

## 19. Código publicado × releases (verificado na Fase 2, 2026-12-03)
**Método.**
- A árvore `Source/` foi comparada com o `main` do GitHub (API `git/trees`, SHA-1 de blob) e os **433 arquivos são idênticos** **[V]**.
- Releases: v0.1.0 (17/11), v0.2.0 (19/11), v0.3.0 (24/11) e **v0.4 (27/11/2026)**, com os assets `StormVR.COM.ARcore.apk`, `StormVR.SEM.ARcore.apk` e `driver.stormvr.para.pc.zip`.
- A tabela de strings do DEX do APK v0.4 "SEM ARcore" foi lida e os nomes de classe `com/stormvr/...` (sem as classes internas `$…`) foram comparados com as classes declaradas no fonte. Não houve descompilação de código.

**Resultado.**
- **25 classes existem só no APK v0.4** **[V]**: `AppNav`, `CrashLog`, `DevUi`, `FirstRunTip`, `HandCameras`, `HandPrefs`, `HandsSettingsUi`, `HeadAttitude`, `JoyConSection`, `PairingHelp`, `RootAccess`, `SteamVrFlow`, `StormActivity`, `StormSaberCamera`, `UpdateChecker`, `WelcomeText`, `moonlight/PcDiscovery`, `net/AuthPrompt`, `net/AuthorizedUi`, `net/DevicesSection`, `net/Discovery`, `shizuku/IShellService`, `vrroom/CursorFilter`, `vrroom/HandStabilizer` e `vrroom/SimpleHand`. Há ainda 4 músicas padrão `.ogg` do StormSaber. As 27 classes que aparecem "só no fonte" são, na maioria, classes aninhadas (`Fn`, `Item`, `Note`...), que o método conta de forma diferente; isso não indica remoção.
- **O anúncio "NoARCore com mãos" é verdadeiro para o binário e falso para o código publicado.** No fonte, sem ARCore não há mãos (`VrRoomActivity.kt:1027-1033`). O APK v0.4 "SEM ARcore" tem `HandCameras`/`SimpleHand`/`HandStabilizer`. Nenhum branch ou tag do repositório contém essas classes **[V]**: só existe o branch `main`; as tags `v0.2.0`, `v0.3.0` e `v0.4` apontam todas para o commit `a94f5af`, e a `v0.1.0` para o `d94dbcb`. Nenhuma das duas árvores tem `HandCameras`, `SimpleHand`, `Discovery` ou `stormvr_agent`.
- **Driver v0.4:** traz uma `driver_stormvr.dll` diferente da compilada a partir do fonte, mais `stormvr_agent.exe` e `stormvr_config.exe`, que não existem no fonte. As strings do agente indicam um protocolo de autorização em JSON (`{"stormvr":1,"t":…}`, `authok`/`authno`/`authwait`, `authorized.txt`, `STORMVR_BLOCKED`). **Não documentado e não implementado no porte**: implementá-lo a partir de strings seria inventar protocolo.

**Consequências.**
- Paridade-alvo = código publicado. As funções só do binário ficam como V04-xx (`FEATURE_PARITY.md`), `BLOCKED` até haver fonte.
- Risco L-19: o driver v0.4 pode recusar clientes que não passem pela autorização do agente. O driver compilado do fonte publicado não tem esse bloqueio.
- Recomendação: pedir ao autor o fonte da v0.4 (a AGPL-3.0 obriga a oferecê-lo a quem recebe o binário) ou autorizar formalmente a análise do binário para interoperabilidade.

## Apêndice A — Valores padrão das preferências

**`vrroom`** (`VrState.loadPrefs/savePrefs` 169-228; `VrRoomActivity.kt:291-292, 549, 557`):

| Chave | Padrão | Faixa | | Chave | Padrão | Faixa |
|---|---|---|---|---|---|---|
| ipd | 64 | 50-80 | | hscale | 1,0 | 0,3-3 |
| sep | 0 | ±20 | | hsrc | 0 | 0-1 |
| tol | 50 | 0-100 | | dleft | false | |
| fov | 90 | 60-120 | | dscrw / dscrh | 71 / 153 mm | 40-120 / 80-220 |
| k1 / k2 | 0 / 0 | 0-0,8 / 0-1,0 | | imupos | true | |
| sbs | false | | | handfps | 30 | 10-60 |
| fingerctl | true | | | scraz / screl | 0 | ±180 / ±80 |
| dwell | false | | | scryaw / scrpitch / scrroll | 0 | ±180 |
| fsfill | false | | | pinchsmooth | 0,5 | 0-1 |
| pcmode | false | | | clickfreeze | 120 ms | 0-400 |
| pcpos / pcpinch | true / true | | | swap / iy / ip | false | |

Valores **não persistidos** (padrões em memória do `VrState`): estéreo ligado, tela curva, mãos ligadas, lasers das mãos ligados, passthrough desligado, `handAim` 0, modo leve desligado, 2 mãos desligado, largura 3,6 m, distância 3,0 m, `wz` 0,5, `headHz` vindo de `Prefs.rate`. Textura da tela 1600×900; teclado com 2,2 m.

**`stormvr`** (`Prefs.kt`): host "", port 5556, rate 120, orient 0 (tratado como 2 = topo à direita), sixdof false, predms 30, btfwd true, leanon false, leancm 20 (2-60), baroon false, barogain 1,0 (0,3-3), extrassteam true, saberfixed false, deviceId aleatório.

**`stormvr_moonlight`** (`MoonlightStore.java:62-68`): w 1920, h 1080, fps 60, kbps 20000, fill false, tvapp "Desktop", askapp true, localaudio true, mousemode 0, ptrsame true, ptrmode0/1 0, padtopc true.

**`stormvr_saber`**: hand_d 0,30; len 1,80; hand_x 0,22; hand_z −0,30; aim_gain 1,7; walls true; finger true.
