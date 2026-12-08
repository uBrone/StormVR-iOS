# StormVR para iPhone: guia para o OLUKE

Olá, OLUKE! Este documento explica o porte do StormVR para iOS para quem conhece o app Android por dentro. Ele mostra
onde está cada coisa, o que ficou igual, o que mudou e por quê, e principalmente **o que ainda não foi testado num
iPhone**. Os outros documentos de `docs/ios/` aprofundam cada parte e estão listados no fim.

> **Em uma frase:** é um porte, não uma versão nova. O objetivo é que o app do iPhone faça o mesmo que o app Android, com os
> mesmos textos, nomes e padrões. O que o iOS não permite está documentado, e cada diferença tem motivo e registro.

> **Estado (2026-12-08): fase 10 de 10, revisão de código feita.** O código está pronto e compila no CI. A revisão
> completa contra o seu código terminou: o que é seu, o que inventamos e já desfizemos e o que o iOS obriga a adaptar
> está em [`RELATORIO_ORIGINAL_X_INVENTADO.md`](RELATORIO_ORIGINAL_X_INVENTADO.md). Falta a parte física da Fase 10
> (testes no aparelho com o óculos, otimização e validação). Boa parte do que foi portado ainda não foi testada num iPhone: veja a seção 5.

---

## 1. O que este trabalho é (e o que não é)

- **É** um app iOS nativo (Swift + Metal) em `Source/ios/`, escrito lendo o código do app Android e copiando o comportamento
  função por função.
- **Não mexe no que é seu.** `Source/android`, `Source/pc_driver`, `Source/esp32_firmware` e `Source/linux_droiddeck` estão
  como vieram e não mudaram desde o primeiro commit deste repositório (dá para conferir com `git diff` contra o primeiro commit).
- **Usa o seu driver do SteamVR como está.** O iPhone fala o mesmo protocolo UDP do app Android: cabeça na 5556, mãos na
  5557 e controles na 5555/5558. Os pacotes são montados byte a byte como no `PoseSender`/`ControllerSender`, com testes
  automáticos.
- **A licença é a mesma (AGPL-3.0), e os créditos são seus.** O app mostra a autoria original na tela Sobre.
- **Não é um projeto concorrente.** A ideia é que você decida se quer o iOS no repositório oficial. Melhorias novas, se
  houver, só depois e em PRs separados, para você aprovar uma a uma.

## 2. As regras que seguimos

1. **Porte fiel.** Antes de escrever cada parte, lemos o trecho correspondente do Kotlin (por exemplo, `VrRenderer.kt`)
   e copiamos números, limites, padrões e ordem das coisas. Quando o iOS escapou disso por engano, voltamos ao original
   (veja a seção "Revertido" no registro).
2. **Textos iguais aos seus.** Todo texto visível é copiado do Android, no lugar correspondente. Isso inclui a diferença
   entre "Sala VR" (tela inicial, Ajustes, título da Sala) e "Sala 3D" (tela Moonlight, Apps na TV), para os seus tutoriais
   valerem também no iPhone.
3. **Mesmas chaves e padrões das preferências.** Por exemplo, `vrroom`: `ipd`, `sep`, `fov`, `k1`, `k2`, `tol`,
   `clickfreeze`, `pcmode`, `swap`, `iy`, `ip`, `imupos`, `pinchsmooth`, `scr*`; e `stormvr`: `host`, `port`, `rate`,
   `sixdof`, `orient`, `hscale`, `handfps`, `pcpos`, `pcpinch`. O que não é salvo no Android (estéreo, mãos, modo câmera…)
   também não é salvo no iOS.
4. **Toda diferença é registrada** em [`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md), com o motivo e a função do original
   que ela toca.

## 3. Onde está cada coisa (Android → iOS)

| No Android | No iOS |
|---|---|
| `MainActivity.kt` (tela inicial) | `App/Sources/HomeView.swift` |
| `SettingsActivity.kt`, `ExtrasUi.kt`, `SupportUi.kt` | `App/Sources/SettingsView.swift`, `SettingsTabs.swift` |
| `Prefs.kt` | `StormCore/StormSettings.swift` (e `VRPrefs` em `VRRoomView.swift` para o `vrroom`) |
| `HeadTracker.kt`, `ArPose6.kt`, `HeadExtras.kt`, `PoseSender.kt`, `PoseService.kt` | `StormTracking/Head/*` (ARKit no lugar do ARCore) |
| `vrroom/HandTracker.kt`, `HandPrior.kt` | `StormTracking/Hands/*` (MediaPipe HandLandmarker, o mesmo modelo) |
| `vrroom/DotDetector.kt`, `DotPattern.kt` | `StormTracking/Hands/DotDetector.swift`, `StormCore/DotPattern.swift` (desenho em `App/Sources/ControllerModeView.swift`) |
| `vrroom/PcLink.kt` | `StormCore/PCLink/*` e `StormCore/Protocol/*` |
| `vrroom/VrRoomActivity.kt`, `VrState.kt` | `App/Sources/VRRoomView.swift` (sessão, entradas, barra), `VRRoomStartPanel.swift` (tela inicial da Sala), `VRBrowser.swift` (navegador) |
| `vrroom/VrRenderer.kt` | `StormRender/VRRenderer.swift` (Metal no lugar do GLES) |
| `vrroom/VrUi.kt` | `StormRender/VRPanels.swift`, `VRPanelPainter.swift`, `VRRoomController.swift` |
| `vrroom/TvApps.kt` (`TvHome`, `MoonlightPane`) | `StormRender/VRTvHome.swift`, `App/Sources/VRTvMoonlight.swift` |
| `vrroom/FingerAim.kt` | `StormSaber/SaberGame.swift` (`FingerAim`), usado pela Sala e pelo StormSaber |
| `moonlight/*` (`MoonlightSession`, `MoonlightStore`, `MoonMouse`, `MoonPad`, telas) | `StormStreaming/*` (moonlight-common-c, OpenSSL e Opus compilados para iOS), `App/Sources/MoonlightViews.swift`, `StreamView.swift` |
| `ControllerHub.kt`, `BleController.kt`, `ControllerUdp.kt`, `BtForward.kt`, `CtlState.kt` | `StormInput/ControllerHub.swift`, `BtForward.swift` |
| `ControllerActivity.kt`, `ControllerSender.kt`, `PadView.kt`, `PhoneOrientation.kt` | `StormInput/PhoneController.swift`, `App/Sources/ControllerModeView.swift`, `App/Sources/PadTouchView.swift` (o `PadView`) |
| `GamepadMap.kt`, `GamepadMapActivity.kt` | `App/Sources/Gamepad.swift` |
| `StormSaberActivity.kt`, `vrroom/StormSaberPane.kt`, `vrroom/SongLibrary.kt` | `StormSaber/*`, `App/Sources/SaberPane.swift` (o `StormSaberPane`: menus, ponteiro, toques), `App/Sources/StormSaberView.swift` (sessão, cena e jogo avulso), `App/Sources/VRTvSaber.swift` (na telona da Sala) |

**Sem equivalente no iOS**, porque o sistema não permite (detalhes em [`LIMITATIONS.md`](LIMITATIONS.md)):
- `applauncher/*`: abrir outros apps dentro da Sala.
- `shizuku/*`: root/Shizuku.
- `SPen*`: o SDK da S Pen é só Samsung Android.
- Botões de volume como controle.
- `KeepAliveService`: o iOS não deixa o app rodando em segundo plano.

## 4. O que mudou em relação ao Android, resumido

A lista completa, com commits, está em [`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md) §1 e §4. Os pontos que você
notaria usando o app:

**Adaptações obrigatórias ao iOS (mesma função, outro meio)**
- O iPhone não tem botão Voltar. Na Sala, um botão no canto faz o Voltar (sai da VR para a tela inicial da Sala), e uma
  seta no topo do painel fecha a Sala.
- O navegador da telona é o `WKWebView` capturado em imagem. O iOS não tem `VirtualDisplay`/`Presentation` (L-01, L-08).
- O barômetro é o `CMAltimeter` (altitude relativa).
- A peça "Apps" da Home da telona e a aba "S Pen" mostram "não disponível no iOS".
- O texto das músicas do StormSaber aponta para a pasta do iPhone (Arquivos › No meu iPhone › StormVR › Playlists).

**Escolhas técnicas com o mesmo resultado**
- A suavização da posição 6DoF usa constante de tempo, porque o iOS lê a 100 Hz e não por quadro de tela.
- A previsão das mãos roda a ~60 Hz junto do envio ao PC.

**Mudanças de comportamento que pedimos para você avaliar**
- Na Sala, com mais de um PC pareado, a peça Moonlight pergunta "Em qual PC conectar?". No original ela abre sempre o
  primeiro PC da lista. O botão que escolhe o app da TV, nos Ajustes do Moonlight, também pergunta o PC. Num teste, isso fez a Sala tentar um PC de outra rede e dar erro sem explicar. Com um PC só,
  nada muda. Se preferir o comportamento original, é só tirar.
- Mãos no SteamVR: a direção do controle passou a ser a linha da cabeça até a pinça (como o laser da Sala), em vez de
  pulso → dedo médio. Assim o clique por pinça não tira a mira do botão. O pacote e o seu driver não mudam.
- O "Estabilizar o clique" da Sala também vale para o SteamVR: a mira para enquanto os dedos fecham e logo depois da
  pinça, e uma falha curta da pinça não solta o gatilho.
- "Abrir rastreamento 6DoF" ganhou na tela inicial a chave "Rastrear as duas mãos". Sem painel, ele ficava sempre com
  1 mão, e o SteamVR não recebia a segunda.

**Coisas que inventamos e depois desfizemos** (para você saber que foram vistas): segurar 0,6 s nos botões, telona a 2,5 m,
bolas menores nas mãos, telona salva entre aberturas e IP do PC tirado do Moonlight. Tudo voltou ao original.
Também inventamos o desenho: mãos em linhas finas, cenário em grade e lasers com outras cores (todos já corrigidos).
Na revisão final (Fase 10, 2026-12-08) achamos e corrigimos mais: o "≡" do controle parava a transmissão, o reenvio
dos controles Bluetooth só ligava ao mexer na chave, um menu "Modo PC" próprio do iOS, opções nos Ajustes e na
qualidade do Moonlight que não são suas, e detalhes do desenho do StormSaber. A lista por setor está em
[`RELATORIO_ORIGINAL_X_INVENTADO.md`](RELATORIO_ORIGINAL_X_INVENTADO.md).

## 5. O que foi testado e o que não foi

**Esta é a seção mais importante.** Testes automáticos (XCTest) rodam no GitHub Actions a cada commit e cobrem a lógica:
pacotes do protocolo, filtros, layout da barra e do teclado, pareamento etc. Mas **só o teste num iPhone de verdade diz se
funciona**. O aparelho usado é um iPhone SE 2020 (iOS 18), **ainda sem o óculos VR Box**.

**Testado no iPhone ✅** (evidência em [`VALIDATION_SUMMARY.md`](testes/VALIDATION_SUMMARY.md) e nos relatórios das fases):
- instalação por sideload e o MediaPipe rodando;
- pacotes chegando ao seu driver nas 4 portas, inclusive o driver oficial v0.4;
- parear com o Apollo por PIN, lista de apps com capas, pareamento persistente;
- transmissão do PC: vídeo HEVC 1080p por hardware, áudio Opus, mouse, tela cheia fora da VR;
- Sala 3D desenhada, cabeça 3DoF e recentro, mãos em 3D, clique por pinça, PC na telona com laser/pinça.

**Implementado, compila e tem testes automáticos, mas NÃO foi testado no iPhone ⏳:**
- 6DoF pelo ARKit;
- IPD, lente e distância entre as imagens (precisam do VR Box);
- telona (cantos, mover, curva) e teclado virtual;
- clique por olhar e navegador na telona;
- Home da telona e Moonlight dentro dela;
- tela inicial da Sala com as abas;
- Modo PC/SteamVR com cabeça e mãos de verdade (roteiro em [`P7-2_ROTEIRO_STEAMVR.md`](testes/P7-2_ROTEIRO_STEAMVR.md));
- controles ESP32 (BLE e Wi-Fi), BtForward, modo controle de outro celular e gamepad → Xbox 360;
- controle 6DoF com bolinhas (detecção na câmera do headset e calibração) e pela câmera do próprio controle (ARKit);
- editor dos botões do controle na tela;
- StormSaber jogando de verdade (áudio, ritmo), avulso e dentro da telona;
- extras do 3DoF (inclinar, barômetro);
- transmissão longa (15 min).

Os testes pendentes estão em [`PHASE_8_CHECKLIST.md`](testes/PHASE_8_CHECKLIST.md) e em
[`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md) §5. Este guia é atualizado conforme forem feitos.

**Perguntas para você sobre a Sala 3D.** No iPhone vimos quatro coisas que, pelo código, seu app também faz. Detalhes em
[`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md) §4.4. Não temos um Android para comparar, por isso perguntamos:
1. No Android, fechar a mão inteira (sem pinçar) às vezes vira pinça e clica?
2. O "Centrar" deveria trazer a telona de volta para a frente depois de ela ser arrastada pela barra? Hoje ele só
   recentra a cabeça, nos dois apps.
3. A telona balança quando você a arrasta segurando a pinça?
4. As mãos funcionam pior dentro da sala do que no teste de rastreamento?
5. Com o teclado aberto, o ponto do laser aparece sobre as teclas? No seu `drawLasers` ele fica 1 cm atrás da
   superfície do teclado (`+kr[1]`); no iOS deixamos 1 cm à frente, para não ficar escondido.
6. Segurar X (apagar, com o teclado aberto) ou L1/R1 (rolar) no gamepad repete a ação no Android? Seu `padButton` usa
   `if (down)`, então a repetição de tecla do sistema repetiria; o iOS não repete.
7. No StormSaber, as paredes e os textos "ERROU"/"PAREDE" não giram com a cabeça (não passam por `toCam`), mas os cubos
   giram. É de propósito? O iOS copiou como está.

O desenho da mão no iOS (linhas finas e bolas de 8 mm) não era igual ao seu. Em 2026-12-07 ele passou a ser igual ao
seu `drawHands`: ossos afinando (`jointR`), palma com espessura e a mesma luz. Em 2026-12-08 o cenário da sala
(`drawRoom` e `ROOM_FS`) e as cores e o cabo dos lasers (`drawLasers`) também passaram a ser iguais aos seus ([`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md) §4.3).

## 6. O que ainda não foi portado

Tudo o que o iPhone permite está portado. A posição 6DoF do celular-controle pela câmera dele usa o ARKit no lugar do
ARCore (2026-12-08). Ficam de fora só o que o iOS não tem: AV1 no SE 2020, apps do Android na Sala, root/Shizuku, S Pen,
botões de volume e o funcionamento com a tela apagada ([`LIMITATIONS.md`](LIMITATIONS.md)).

A situação de cada item do app Android está em [`FEATURE_PARITY.md`](FEATURE_PARITY.md).

## 7. Como compilar e instalar

- **Compilar:** não precisa de Mac. O GitHub Actions gera o IPA sem assinatura a cada push ([`BUILD_IOS.md`](BUILD_IOS.md)).
  Para rodar localmente num Mac: `xcodegen` em `Source/ios` e abrir `StormVR.xcodeproj`.
- **Instalar no iPhone:** Sideloadly com um Apple ID gratuito ([`INSTALAR_NO_IPHONE.md`](INSTALAR_NO_IPHONE.md)).

## 8. Como revisar

- As mensagens de commit e os comentários do código citam a função do Kotlin que portam (por exemplo, `` `enterVr` ``,
  `` `startPcLink` ``, `` `VrRenderer.kt` (pinchSmooth) ``). Dá para abrir os dois lado a lado.
- Para conferir uma tela, compare os textos: devem ser os mesmos do Android.
- Se algo estiver diferente do que você fez e não estiver no registro, é falha nossa. Basta apontar, e a regra é voltar ao
  original.

## 9. Mapa dos documentos

Na raiz de `docs/ios/` ficam só os documentos de leitura; o resto está em duas pastas: `tecnico/` (como o app
funciona por dentro) e `testes/` (roteiros e resultados no aparelho).

Alguns documentos citam relatórios de fase (`PHASE_2_REPORT.md` a `PHASE_8_REPORT.md`, `PHASE_3_REVIEW*.md`,
`PHASE_4_DEVICE_*.md`). Eles são o diário do desenvolvimento e ficaram no repositório de trabalho, fora deste. O que
importa deles está resumido em [`VALIDATION_SUMMARY.md`](testes/VALIDATION_SUMMARY.md) e em
[`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md); se quiser algum, é só pedir.

| Documento | Para quê |
|---|---|
| **este guia** | começar por aqui |
| [`INSTALAR_NO_IPHONE.md`](INSTALAR_NO_IPHONE.md) | instalar o IPA no iPhone pelo Windows (Sideloadly) |
| [`BUILD_IOS.md`](BUILD_IOS.md) | como o app é compilado no GitHub Actions |
| [`ROADMAP.md`](ROADMAP.md) | as 10 fases e o estado de cada uma |
| [`CONTRIBUICAO_UPSTREAM.md`](CONTRIBUICAO_UPSTREAM.md) | como o porte chega ao projeto original (fork e Pull Request) |
| [`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md) | tudo o que mudou, manteve, adaptou ou reverteu, com commit e referência no original |
| [`VALIDATION_SUMMARY.md`](testes/VALIDATION_SUMMARY.md) | o que foi conferido num iPhone, com o build usado |
| [`PHASE_8_CHECKLIST.md`](testes/PHASE_8_CHECKLIST.md) | testes no aparelho que ainda faltam |
| [`FEATURE_PARITY.md`](FEATURE_PARITY.md) | cada funcionalidade do Android e o estado no iOS |
| [`LIMITATIONS.md`](LIMITATIONS.md) | o que o iOS não permite e as alternativas |
| [`ARCHITECTURE.md`](tecnico/ARCHITECTURE.md) | módulos, fluxos de dados e threads do app iOS |
| [`PROTOCOLS.md`](tecnico/PROTOCOLS.md) | os protocolos do driver e do Moonlight como o iOS os usa |
| [`HEAD_TRACKING.md`](tecnico/HEAD_TRACKING.md), [`HAND_TRACKING.md`](tecnico/HAND_TRACKING.md) | cabeça e mãos em detalhe |
| [`AUDIT.md`](tecnico/AUDIT.md) | a auditoria do código Android feita antes do porte (Fase 1) |
| [`TEST_PLAN.md`](testes/TEST_PLAN.md), [`P7-2_ROTEIRO_STEAMVR.md`](testes/P7-2_ROTEIRO_STEAMVR.md) | como cada parte é provada e o roteiro do SteamVR |

Última atualização: 2026-12-05.
