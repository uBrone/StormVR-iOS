# Fase 8 — Interface e funcionalidades adicionais: relatório

**Estado:** EM ANDAMENTO. As funcionalidades da lista abaixo estão implementadas e compiladas no CI; a validação física ainda não foi feita (o VR Box será comprado depois). A Fase 9 não foi iniciada.

Legenda:
- **I** = implementado (compila e roda no app);
- **T** = coberto por teste automático;
- **F** = validado fisicamente no aparelho.

Neste relatório, nada está marcado **F**.

## 1. Auditoria de paridade (Android × iOS)

Base: `FEATURE_PARITY.md` e o código-fonte publicado do Android (`Source/android`). Não foi usado nada que só exista em APKs mais novos.

| Área (arquivo do Android) | iOS | Estado |
|---|---|---|
| Mira das mãos (`VrRoomActivity.updateHandsAndTriggers`): One Euro, estados aberta/fechando/pinçada, zona morta do arrasto, bolinha na linha olho→alvo | `VRRoomController` (`VROneEuro2`, `handState`, `tolM`) | I, T |
| `interact`/`pick`: cantos (redimensionar), barra de mover (órbita), barra de ferramentas, janela, teclado | `VRRoomController.update` | I, T |
| Clique prolongado e arrastar; rolagem (L1/R1, ±240) | `VRScreenInput` (porte do `MoonlightPane`) | I, T |
| Toque direto do indicador no teclado (poke) | `VRRoomController` | I, T |
| Dwell 1,2 s (olhar sem mãos) | `VRRoomController` | I, T |
| Uma ou duas mãos; lasers e indicadores | `VRRoomController` + `VRRenderer` | I |
| Barra de ferramentas (`VrUi.drawToolbar`), compacta e aberta | `VRToolbarLayout` + `VRPanelPainter` | I, T |
| Teclado virtual 3D (6 linhas, Shift de uma tecla, Win/⌘, .com, F1–F12, Esc, Tab) | `VRKeyboardLayout` + `VRPanelPainter` | I, T |
| Envio pelo Moonlight: mouse suavizado, toque nativo por ponteiro, VK `0x8000\|vk`, texto | `VRScreenInput` → `NativeInputSink` (moonlight-common-c) | I, T |
| Passthrough (câmera ao fundo) | câmera compartilhada (`HeadTrackingSession.cameraHub`), desenho em Metal | I (monocular) |
| Gamepad na sala (`padButton`, D-pad, analógicos, gatilhos; Start 2× → PC) | `VRSessionModel.handlePad` | I |
| `MoonPad` (gamepad → Xbox 360 no PC, Start 2× alterna, solta tudo ao sair) | `StreamPad` + `GamepadReader` | I, T |
| Extras do 3DoF (inclinar e barômetro, `KBT_HEAD_F_EXTRA`) | `HeadExtras` + `HeadTrackingEngine` | I, T |
| StormSaber (`StormSaberPane`, `SongLibrary`, `FingerAim`, `StormSaberActivity`) | módulo StormSaber + `StormSaberView` | I, T |
| Importação de músicas (pasta/.zip) | `ZipArchive` (framework Compression) + seletor do app Arquivos | I, T |
| Áudio .egg/.ogg | stb_vorbis + AVAudioEngine | I |
| Controles ESP32 por Wi-Fi (`ControllerUdp`, 5555/5558, KBT1/KBQ1) | `ControllerUdpReceiver` | I, T |
| Controles ESP32 por Bluetooth (`BleController`) | `BleControllerCentral` (CoreBluetooth) | I, T (parser) |
| `ControllerHub` (mãos, troca de mãos, fonte que some) | `ControllerHub` | I, T |
| `BtForward` (controle Bluetooth reenviado ao PC como se estivesse no Wi-Fi; 42 B ou 46 B com o carimbo do ESP32) | `BtForward` + opção na aba Controles ("btfwd", padrão ligado) | I, T |
| Controles como lasers na sala (`updateHubControllers`: gatilho clica, grip = botão direito, A/B/X/Y/Start/L3, analógico rola) | `VRRoomController.updateControllers` + `VRSessionModel.hubControllers` | I, T |
| Modo controle (`ControllerActivity`, `ControllerSender`, `PhoneOrientation`, `PadView`) | `ControllerModeView` + `PhoneControllerSender` | I, T |
| Tela Gamepad (`GamepadMapActivity`) | `GamepadView` (estado ao vivo) | I |
| Configurações: Headset, Sala VR, Controles, Moonlight | `SettingsTabs.swift` | I |
| Licenças | tela Sobre (stb_vorbis e OpenSaberVR incluídos) | I |
| Navegador na telona (`WebView` + `HOOK_JS`, Voltar/Avançar/Recarregar/Início/URL, zoom pela largura da página, teclado ao focar um campo) | `VRBrowser` (`WKWebView` capturado + JavaScript) + `VRToolbarLayout.browser` | I, T (barra e URL) |

## 2. Cursor da Fase 7 (P7-1): causa

A mira ruim não vinha de suavização insuficiente. Faltavam três peças do Android:
- o filtro One Euro com `minCutoff` dependente da tolerância;
- o cursor **congelado enquanto a pinça fecha** (o polegar puxa a mão no caminho);
- a **zona morta do arrasto** (`tolM`) com decaimento de 0,8 por quadro.

As três estão portadas com as mesmas constantes. A bolinha fica na linha olho→alvo, à distância da mão, como no original. Teste: `VRRoomControllerTests`.

## 3. O que não foi portado (ainda nesta fase)

| Item do Android | Situação |
|---|---|
| Sala VR aberta sem PC e a "TV" (TvHome) com a grade de apps | Adaptado: a sala abre pelo Moonlight; o botão Home alterna a telona entre o PC e o navegador. |
| StormSaber dentro da telona da sala | Não portado: o StormSaber abre como tela própria. |
| Ponteiro do sabre nos menus estéreo do StormSaber | Não portado: os menus respondem ao toque, e em estéreo aparecem nos dois olhos. |
| Posição 6DoF do celular-controle (ARCore / bolinhas `DotDetector`) | Não portado: o modo controle é 3DoF. |
| Edição por arrasto dos botões do controle na tela | Adaptado: ativar/desativar fica na configuração; mover e redimensionar não foram portados. |
| Remapeamento de botões do gamepad (`GamepadMap`) | Adaptado: o iOS já oferece em Ajustes › Geral › Controle de Jogo. |

## 4. Limitações do iOS (novas ou confirmadas)

- **Passthrough monocular:** o iPhone dá uma câmera traseira por vez à sessão compartilhada. A imagem é a mesma nos dois olhos (fundo plano, com preenchimento de aspecto e giro de 180° conforme a orientação) e **não é estéreo**.
- **Barômetro:** é o `CMAltimeter` (altitude relativa), não a pressão bruta do Android. O filtro, a deriva, a zona morta e os limites são os do Android.
- **Ogg Vorbis (L-11):** resolvido com o stb_vorbis (domínio público/MIT, um arquivo C, SHA-256 `97a8febc738e6a29fafc8d8bc557c7f17ad3db7ba6544485f59395cc6008b764`) no lugar de libogg + libvorbis.
- **Botões de volume (L-07):** o iOS não entrega esses botões aos apps, então não viram botões do controle.
- **Arquivos (L-16):** as músicas ficam em Arquivos › No meu iPhone › StormVR › Playlists, ou são importadas pelo botão "Importar…".
- **Wi-Fi do ESP32:** a recepção é unicast. Broadcast e multicast dependem do entitlement de multicast (L-06), então o ESP32 deve enviar para o IP do iPhone.
- **Navegador (L-08):** o `WKWebView` fica na janela, atrás da cena Metal. É capturado a cerca de 12 Hz por `takeSnapshot` e convertido para NV12, o formato do vídeo. A entrada é por JavaScript (eventos com `isTrusted = false`): alguns sites podem ignorar cliques ou digitação, e vídeo/WebGL podem sair parados na captura. Arrastar rola a página. Fica em modo computador (`preferredContentMode = .desktop`), sem imitar o user agent do Chrome.
- **StormSaber desenhado na CPU (Core Graphics):** é a mesma abordagem do Canvas do Android, com resolução de desenho em 1,5×. A otimização fica para a Fase 10.

## 5. Testes e CI

- **CI 47456920800 (80b1416, último commit de código desta entrega):** ✅.
  - Verificações estáticas e preservação dos 433 originais: ✅.
  - **249 testes**, 0 falhas, 1 pulado (o mesmo do Keychain, P3-5). Os 195 da Fase 7 continuam e passam.
  - Novos testes: Sala VR (mira, pinça, cantos, teclado, dwell, gamepad, controles como lasers, barra do navegador, URL), VRScreenInput, HeadExtras, StreamPad, StormSaber (ZIP, mapas, jogo, FingerAim) e StormInput (ControllerHub, UDP, BLE, BtForward, PhoneAngles, pacote do modo controle).
  - Build Release iphoneos arm64 sem assinatura e verificação da IPA (estrutura, arm64, iphoneos, permissões, modelo, licenças): ✅.
- **IPA:** `artifacts/phase8-ci-47456920800/StormVR-80b141640fc0-unsigned-ipa/StormVR-80b141640fc0-unsigned.ipa`, SHA-256 `9e7e1e5b346003fc1d0c227243f2817ebaea4ff9a0e7b29637dd060b66a19b81` (arm64, verificação da IPA ok).
- CI anterior, também verde: 47455169660 (fc1a5c3, navegador; 246 testes). IPA SHA-256 `452e744f02eb3906270b822f680432de5cc2dbc8db3fc3808b372d9a34b99e4d`.
- **Falhas que apareceram e foram corrigidas no caminho** (nenhuma verificação desativada):
  - esperados meus errados no ControllerHub: o original devolve o controle à mão pedida quando ela fica livre;
  - pitch testado em 90°, ponto singular do `asin` em Float;
  - passo de 10 ms no teste do StormSaber: a discretização do próprio original dava até 0,16 m.

> Checklist completo para marcar os resultados: `PHASE_8_CHECKLIST.md`.

## 6. Roteiro físico simplificado (quando houver tempo; sem VR Box dá para fazer os itens 1–6 na mão)

1. **Sala VR:** pince para clicar num ícone do desktop; segure para arrastar uma janela; puxe um canto da telona para redimensionar; arraste a barra de baixo para mover a tela. Toque em Home: a telona vira o navegador; clique num link, arraste para rolar, toque no campo de URL e digite um endereço.
2. **Teclado:** botão Teclado › digite com pinça e com a ponta do indicador; Shift, Enter e Backspace chegam ao PC.
3. **Gamepad:** na transmissão em tela cheia, o gamepad aparece como Xbox 360 no PC. Start 2× desliga e libera tudo.
4. **StormSaber:** importe um .zip do BeatSaver, jogue uma música com os dedos e confira o áudio, a sincronia, a pontuação e a tela de resultado.
5. **Modo controle:** com o PC, o SteamVR vê um controle 3DoF que segue o celular, e os botões da tela funcionam.
6. **Controle ESP32** (se houver): por Bluetooth e/ou Wi-Fi, aparece na aba Controles e move o sabre.
7. **Com o VR Box:** passthrough, extras do 3DoF (inclinar/agachar) e o roteiro P7-2 (`P7-2_ROTEIRO_STEAMVR.md`).

## 7. Pendências que continuam abertas

- P7-2, P7-3 e P7-4 (físicas). O SteamVR estéreo continua **não validado**; roteiro em `P7-2_ROTEIRO_STEAMVR.md`.
- P6-4: gamepad físico na transmissão. Está implementado (`StreamPad`, Start 2× alterna, opção no menu ■ e nos ajustes do Moonlight); falta o teste no aparelho.
- P6-5: o toque nativo no Apollo agora também é usado pela telona da sala no modo "Toque". Se o host recusar, volta sozinho para o mouse. Falta o teste no aparelho.
- Os itens da seção 3.

**Fase 9** (integração completa) e **Fase 10** (medição, otimização e validação física) não foram iniciadas.

## 8. Originais

Nenhum arquivo do Android, do driver ou do firmware foi alterado. A verificação "preservação dos originais" do CI cobre isso. O protocolo não mudou: o modo controle usa o `KbtPacket` do StormCore, já validado pelos vetores dourados.
