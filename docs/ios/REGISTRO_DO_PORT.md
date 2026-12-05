# StormVR iOS — Registro do port

Documento único sobre o que o port para iOS fez em relação ao app Android original (`Source/android`).
Regra do projeto: **portar, não inventar.** Toda diferença do original aparece aqui, com o motivo, e só entra com o
"de acordo" do usuário.

A auditoria é feita **setor por setor**, comparando o código do iOS com o do Android:

| Setor | Auditoria | Data |
|---|---|---|
| Cabeça (rotação, previsão, recentro, 6DoF, extras do 3DoF, modo câmera) | ✅ feita | 2026-12-05 |
| Mãos (rastreador, pinça, filtros, anatomia, mira, previsão) | ✅ feita | 2026-12-05 |
| Sala VR (telona, barra, cliques, teclado, óptica, gamepad, dedos na tela) | ✅ feita (navegador interno só por cima) | 2026-12-05 |
| StormSaber | ⏳ Fase 10 | — |
| Controles (ESP32, celular-controle, gamepad, BtForward) | ⏳ Fase 10 | — |
| Streaming e PC (Moonlight/Apollo, pareamento, SteamVR) | ⏳ Fase 10 | — |

Daqui em diante, **cada commit que muda comportamento atualiza este registro.**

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
Diferenças conhecidas do original. Cada uma precisa de "manter" ou "voltar" do usuário.

| Setor | Diferença | Motivo | Situação |
|---|---|---|---|
| Cabeça / 6DoF | A suavização da posição usa constante de tempo (equivale a 50% por quadro de 60 Hz) | No iOS a leitura é a 100 Hz, não por quadro de tela | Documentada em `HEAD_TRACKING.md` §6 (Fase 4). Aguardando confirmação |
| Cabeça / 6DoF | Salto > 0,25 m do ARKit ao voltar de uma perda é absorvido (não vira pulo) | Relocalização do ARKit; o comentário no código diz "não existe no Android" | Aguardando confirmação |
| Cabeça / 6DoF | Sem quadro novo por > 0,15 s, a posição deixa de valer (pacote volta a 3DoF) | Equivalente ao ARCore sair de TRACKING | Aguardando confirmação |
| Cabeça | Taxa de envio da Sala VR: o original limita entre 50 e 120 Hz; o iOS aceita de 20 a 500 Hz (padrão 120 nos dois) | Faltou o limite da Sala | Corrigir para 50–120? |
| Cabeça / modo câmera | Em 3DoF sem mãos a câmera é a `AVCameraSource` (sem ARKit); a sincronia vale com qualquer quadro recente (< 200 ms) | No iOS a câmera só tem um dono; o original sempre tinha o ARCore ligado | Adaptação. Aguardando confirmação |
| Cabeça / modo câmera | O FOV da câmera supõe o centro óptico no meio da imagem (o original usa a projeção completa do ARCore) | Simplificação | Aguardando confirmação |
| Mãos / desenho | A previsão de desenho das mãos roda a ~60 Hz (junto do envio ao PC), e não a cada quadro da tela | Arquitetura do iOS (sessão de rastreamento separada do desenho). A suavização depende do tempo, não da taxa | Aguardando confirmação |
| Mãos / interface | "Escala das mãos" em Ajustes vai de 0,3 a 3 (o original mostra 80–130% no menu da Sala; guarda 0,3–3) | Faixa da tela de Ajustes | Voltar para 80–130%? |
| Sala VR | Com "dedos na tela" ligado, o menu abre pelo botão "…" no canto; desligado, um toque abre o menu | O original não abre menu pelo toque: os ajustes ficam fora da VR (botão Voltar). O iPhone não tem botão Voltar | Aguardando confirmação |
| Sala VR | O iOS salva largura, distância e curva da telona ("ios.width", "ios.dist", "ios.curved") e tem o controle "Distância da tela" no menu | Adição do iOS: o original não salva esses três e só muda distância/largura pelo D-pad | Manter ou voltar? |
| Sala VR | Com o PC na telona, a barra compacta esconde Voltar e Início (fica Home, Teclado, Menu); o original sempre mostra os botões do navegador | Ligado à tela inicial da telona (TvHome), que ainda não foi portada | Rever junto com o TvHome |
| Sala VR | Largura dos botões da barra estimada em 16,5 px por letra (o original mede o texto) | Sem CoreText nesse módulo | Diferença visual pequena. Aguardando confirmação |
| Interface | "Previsão de rotação" é um seletor no menu da Sala (no original é um botão que gira entre as opções) | Padrão de menu do iOS | Aguardando confirmação |

## 5. Esperando confirmação
Testes no aparelho que dependem do usuário.

| Item | Como testar |
|---|---|
| Modo câmera (Sala VR › Menu › Câmera) | Girar e andar: a telona deve ficar parada sobre o mundo real, sem escorregar |
| Previsão de rotação | Girar a cabeça com 30 ms (padrão) e com "desligada": comparar o atraso e a proporção do movimento |
| Mira com a mão (item 1 do `PHASE_8_CHECKLIST.md`) | Retestar com o comportamento original (0433c8d revertido) |

## 6. O que ficou com ressalvas

| Setor | Ressalva |
|---|---|
| Cabeça | O campo de visão padrão (90°) vem do original, mas pode não bater com as lentes do VR Box: isso também daria movimento desproporcional fora do modo câmera. Não é divergência; é calibração por aparelho |
| Sala VR | O navegador interno (WKWebView no lugar do WebView) só foi conferido por cima: botões e teclado sim, comportamento das páginas não |
| Sala VR | Ainda não portados (já listados no `PHASE_8_CHECKLIST.md`): tela inicial da telona sem PC (TvHome) e StormSaber dentro da telona |
| Mãos → PC | O pacote das mãos enviado ao SteamVR (KBH1, `PcLink.handLoop`) não foi auditado neste setor: fica para a auditoria de Streaming e PC |
| Controles | "Controle com bolinhas" (fonte do 6DoF das mãos = `DotDetector`) existe no original e não foi portado (já listado em "Ainda não portado" no `PHASE_8_CHECKLIST.md`) |
| StormSaber | A "cabeça fixa" do original (`VrState.freezeHead`) ainda não foi conferida no iOS (fica para a auditoria do StormSaber) |
