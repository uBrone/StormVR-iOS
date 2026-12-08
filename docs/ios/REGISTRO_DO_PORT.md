# StormVR iOS — Registro do port

Documento único sobre o que o port para iOS fez em relação ao app Android original (`Source/android`).
Regra do projeto: **portar, não inventar.** Toda diferença do original aparece aqui, com o motivo, e só entra com o
"de acordo" do usuário.

A auditoria é feita **setor por setor**, comparando o código do iOS com o do Android:

| Setor | Auditoria | Data |
|---|---|---|
| Cabeça (rotação, previsão, recentro, 6DoF, extras do 3DoF, modo câmera) | ✅ feita | 2026-12-05 |
| Mãos (rastreador, pinça, filtros, anatomia, mira, previsão) | ✅ feita | 2026-12-05 |
| Sala VR (telona, barra, cliques, teclado, óptica, gamepad, dedos na tela) | ✅ feita (navegador interno só por cima). A tela inicial da Sala no celular (`buildStartPanel`), achada depois, foi portada em ccc5a2c | 2026-12-05 |
| Desenho da Sala (`VrRenderer`: cenário, mãos, lasers, telona; `VrUi`: barra, teclado, diagnóstico) | ✅ feita em 2026-12-07/08 (não estava na auditoria de 2026-12-05); diferenças corrigidas, ver §4.3 | 2026-12-08 |
| Mãos → PC (pacote KBH1, `PcLink.handLoop`) | ✅ feita: mesma conta (centro da palma, pulso → base do médio, referencial da cabeça), flags e intervalo de 16 ms (`HandPacketBuilder`, `sendHandsIfDue`). Única diferença: com as mãos desligadas o Android manda pacotes sem lado rastreado e o iOS não manda; no driver (`driver.cpp:1927-1938`) os dois casos dão mãos não rastreadas | 2026-12-08 |
| StormSaber (`StormSaberPane`, `SongLibrary`, `FingerAim`) | ✅ feita: regras do jogo (surgimento, corte, pontos, combo, vidas, paredes, fim), leitura das músicas v2/v3/v4 e dedos como sabres iguais. Desenho corrigido em 2026-12-08: fundo estava de cabeça para baixo, faltava o brilho da barra do cubo, popups e placar sem a fonte Gugi e sem a sombra, a tela de resultado desenhava cubos e placar atrás do menu, paredes giravam com a cabeça (o original não gira) | 2026-12-08 |
| Celular-controle (`ControllerActivity`, `ControllerSender`, `PhoneOrientation`) | ✅ feita: pacote de 42 bytes a 100 Hz, flags, eixos escolhidos/invertidos, analógico como o ADC do ESP32, roll/pitch/yaw e recentrar com a mesma conta; só os dois primeiros IPs (PC e celular do headset), como no original. Configuração e ≡ corrigidos (§4.3) | 2026-12-08 |
| Reenvio Bluetooth → PC (`BtForward`) | ✅ feita: pacotes de 42 B e 46 B (quatérnio), flags, portas e carimbo iguais. Diferença corrigida: o iOS só ligava o reenvio quando a chave era mexida; agora liga pela preferência (padrão ligado) ao abrir a tela inicial e ao iniciar o rastreamento, como `MainActivity.onResume` e `PoseService` | 2026-12-08 |
| Controles ESP32 / outro celular (`ControllerHub`, `ControllerUdp`, `BleController`) | ✅ feita: dono de cada mão, troca, 600 ms de atividade, portas 5555/5558, pacotes 42 B e 46 B, "ESP32 Wi-Fi" × "celular Wi-Fi", Bluetooth (UUIDs, quatérnio int16, ângulos × 100, carimbo de 16 bits desenrolado) iguais. O iOS também esquece o último estado ao parar o hub; no original ele vira inativo em 600 ms (mesmo efeito) | 2026-12-08 |
| Gamepad na Sala (`padButton`, `dispatchKeyEvent`, `dispatchGenericMotionEvent`) | ✅ feita: mesma tabela de botões (teclado aberto × fechado), Start duas vezes em 0,45 s alterna laser ↔ PC (Xbox 360) só com o PC transmitindo, d-pad contínuo (largura e distância) com o teclado fechado e passo de 350/110 ms com ele aberto, gatilhos L2/R2. Mapeamento global (`GamepadMap`) fica com o iOS (adaptação já registrada). Dúvida em §4.3: repetição ao segurar X/L1/R1 | 2026-12-08 |
| Streaming e PC (`MoonlightSession`, `MoonlightStore`, `MoonPad`, `MoonMouse`, `PoseSender`, `PcLink`) | ✅ feita: configuração da sessão (resolução, fps, bitrate e padrões, SOPS, áudio estéreo e também no PC, pacote de 1392 B, cor Rec.709 limitada), pedido de quadro a cada 1,2 s, "Encerrar" com `quitApp`, gamepad → Xbox 360 (Start duas vezes em 450 ms), os três modos de mouse com os mesmos tempos e limiares, pacote da cabeça de 60 B (flags POS/EXTRA, trackingMode, carimbo da captura, recentro). Diferenças: AV1 não é pedido (§4.4); o batimento de 25 ms do `PoseSender` não é preciso no iOS (o CoreMotion entrega amostras com a cabeça parada) | 2026-12-08 |
| Ajustes e tela Moonlight (`SettingsActivity`, `ExtrasUi`, `MoonlightActivity.refreshQuality`/`refreshTv`) | ✅ feita em 2026-12-08, com diferenças corrigidas: Headset tinha lente/IPD e taxa da cabeça (invenção) e não tinha a porta UDP nem o "3DoF avançado"; Controles tinha "Escutar controles agora", "Trocar direita ↔ esquerda" e o status ao vivo (invenção) e não tinha "Permissões Bluetooth"; Ajustes › Moonlight tinha qualidade, gamepad e "telona como toque" (no original é só "Abrir o Moonlight"); a qualidade na tela Moonlight tinha 1600×900, só 30/60 fps, bitrate livre de 5 a 80 Mbps e não tinha os botões da telona por controle nem o do gamepad. Agora tudo igual, com os textos do original | 2026-12-08 |
| Celular-controle 6DoF pela câmera (`ArPose6`, `CtlState`, `ControllerSender` com posição) | ✅ portado em 2026-12-08: mesma conta (referencial no Recentrar, frente/esquerda/cima, suavização 0,25 + erro × 18, mapeamento `p6s`/`p6i`/`p6scale`), mesmos textos de estado e o pacote de 54 B só para o PC (o headset recebe os 42 B com a bandeira, como no original). O ARKit entra no lugar do ARCore | 2026-12-08 |

Daqui em diante, **cada commit que muda comportamento atualiza este registro.**

**Nomes e textos (decisão do usuário, 2026-12-05):** o port é um fork e os tutoriais do criador citam as telas pelo
nome. Todo texto visível usa **o mesmo texto do original no lugar correspondente**. O original usa os dois nomes da
Sala, e o port copia cada um onde ele aparece:
- **"Sala VR"**: atalho da tela inicial, Ajustes ("🥽 Sala VR", "Abrir a Sala VR"), título "StormVR — Sala VR", textos
  do gamepad e do Modo controle, `README.txt`;
- **"Sala 3D"**: tela Moonlight ("TV da Sala 3D (modo TV)", "Perguntar o app ao abrir na Sala 3D", "App para a TV da
  Sala 3D", "Telona (Sala 3D)"), "Gamepad → laser da Sala 3D", "Apps do Android na TV" ("janela da Sala 3D").

Texto novo, que não existe no original (exigência do iOS), segue o termo usado no mesmo contexto do original.

---

## 1. O que mexemos
Mudanças feitas para o iOS ficar igual ao original (ou porque faltava algo).

| Setor | Mudança | Commit | Referência no original |
|---|---|---|---|
| Cabeça / modo câmera | Com a câmera ligada, a cena usa o campo de visão real da câmera (dos intrínsecos), e não os 90° dos ajustes | 81e141f | `VrRenderer.kt` `getProjectionMatrix` (updateAr) |
| Cabeça / modo câmera | Com a câmera ligada, a cena gira com a rotação do instante da imagem (histórico de 64 rotações; agora − atraso − 12 ms) | 81e141f | `VrRenderer.kt` `rotationAt`, `updateHead` (`syncPass`) |
| Cabeça / modo câmera | Com a câmera ligada, a posição 6DoF fica no último quadro, sem previsão nem suavização | d7e6d04 | `VrRenderer.kt` `updateHead` (`age = 0`, `posS = target`) |
| Cabeça | Previsão da rotação ao desenhar a Sala VR (padrão 30 ms) e seletor "Previsão de rotação" (desligada/15/22/30/40/60 ms) | a9257ba | `VrRenderer.kt` `predictRotation`; `VrRoomActivity.kt` botão `predBtn`; `Prefs.predictionMs` |
| Mãos | A mira usava o tempo desde o boot em Float no filtro One Euro: com dias de celular ligado, o filtro travava/pulava. Agora conta desde o início da Sala | 9b74b91 | `VrRoomActivity.kt` `aimFilter.apply(…, (nanoTime − t0Ns)/1e9)`; `HandTracker.kt` "o Float perde precisão com o tempo desde o boot" |
| Mãos / modo câmera | Com a câmera ligada, a previsão das mãos não soma o atraso da câmera | 9b74b91 | `VrRenderer.updateHands` (`camLat = 0`) |
| Sala VR | Dedos na tela como controles (`fingerctl`, padrão ligado): metade esquerda/direita, tocar = clique, segurar 150 ms e arrastar = mira; só no lado sem controle e sem laser de mão | f7d8b89 | `FingerAim.kt`; `VrRoomActivity.updateFingerControllers`, `fingerTouch` |
| Auditoria | 6 divergências voltaram ao original (ver §4.2) | 279d574 | — |
| Sala VR | Tela inicial da telona (Home): degradê, "StormVR", "Escolha o que abrir na tela" e as peças Navegador, Moonlight, StormSaber e Apps, com as medidas do original. A Sala abre nela; sair do Moonlight desconecta e reabrir conecta de novo | dc240d7 | `TvApps.kt` `TvHome`; `VrRoomActivity.showTv` |
| Sala VR | Barra sempre com Voltar, Avançar, Recarregar, Início e URL (antes, com o PC na telona, escondia esses botões). Voltar fora do navegador volta à Home; Início abre o navegador na página inicial; Home volta à Home | dc240d7 | `VrUi.layoutToolbar`; `VrRoomActivity.toolbarAction` |
| Sala VR | Teclado vai ao PC só com a transmissão ativa e na telona; fora disso, ao navegador. B/X do gamepad = Voltar/Recarregar do navegador sempre | dc240d7 | `VrRoomActivity.moonLive`, `padButton` |
| Sala VR | A Sala abre pelo atalho "Sala VR" da tela inicial, sem PC. A peça Moonlight usa o primeiro PC pareado e o app da TV (padrão "Desktop") ou, com "Perguntar o app" ligado e mais de um app, o seletor "Qual app abrir no PC?" na telona (imagens do Sunshine, rolagem lateral). Mensagens ("Conectando a…", "Nenhum PC pareado…", "Transmissão encerrada… Toque em ⌂ e abra de novo.") aparecem na telona. "■ Encerrar sessão" fica no canto da telona, fecha o app no PC e volta à Home | 88b51f0 | `TvApps.kt` `MoonlightPane` (`open`, `showPicker`, `endSession`, `onEnded`); `MainActivity` tile "Sala VR" |
| Sala VR / PC | A Sala só envia cabeça e mãos ao PC com "MODO PC (SteamVR)" ligado (`pcmode`, padrão desligado). Sem IP na tela inicial, avisa "Modo PC: defina o IP do PC na tela inicial do StormVR." e não envia; com IP, "Modo PC: enviando cabeça e mãos para …". Antes, a Sala sempre enviava e, sem IP, usava o IP de um PC do Moonlight (invenção). O Modo PC continua ligando o envio sempre (`trackSession`), também só com o IP da tela inicial | 377bf74 | `VrRoomActivity.startPcLink`, `pcBox` |
| Sala VR | A densidade da telona segue a largura da página do navegador (`dpiFor`): o texto do "■ Encerrar sessão" (15 sp) e o início da rolagem (8 dp) mudam com Z+/Z−, que valem mesmo sem abrir o navegador. Na "Tela cheia" da Sala o "■ Encerrar sessão" aparece no mesmo lugar da imagem | 377bf74 | `VrRoomActivity.dpiFor`, `stepScale`; `MoonlightPane.endBtn` |
| Moonlight | Opções "TV da Sala VR (modo TV)": app aberto na TV (lista do primeiro PC pareado) e "Perguntar o app ao abrir na Sala VR" | 88b51f0 | `MoonlightActivity` `chooseTvApp`, `refreshTv`; `MoonlightStore.tvApp/askApp` |
| Sala VR | Tela inicial da Sala no celular: "StormVR — Sala VR", "ENTRAR NO MODO VR", "TELA CHEIA (usar a tela toda do celular, toque direto)", "💜 Me ajude…" e as abas 🌐 Navegador, 🖥 Tela, ✋ Mãos e 6DoF, 🔭 Lente, ✒️ S Pen, 🎮 Modo PC e ⚙ Avançado, com os textos, faixas, chaves e padrões do original. Estéreo, curva, mãos, ponteiro, 2 mãos, modo leve e modo câmera voltam ao padrão a cada abertura (antes o iOS salvava mãos, 2 mãos, leve e câmera). Novas chaves salvas: `swap`, `iy`, `ip`, `imupos`, `pinchsmooth`. Sair do VR (barra, Select) volta ao painel sem fechar o navegador nem a transmissão. Tela cheia sem Modo PC não liga sensores nem controles; com Modo PC liga cabeça e mãos, e os controles só se for reenviá-los ao PC. A lente é uma barra só (k2 = 1,6 × k1). Ajustes › Sala VR ficou igual ao `pageRoom` | ccc5a2c | `VrRoomActivity.buildStartPanel`, `enterVr`, `exitVr`, `loadPrefs`; `SettingsActivity.pageRoom` |
| Sala VR / StormSaber | A peça StormSaber da Home abre o jogo na telona: cena do jogo avulso, menus (título, opções, ajustar sabres, músicas, resultado), botões do canto "Visão", "Sabres" e "Menu" e o texto de baixo, com as medidas (`unit` = 900 px), cores e textos do original; o laser e a pinça clicam como toques. Os sabres vêm dos controles (com inversões e suavização da Sala) e dos dedos; a cabeça vai para as paredes (`setBody`). Sair da peça para o jogo e pausa o áudio; voltar continua. "StormSaber: cabeça fixa (ignorar o 3DoF)" (`saberfixed`) no painel: com o StormSaber na telona a vista olha para a frente. Título (`Title.png`) e fonte Gugi lidos dos assets do Android | 220ab90 | `StormSaberPane` (`showTitle`…`showResult`, `onTouchEvent`, `drawOverlay`, `onVisibilityChanged`); `VrRoomActivity` (`updateHubControllers`, `updateFingerControllers`, `tickExtras`); `VrRenderer` (`freezeHead`); `ExtrasUi` |
| StormSaber | Sem sabres e sem dedos, o aviso volta a ser "Ligue os controles (ESP32/celular) para jogar" (o iOS dizia "Ligue os dedos como sabres nas Opções") | 220ab90 | `StormSaberPane.onDraw` |
| StormSaber | Ponteiro do sabre nos menus em estéreo: o sabre aponta num plano a 2,2 m, cursor branco, gatilho do controle clica e segurar 1 s também clica (anel roxo; não no jogo). Em estéreo, tocar num olho clica no ponto do menu daquele olho. Vale na telona e no jogo avulso | 08332a8 | `StormSaberPane` (`updatePointer`, `findHit`, `drawOverlay`, `onTouchEvent`) |
| StormSaber | Jogo avulso igual ao `StormSaberActivity`: abre em estéreo com o mesmo painel da telona (antes eram menus próprios do iOS), controles mexem os sabres também nos menus, gatilho, "cabeça fixa", "Sair" no título, `Title.png` e fonte Gugi. Saíram o "Recentralizar a cabeça" e a linha de créditos do título, que não existem no original (os créditos do OpenSaberVR seguem em Licenças) | 08332a8 | `StormSaberActivity` (`tick`, `onCreate`, `onResume`); `StormSaberPane.showTitle` |
| Controles | Controle na tela igual ao `PadView`: botões valem pela posição atual de cada dedo (antes ficavam presos ao botão em que o dedo encostou), analógico com o raio do original (o iOS usava a metade), textos de cima ("Aponte com a borda de cima do celular"), degradê e cores. Modo edição com arrastar, Ativo/Desativado, Menor/Maior, analógico fixo/flutuante, Restaurar e Concluir. Ajustes do modo controle: "Editar botões e analógico" no lugar das chaves por botão do iOS. Salvo em `pad_<id>`/`pad_stick`, como no original | 83ce613 | `PadView.kt`, `ControllerActivity.buildEditBar`/`updateEditBar` |
| Controles / Mãos | Controle 6DoF com bolinhas: o celular-controle mostra o padrão de 14 bolinhas brancas (`DotPattern`, igual ao Android, então um iPhone e um Android se entendem) com o brilho no máximo; na Sala, a fonte "CONTROLE COM BOLINHAS" troca o MediaPipe pelo `DotDetector`, com mão, tamanho da tela, calibração a 40 cm e o status. A última leitura fica guardada ao sair do VR, como no original (é assim que a calibração funciona pelo painel) | a77c243 | `DotPattern.kt`, `DotDetector.kt`, `HandTracker.processDots`, `VrRoomActivity` (aba Mãos), `ControllerActivity.posMode`, `PadView.drawDots` |
| Mãos | Suavização da bolinha da pinça (padrão 50%: tau = 0,18 s × valor) | ccc5a2c | `VrRenderer.kt` (`pinchSmooth`, `ballS`) |
| Controles | Inverter esquerda/direita e cima/baixo do apontar dos controles; trocar mãos salvo em `swap` | ccc5a2c | `VrRoomActivity` (`hubInvYaw`, `hubInvPitch`, `swapBox`) |
| Sala VR | **Revertido**: segurar 0,6 s nos liga/desliga, telona a 2,5 m, margem "grudenta" na barra, bolas menores nas mãos (0433c8d). Eram regras novas, não do original | 6067b9b | — |

## 2. O que validamos
Conferido no aparelho. O resumo completo por fase está em `VALIDATION_SUMMARY.md`.

| Setor | Item | Resultado |
|---|---|---|
| — | Nada das mudanças acima foi testado no aparelho ainda | ⏳ |

## 3. O que mantemos
Conferido no código: igual ao original.

| Setor | Item | Referência no original |
|---|---|---|
| Cabeça | Sensor de rotação sem bússola (CoreMotion `.xArbitraryZVertical` ≈ `GAME_ROTATION_VECTOR`), lido a 100 Hz | `VrRenderer.startSensors` |
| Cabeça | Envio da rotação ao PC sem previsão (o driver prevê) | `VrRenderer.sampleHead` |
| Cabeça | Recentro: rumo pela frente do aparelho, só se \|fx\|+\|fy\| > 0,1; zera a origem da posição | `VrRenderer.updateHead` |
| Cabeça / 6DoF | Constantes da posição: velocidade ±3 m/s, idade até 0,11 s, 0,8 × atraso, alinhamento do rumo 8% com a cabeça < 0,6 rad/s, caixa x ±1,6 / frente −1,6..1,9 / altura ±0,9 m, ruído 0,08 m/s², vazamento 1,5/s, atraso médio 0,8/0,2 entre 3 e 250 ms | `VrRenderer.updateAr`, `onSensorChanged`, `updateHead` |
| Cabeça / 3DoF | Extras: inclinar = ir para o lado (perpendicular ao olhar, se \|olhar\| > 0,25); barômetro = agachar | `VrRenderer.updateHead` |
| Cabeça | Campo de visão padrão 90° (60–120) | `VrState.fovDeg` |
| Mãos | Pinça: liga < 0,40; solta acima de (mínimo + 0,15) limitado a 0,46–0,58; 1 quadro se abrindo rápido (> 0,4/s), senão 2; razão filtrada 0,7/0,3; "fechando" < 0,95 e caindo > 0,9/s | `HandTracker.process` |
| Mãos | Filtro One Euro dos pontos (2,2 / 28 / 1,0), velocidade 50% limitada a ±3 m/s, válida após 2 quadros | `HandTracker.process` |
| Mãos | Profundidade pela escala da mão (0,10–1,4 m), mão nova além de 0,8 m descartada, duplicatas (IoU > 0,30, sobreposição > 0,5, centros < 0,08), detecção minúscula descartada | `HandTracker.process` |
| Mãos | Esquerda/direita: continuidade (0,25 m) > rótulo corrigido por votos (±20, começa em 3) > posição na imagem | `HandTracker.contSlot`, `labelSlot` |
| Mãos | Mão some: segura 450 ms se fechada (pinça ou razão < 0,55), senão 200 ms | `HandTracker.process` |
| Mãos | Anatomia (HandPrior): aprende os ossos com a mão aberta, limita a dobra a 105° (polegar 85°). Código idêntico | `HandPrior.kt` |
| Mãos | Auto-ajuste: troca GPU/CPU se > 28 ms e volta se não ganhar 15%; meia resolução se > 26 ms | `HandTracker.autoTune` |
| Mãos | Uma mão por padrão; "2 Mãos" liga a segunda | `VrState.twoHands`, `wantHands` |
| Mãos / mira | Raio olho → meio da pinça; mira por braço (handAim 1) com ganho 2,2; máquina de estados livre/fechando/pinçado, zona morta (8 + 0,7 × tolerância) px, volta suave 0,8; filtro 1,2 / 3 / 1 com corte 2,2 − 1,4 × tolerância | `VrRoomActivity.handAimPoint`, `updateHandsAndTriggers` |
| Sala VR | Padrões e faixas: IPD 64 (50–80), distância entre imagens 0 (±20 mm), FOV 90 (60–120), lente k1 0–0,8 / k2 0–1, tolerância 50%, estabilizar clique 120 ms (0–400), órbita/giro da tela salvos | `VrRoomActivity.loadPrefs` |
| Sala VR | Telona 3,6 m a 3,0 m, centro 0,5 m acima dos olhos, curva com R = 1,25 × distância; barra, barra de mover e cantos com as mesmas proporções | `VrState` (`updateGeom`, `curveK`) |
| Sala VR | Barra: mesmos 20 botões, rótulos e ordem; compacta com 250 px por botão; "Fechar"/"Abrir tela" | `VrUi.layoutToolbar` |
| Sala VR | Teclado virtual: mesmas linhas, teclas, pesos e códigos (Esc, F1–F12, Tab, ç, Win/⌘, .com) | `VrUi.buildKeyboard` |
| Sala VR | Clicar olhando: 1,2 s e clique de 180 ms | `VrRoomActivity.updateDwell` |
| Sala VR | Gamepad: mira pelo analógico (0,55 × largura/s, zona morta 0,12, curva quadrática); D-pad muda largura (1,2–7,5 m) e distância (1,5–4,5 m) a 1,5/s | `VrState.moveAim`, `doFrame` |
| Sala VR | Lente: mesma fórmula do shader (1 + k1 r² + k2 r⁴, aspecto do olho, deslocamento das imagens), só com k > 0,005 | `VrRenderer` `LENS_FS`, `updateSepFrac` |
| Mãos / desenho | Previsão de desenho: idade = (chegada + processamento + câmera) × 0,8, até 0,14 s; suavização 1 − e^(−38·dt); some após 300 ms | `VrRenderer.updateHands` |

## 4. O que podemos ter alterado
Diferenças do original. **Decisão do usuário em 2026-12-05:** manter só as adaptações que o iOS exige ou que dão o
mesmo resultado; o resto volta ao original (o usuário seguiu a recomendação da auditoria).

### 4.1 Mantidas (divergências aprovadas)
| Setor | Diferença | Motivo |
|---|---|---|
| Cabeça / 6DoF | A suavização da posição usa constante de tempo (equivale a 50% por quadro de 60 Hz) | No iOS a leitura é a 100 Hz, não por quadro de tela; mesmo resultado (`HEAD_TRACKING.md` §6) |
| Cabeça / 6DoF | Sem quadro novo por > 0,15 s, a posição deixa de valer (pacote volta a 3DoF) | No iOS a câmera é compartilhada e pode parar de mandar quadros sem o ARKit "perder"; evita mandar ao PC posição velha como medida |
| Cabeça / modo câmera | Em 3DoF sem mãos a câmera é a `AVCameraSource` (sem ARKit); a sincronia vale com qualquer quadro recente (< 200 ms) | No iOS a câmera só tem um dono; o original sempre tinha o ARCore ligado |
| Mãos / desenho | A previsão de desenho das mãos roda a ~60 Hz (junto do envio ao PC), e não a cada quadro da tela | Arquitetura do iOS; a conta depende do tempo, não da taxa |
| Sala VR | Na VR, um botão no canto faz o Voltar (sai do VR para o painel); no painel, a seta no topo fecha a Sala. O menu "…" ficou só no Modo PC | O iPhone não tem botão Voltar |
| Sala VR | Aba "✒️ S Pen" do painel mostra "S Pen: não disponível no iOS"; Ajustes › Sala VR mostra "Apps: não disponível no iOS" | S Pen e o lançador de apps são do Android |
| Sala VR | Ajustes › Sala VR › StormSaber: "Músicas em Arquivos › No meu iPhone › StormVR › Playlists/." (no original, o caminho do Android) | Só o caminho muda: é onde o iOS guarda as músicas |
| Sala VR / StormSaber | Na telona, a imagem do StormSaber é desenhada na CPU a 30 quadros/s (o jogo anda a 60/s); no original, a view desenha a cada quadro do display virtual | Desenho em Core Graphics convertido para a telona; a conta do jogo não depende da taxa. Conferir no aparelho se fica fluido |
| StormSaber | O jogo avulso tem "Importar…" nas músicas (seletor do app Arquivos), que o original não tem | No Android as músicas são copiadas para a pasta do app; no iPhone o seletor é o jeito mais fácil (a pasta também aparece no app Arquivos). Pode sair se você preferir o original |
| Sala VR / StormSaber | Na telona não há "Importar…" nem o seletor de arquivos; a tela sem músicas mostra a pasta do iPhone | O original também não importa pela telona (só mostra a pasta) |
| Sala VR | O painel não tem "6DoF (câmera + ARCore)" | No original a caixa existe mas não é colocada em nenhuma aba; o 6DoF segue a escolha da tela inicial |
| Interface | ~~No Modo PC, "Previsão de rotação" é um seletor no menu "…"~~ | **Resolvido (2026-12-08)**: o menu "…" do Modo PC (IPD, campo de visão, lente, "Encerrar sessão") era invenção do iOS e só abria pelo `kind .pc`, que ficou sem uso na Fase 9; saiu junto. A previsão fica só no botão do original (aba Avançado) |
| Sala VR | A peça "Apps" da Home só mostra "não disponível no iOS" | O lançador do original abre apps Android; o iOS não deixa abrir outros apps dentro da Sala |
| Controles / Mãos | O `DotDetector` leva as manchas para a imagem em pé (rotação do quadro) antes da conta | No iOS a pose do quadro é a da câmera em pé; no Android a conta usa a imagem crua do sensor, que no headset deitado já está em pé (rotação 0). Com rotação 0 o resultado é o mesmo |
| Controles / Mãos | Limiares de branco do `DotDetector` convertidos para a faixa de vídeo (16..235) quando o quadro vem nela | O ARKit e a AVFoundation entregam faixa completa, como o original; a conversão só vale se algum aparelho entregar faixa de vídeo |
| Controles | Traços, cantos e margens do controle na tela em pontos do iOS (os pixels do original divididos por ~2,5); os tamanhos de botões e textos continuam proporcionais à largura, como lá | O Android desenha em pixels; em pontos o resultado fica parecido na tela |
| Controles | 6DoF do celular-controle: ARKit no lugar do ARCore. Os textos trocam "ARCore" por "ARKit" (como na tela inicial). A ponta do celular é o −X da câmera do ARKit (eixos em paisagem); no original é o +Y do `displayOrientedPose` com a tela em retrato. Não há o aviso de instalar o "Google Play Services para RA": sem ARKit aparece "6DoF indisponível: este aparelho não tem ARKit". A permissão de câmera negada mostra o texto do original na linha de status (o iOS não tem Toast) | O iPhone não tem ARCore; mesma conta e mesmo pacote |
| Sala VR / Moonlight | Com mais de um PC pareado, a peça Moonlight da telona pergunta "Em qual PC conectar?" (cartões com o nome e o IP de cada PC); o botão "App aberto na TV" dos Ajustes do Moonlight também pergunta o PC antes de listar os apps. Com um PC só, abre direto, como no original | O original (`TvApps.kt:135` e `MoonlightActivity.kt:101`) usa sempre o primeiro PC pareado da lista, sem avisar: no teste, a Sala tentava o PC de casa e dava erro sem dizer por quê. **Aprovado pelo usuário em 2026-12-08.** Não testado no aparelho |
| Mãos / SteamVR | A direção do controle enviada ao PC é a linha cabeça → ponto da pinça (meio das pontas do polegar e do indicador), como o laser das mãos na Sala. O pacote KBH1 e o driver não mudam | No original é pulso → base do dedo médio: ignora o indicador e a mira gira ao pinçar, o que fazia o clique cair fora do botão no SteamVR. **Aprovado pelo usuário em 2026-12-08.** Não testado no aparelho |
| Mãos / SteamVR | Clique firme: a direção enviada ao PC fica parada enquanto os dedos fecham (no máximo 0,3 s) e pelo tempo de "Estabilizar o clique" (painel da Sala, padrão 120 ms) depois de a pinça apertar ou soltar; uma falha de até 50 ms na pinça não solta o gatilho | No original o "Estabilizar o clique" só vale para a telona da Sala; no SteamVR a mira escorregava na hora da pinça e falhas curtas davam clique duplo. **Aprovado pelo usuário em 2026-12-08.** Não testado no aparelho |
| Mãos / rastreamento 6DoF | A tela inicial (6DoF) tem a chave "Rastrear as duas mãos" (salva); o "Abrir rastreamento 6DoF" usa ela | No original esse modo não tem painel e fica sempre com 1 mão, então o SteamVR nunca recebe a segunda. **Aprovado pelo usuário em 2026-12-08.** Não testado no aparelho |

### 4.2 Voltaram ao original (commit 279d574)
| Setor | Era | Agora |
|---|---|---|
| Cabeça / 6DoF | Salto > 0,25 m do ARKit ao voltar de uma perda era absorvido | O salto vale, como no Android. Se aparecerem pulos no teste, rediscutir com evidência |
| Cabeça | Taxa de envio da Sala aceitava 20–500 Hz | 50–120 Hz (`headHz = rateHz.coerceIn(50, 120)`) |
| Cabeça / modo câmera | FOV da câmera supunha o centro óptico no meio | Projeção com o centro óptico real (cx, cy), como a `getProjectionMatrix` do ARCore |
| Mãos / interface | "Escala das mãos" de 0,3 a 3 em Ajustes | "Tamanho da mão" de 80 a 130% (o valor guardado continua limitado a 0,3–3, como lá) |
| Sala VR | Largura, distância e curva da telona eram salvas; havia "Distância da tela" e "Largura da tela" no menu | Não são salvas (abrem em 3,6 m, 3,0 m, curva) e os dois controles saíram; mudam pelos cantos e pelo D-pad, como no original |
| Sala VR | Largura dos botões da barra estimada por número de letras | Medida com a fonte do desenho (`measureText`) |

### 4.3 Em aberto
| Setor | Diferença | Situação |
|---|---|---|
| Controles | ~~O "≡" do controle (fora do modo edição) ainda para a transmissão~~ | **Resolvido (2026-12-08)**: configuração do modo controle igual ao `buildConfig` (topo "▶ Iniciar transmissão"/"■ Parar transmissão", "Abrir controle"/"Voltar ao controle", "🎯 Recentrar", status e as abas Conexão, Botões, Gamepad, Eixos, 6DoF, S Pen); o ≡ e o "Concluir" voltam à configuração e a transmissão continua; a transmissão só para ao fechar o modo controle ou em "Parar". Saiu o botão "Recentralizar" por cima do controle, que não existe no original |
| Sala VR | ~~Com o PC na telona, a barra esconde Voltar e Início~~ | **Resolvido em dc240d7**: barra igual à do original |
| Sala VR | ~~A Sala entrava pela tela Moonlight; "Encerrar sessão" no menu~~ | **Resolvido em 88b51f0** (decisão do usuário: portar como o original) |
| Sala VR | ~~**Tela inicial da Sala no celular não portada.**~~ **Resolvido em ccc5a2c.** No original, abrir a Sala mostra "StormVR — Sala VR" com abas (navegador: URL e zoom; tela; mãos; PC; lente; S Pen; avançado) e os botões "ENTRAR NO MODO VR" e "TELA CHEIA (usar a tela toda do celular, toque direto)". O iOS entra direto na VR, e parte dessas opções está em Ajustes › Sala VR e no menu "…" | Achado em 2026-12-05. Recomendação: portar a tela com as mesmas abas, opções e textos (item novo da Fase 8) |
| Controles | ~~Ajustes › Controles tinha "Trocar direita ↔ esquerda" sem salvar~~ | **Resolvido (2026-12-08)**: a chave saiu (não existe nos Ajustes do original); a troca fica no `swap` da Sala |
| Gamepad | No Android, segurar X (apagar, com o teclado aberto) ou L1/R1 (rolar) pode repetir a ação pela repetição de tecla do sistema (`if (down)` sem `first`); o GameController do iOS não repete, então no iPhone cada toque faz a ação uma vez | Pergunta para o autor; sem mudança até confirmar |
| StormSaber | No original as paredes (`drawWall`) e os textos "ERROU"/"PAREDE" (`drawPopups`) não giram com a cabeça (não passam por `toCam`), enquanto os cubos, os sabres e os trilhos giram; ao virar a cabeça as paredes ficam paradas na tela. O iOS agora faz igual | Sugestão para o autor; o iOS segue o original |
| StormSaber | Jogo avulso: o aviso "Ligue os controles (ESP32/celular) para jogar" / "Arraste os dedos…" é desenhado na cena a 0,75 m abaixo do centro; no original é o texto `hud` preso embaixo da tela (mono) ou desenhado em cada olho (estéreo) | Adaptação de posição; mesmo texto e mesma condição |
| Streaming | O Android pede AV1 ao PC quando o decodificador do aparelho tem (`isAv1Supported`); o iOS pede só H.264 e HEVC: o decodificador AV1 do VideoToolbox existe só nos chips mais novos e não foi portado | Adaptação; o PC escolhe HEVC ou H.264 |
| Headset | ~~Ajustes › Headset tem lente e IPD~~ | **Resolvido (2026-12-08)**: Ajustes › Headset igual ao `pageHeadset` (posição do celular, porta UDP, "3DoF avançado"); lente e IPD ficam só na aba Lente da Sala |
| Moonlight | **Fase 9 (2026-12-08):** "Abrir rastreamento 6DoF" agora abre a Sala em `trackSession` (`VRRoomScreen(trackOnly:)` = a própria Sala, como no original: tela cheia, Modo PC ligado, telona começando no Moonlight pelo painel — primeiro PC pareado + app da TV —, Voltar fecha; ao sair do Moonlight vai para a Home da telona), sem IP não abre, e o status diz "PC: ip:porta · modo 6DoF", como no `MainActivity.toggle`. O seletor "Abrir em: Tela cheia / Modo PC" da tela Moonlight (invenção do iOS) saiu: os apps abrem em tela cheia, como no original. `VRRoomScreen(pcClient:)` e o `kind .pc`, que ficaram sem uso, saíram em 2026-12-08. O "Sala VR" saiu dali (a Sala abre pela tela inicial). O Modo PC abre só pelo "Abrir rastreamento 6DoF", com o painel Moonlight (primeiro PC pareado + app da TV), como no original | **Resolvido** |
| Mãos / desenho | ~~**Desenho da mão diferente do original**~~ **Resolvido (2026-12-07): desenho igual ao `drawHands`.** Era só visual. Android (`VrRenderer.kt` `jointR`, `drawBone`, `drawSphere`): ossos como cilindros afinando, raio por articulação (`jointR` × 0,88, de ~6 a 11 mm), ossos da palma 11,5 mm, articulações `jointR` × 1,06 sem as pontas 12/16/20, pontas verdes da pinça `jointR` × 1,25 (~10 mm), cores azul-gelo (0,55; 0,82; 1) e coral (1; 0,70; 0,62). iOS (`VRRenderer.swift`): ossos como linhas finas, todas as articulações com 8 mm (inclusive 12/16/20), pontas verdes com 11 mm, cores (0,35; 0,6; 1) e (1; 0,6; 0,25). A pinça é decidida pela razão polegar-indicador (`HandTracker`), não pelo tamanho das bolas | Achado e corrigido em 2026-12-07 |
| Sala VR / desenho | ~~**Cenário inventado.**~~ **Resolvido (2026-12-08): `drawRoom` e `ROOM_FS` portados, com o modo leve.** O original desenha uma sala de estar (`drawRoom`): piso de madeira e tapete, teto com luminárias, paredes ripadas, brilho atrás da tela, janela noturna, estante, rack da TV, caixas de som, sofá atrás e abajures, com o chão a −2 m e o teto a 3 m. O iOS desenha só uma grade de linhas no chão a −1,6 m e o contorno de uma caixa de 10 × 10 m | Achado em 2026-12-07, corrigido em 2026-12-08 |
| Sala VR / desenho | ~~**Lasers diferentes.**~~ **Cores e cabo resolvidos (2026-12-08).** Original (`drawLasers`): cores (0,2; 0,6; 1) e (1; 0,35; 0,2), branco ao apertar e "cabo" cinza de 18 cm atrás do laser do controle; o iOS tinha outras cores, verde ao apertar e sem cabo. O ponto no teclado tem o mesmo tamanho nos dois (0,6 × ds). O iOS só desenhava o laser com a mira ativa (filtro `active`, inventado em fc04fe6); o original calcula (`pick`) e desenha os dois sempre, saindo da cintura: **resolvido em 2026-12-08**. **Em aberto (pergunta ao autor):** o ponto sobre o teclado. O Android desloca 1 cm para a FRENTE do teclado (`+kr[1]`, para longe do usuário, atrás da superfície), o que com o teste de profundidade pode escondê-lo; o iOS desloca 1 cm para o lado do usuário (`− kbRot.columns.1`, mesma matriz). Fica como está até o autor dizer se o ponto aparece no Android | Achado em 2026-12-07; cores e cabo corrigidos em 2026-12-08 |
| Sala VR / desenho | ~~**Telona com outras cores.**~~ **Resolvido (2026-12-08).** Moldura (0,05; 0,05; 0,07) → `cFrame` (0,02; 0,02; 0,03); cantos e barra de mover lilás (0,62; 0,42; 1; 0,85) / (0,85; 0,7; 1) → `cHandle` (0,85; 0,85; 0,92; 0,55) / `cHandleHot` (0,3; 0,65; 1). O painel de diagnóstico aparecia com o Menu aberto mesmo sem mãos; no original só com mãos ligadas (`st.handsOn && ui.menuOpen`) | `VrRenderer.drawBrowserWindow` |
| Sala VR / desenho | ~~**Barra de ferramentas sem os estados do original.**~~ **Resolvido (2026-12-08).** O endereço era cortado com "..." e centralizado; no original fica inteiro à esquerda (mostra o fim se não couber), com "\|" ao digitar, em fundo escuro (14; 14; 20) ou roxo-escuro digitando (36; 22; 64). 6DoF e Mãos ficavam roxos ao ligar; no original ficam laranja (200; 130; 40) enquanto procuram. A alça do teclado não acendia com a mira (`kbBarHot`) | `VrUi.drawToolbar`, `drawKeyboard`; `VrRoomActivity.refreshUi` |

### 4.4 Teste da Sala 3D no iPhone (IPA 80b1416): sintoma × original
Comparação feita só pelo código (não há Android para testar lado a lado), em 2026-12-07.

| Sintoma no iPhone | O que o original faz | iOS | Conclusão |
|---|---|---|---|
| "Centrar" não traz a telona para a frente | `B_CENTER` só redefine o rumo da cabeça (`state.recenter`), e só se o celular não aponta para cima/baixo (`VrRenderer.kt:918`). A posição da telona arrastada pela barra (`scrAz`/`scrEl`) não muda e fica salva entre aberturas; só "zerar a tela" na aba Tela a reseta (`VrRoomActivity.kt:642`) | Igual (`HeadTrackingEngine.swift:277`; `scraz`/`screl` em `VRRoomView.swift`) | Comportamento do original. Pergunta para o autor |
| Pinça dispara ao fechar a mão ou com movimentos pequenos | Pinça pela razão polegar-indicador: liga < 0,40, solta 0,46–0,58, razão média 2D/3D (`HandTracker.kt:731-846`) | Igual (`HandCore.swift:210-297, 436-449`) | Comportamento do original. As "bolas grandes" são do desenho (ver 4.3), que não decide o clique |
| Mãos pioram dentro da sala; dedos médio/anelar confundem | Mesmo modelo (MediaPipe `hand_landmarker`), mesmos filtros e anatomia | Igual | Provável limite do MediaPipe com a mão de lado/fechada; sem Android, não dá para provar |
| Telona balança ao arrastar pela barra | `D_MOVE`: a telona segue o ângulo do raio um para um, sem suavização própria (`VrRoomActivity.kt:1876-1879`) | Igual (`VRRoomController.swift:483-486`) | Comportamento do original: o tremor da mira vira tremor da tela |

## 5. Esperando confirmação
Testes no aparelho que dependem do usuário.

| Item | Como testar |
|---|---|
| Modo câmera (Sala VR › Menu › Câmera) | Girar e andar: a telona deve ficar parada sobre o mundo real, sem escorregar |
| Previsão de rotação | Girar a cabeça com 30 ms (padrão) e com "desligada": comparar o atraso e a proporção do movimento |
| Mira com a mão (item 1 do `PHASE_8_CHECKLIST.md`) | Retestar com o comportamento original (0433c8d revertido) |
| Dedos na tela (Sala VR) | Tocar na metade esquerda/direita = clique; segurar e arrastar = mover a mira |
| StormSaber avulso | Abre em estéreo dentro do headset; com o controle, o cursor branco aparece nos menus; gatilho e segurar 1 s clicam; tocar num olho também clica; "Sair" fecha. Conferir se o menu cabe em cada olho no iPhone SE |
| StormSaber na telona | Home › StormSaber: menus aparecem e clicam com laser/pinça; Jogar com controle ou dedos (sabres se mexem, cubos cortam, música toca); "Menu" volta às músicas; Home pausa a música e voltar continua; testar "cabeça fixa" e se a imagem fica fluida |
| Tela inicial da Sala | Abrir a Sala: aparece o painel em pé. Mudar opções nas abas, ENTRAR NO MODO VR (vira de lado), sair pelo botão do canto ou pelo Sair da barra: volta ao painel com o navegador/PC como estavam. TELA CHEIA: página com toque direto |
| 6DoF ao perder e recuperar o rastreamento | Cobrir a câmera e descobrir: anotar se a imagem dá um pulo (o salto agora vale, como no original) |
| Telona | Abre sempre em 3,6 m a 3,0 m; aumentar puxando os cantos para ler melhor |
| Home da telona | Abrir a Sala pela tela inicial: aparece a Home. Mirar e clicar em Navegador e Moonlight; Home e Voltar retornam; sair e voltar ao Moonlight reconecta. Conferir se os emojis das peças aparecem |
| Moonlight na telona | Com "Perguntar o app" ligado: o seletor aparece com as imagens, rola arrastando e abre o app clicado. Desligado: abre o app da TV. "■ Encerrar sessão" fecha o app no PC e volta à Home. Sem PC pareado: aparece o aviso |

## 6. O que ficou com ressalvas

| Setor | Ressalva |
|---|---|
| Cabeça | O campo de visão padrão (90°) vem do original, mas pode não bater com as lentes do VR Box: isso também daria movimento desproporcional fora do modo câmera. Não é divergência; é calibração por aparelho |
| Sala VR | O navegador interno (WKWebView no lugar do WebView) só foi conferido por cima: botões e teclado sim, comportamento das páginas não |
| StormSaber | Em estéreo, o menu é desenhado em tamanho cheio em cada metade da tela, como no original. Num celular 16:9 (iPhone SE) a metade é mais estreita que o menu (1,05 × a altura), então as bordas do menu podem ficar cortadas; nos celulares Android mais compridos cabe. Conferir no aparelho |
| Sala VR / StormSaber | No original não está claro se o jogo na telona continua andando quando se sai do VR para o painel (o display virtual fica sem superfície). No iOS ele continua, com a música |
| Moonlight | ~~Ajustes › Moonlight tinha "Telona (Sala 3D) como toque"~~ **Resolvido (2026-12-08)**: a tela Moonlight tem "Telona (Sala 3D): mesmo modo nos DOIS controles / modo diferente em CADA controle" e o botão de cada controle, como o original |
| Controles | ~~"Posição" só alternava entre desligada e Bolinhas~~ **Resolvido (2026-12-08)**: a opção da câmera deste celular foi portada com o ARKit ("ARKit (câmera deste celular)"); `pos_mode = 1` salvo volta a valer |
| Controles | Na aba 6DoF do modo controle, "Posição frente/esquerda/cima ←", "Inverter" e "Escala da posição" são salvos com as mesmas chaves do original (`p6s`, `p6i`, `p6scale`), mas só valem para o ARCore, que ainda não foi portado |
| Controles | Modo controle: "Botões de volume (mapeáveis)" mostra o aviso da LIMITATIONS L-07 no lugar dos dois botões; a aba S Pen diz que a S Pen não existe no iPhone; "Mapear gamepad" abre a tela Gamepad do iOS (o remapeamento fica com Ajustes › Geral › Controle de Jogo); os avisos que no Android saem em Toast aparecem num texto abaixo do status |
| Controles | Bolinhas: o texto do original diz "5 bolinhas coloridas", mas o padrão tem 14 bolinhas brancas. O texto foi copiado igual ao original; vale você corrigir lá e aqui juntos |
| StormSaber | O jogo avulso ficou igual ao original em 08332a8 (estéreo, ponteiro, cabeça fixa, título e fonte). A auditoria completa do StormSaber (regras do jogo, áudio, mapas) continua na Fase 10 |
