# StormVR iOS — Registro do port

Documento único sobre o que o port para iOS fez em relação ao app Android original (`Source/android`).
Regra do projeto: **portar, não inventar.** Toda diferença do original aparece aqui, com o motivo, e só entra com o
"de acordo" do usuário.

A auditoria é feita **setor por setor**, comparando o código do iOS com o do Android:

| Setor | Auditoria | Data |
|---|---|---|
| Cabeça (rotação, previsão, recentro, 6DoF, extras do 3DoF, modo câmera) | ✅ feita | 2026-12-05 |
| Mãos (mira, pinça, cursor) | ⏳ próxima | — |
| Sala VR (telona, barra, cliques, teclado, navegador, óptica) | ⏳ | — |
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
| StormSaber | A "cabeça fixa" do original (`VrState.freezeHead`) ainda não foi conferida no iOS (fica para a auditoria do StormSaber) |
