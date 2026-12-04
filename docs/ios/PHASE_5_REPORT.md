# Fase 5 — Rastreamento real das mãos: relatório

Data: 2026-12-04. Autorizada pelo usuário. Estado: **IMPLEMENTADA e BUILD_VERIFIED; validação física PENDENTE**
(roteiro curto no §6). Nada desta fase está marcado como validado no aparelho. Detalhes técnicos: `HAND_TRACKING.md` §8.

## 1. Implementado
- **Núcleo portado 1:1** (`StormTracking/Hands/HandCore.swift`): profundidade pela escala, retroprojeção, pose
  olho→cena, razão da pinça, descarte de fantasmas (minúsculos, duplicados, mão nova além de 0,8 m), lateralidade
  (continuidade > rótulo corrigido por votos > posição), HandPrior, One Euro, velocidade, histerese da pinça,
  "fechando", retenção de 200/450 ms, previsão + suavização (`updateHands`) e pacote KBH1 relativo à cabeça.
- **Rastreador** (`HandTracker.swift`): MediaPipe HandLandmarker `.video` com o modelo embutido, 1 ou 2 mãos, GPU com
  volta para a CPU, auto-ajuste (delegate e meia resolução), teto de qps, thread própria, fila de um slot (sempre o
  quadro mais recente).
- **Câmera**: 6DoF usa os mesmos quadros do ARKit (sem segunda captura); 3DoF usa a AVFoundation (`AVCameraSource`).
  A imagem é copiada e reduzida na entrega (o buffer da câmera não fica retido) e convertida para BGRA em pé.
- **Mesmo referencial e recentro da cabeça**: pose do ARKit no instante do quadro (com o deslocamento de relocalização
  da cabeça) ou giroscópio; cabeça e mãos juntas no mesmo `PCLink` (5556 e 5557).
- **Segundo plano**: a sessão inteira (sensores, ARKit/AVFoundation, rastreador, sockets) é encerrada.
- **Tela**: opções (mãos, 2 mãos, qps 15–60, tamanho da mão 80–130%), desenho dos 21 pontos, qps, ms por quadro,
  atraso da câmera, delegate, socket 5557; tudo no relatório copiado.
- **Melhorias da Fase 4**: aviso de lado errado do celular pela gravidade; yaw/pitch/roll (e mãos) no registro a cada
  30 s; formato e luz do ARKit mantidos no relatório depois de Parar.

## 2. Diferenças em relação ao Android
- Imagem de inferência 640×360 (ARKit 1280×720 reduzido; o Android pede ~640×480) — L-26.
- Mãos no 3DoF pela AVFoundation: não existe no fonte publicado (equivalente só no binário v0.4, V04-01) — extra.
- Intrínsecos estimados pelo campo de visão quando a câmera do 3DoF não os entrega — L-27.
- "Mãos ligadas" e "2 mãos" ficam salvos no aparelho (no Android valem só na sessão); padrão continua 1 mão.
- A previsão das mãos roda no laço de envio (~100 Hz), não no de render (não há Sala VR ainda).
- Não portados nesta fase: cursor/arrastar/zoom, toque no teclado e mãos em 3D (Sala VR, Fase 7); controle de
  pontos (F-HT-09) e calibração por ele.

## 3. Testes e CI
- CI **47381394678** (a09a32e): 162 testes, 0 falhas; falhou a compilação Release do app (aspas dentro de um texto
  Swift em `DiagnosticsView`; os testes não compilam as telas). Corrigido, junto com dois tipos no desenho das mãos.
- CI **47382143758** (**39e2c42**): **sucesso**. **162 testes, 0 falhas, 1 pulado** (Keychain, P3-5). Os 141 anteriores
  continuam passando; 21 novos em `HandTrackingTests.swift` (matemática, processador, saída/pacote, pose 3DoF/ARKit,
  aviso de lado, conversão de imagem, MediaPipe real em CPU numa imagem preta).
- Esperados montados no próprio teste (projeção pinhole e geometria à mão), não pelas funções testadas. O MediaPipe
  real só prova o caminho completo; detecção de mãos de verdade exige o aparelho.
- Local: `check_project.py` OK; **433/433 originais idênticos**; testes dos scripts OK.

## 4. IPA
`artifacts/phase5-ci-47382143758/StormVR-39e2c422df4d-unsigned-ipa/StormVR-39e2c422df4d-unsigned.ipa`, app 0.1.0
(**12**), 25 595 609 B, SHA-256 `e34ef2810f0b804fcc75fda0b43a9705e5806114a71379fe1b43585cbac28c9c`; `verify_ipa.py` OK.

## 5. Pendências e limitações
| # | Pendência |
|---|---|
| P5-1 | Roteiro físico curto (§6) |
| P5-2 | Profundidade com régua (25–60 cm) e calibração do tamanho da mão |
| P5-3 | Desempenho com cabeça 6DoF + 2 mãos no iPhone SE (qps, CPU, temperatura em sessão longa) |
| P5-4 | ✅ **Validada** (build 15, iPhone SE 2, 3DoF): MediaPipe na GPU, 59/60 qps, 9 ms por quadro, 0 erros. Fora do cenário testado: GPU com 6DoF + 2 mãos (P5-3) |
| P5-5 | Cursor, arrastar, zoom, teclado e mãos em 3D (Fase 7); controle de pontos (F-HT-09) |
| P5-6 | Mão e trigger dentro do SteamVR (VR View) |
| P5-7 | Rotação do controle "na direção errada" (relato do usuário). O driver original gira o controle só por yaw/pitch da direção pulso → base do médio, sem roll (`driver.cpp` ~2119): com os dedos para cima o controle aponta para cima. Comparar com o Android antes de mudar algo |
| P5-8 | "Flicadas" do controle (relato do usuário). Causa não investigada: ruído do MediaPipe, troca de lado ou a imagem menor (L-26); o driver suaviza só a posição (`hands_smooth`), não a direção |

**Resultado físico parcial (2026-12-04, build 12):** no SteamVR o controle segue a mão (o driver representa cada mão
como um controle, como no Android). Rotação e estabilidade ficaram como P5-7 e P5-8, para tratar com o autor original
depois do Pull Request (decisão do usuário: priorizar as fases).

| P5-9 | Pinça às vezes liga/solta num único quadro ao abrir e fechar a mão (razão 0,25 → 0,72 em 16 ms, build 15). Comparar com o Android antes de mexer na histerese |

**Resultado físico (2026-12-04, build 15, commit 3570621, iPhone SE 2 / iOS 18.6.2, 3DoF):** imagem do MediaPipe em pé
(360×640, girada 90° pela gravidade; antes vinha deitada), 2 mãos detectadas com esquerda/direita corretas (confirmado pelo
usuário), 59/60 qps, 9 ms por quadro (GPU), 0 erros, KBH1 a 50 pacotes/s sem erros; pinças feitas de propósito ligaram e
soltaram. Usuário: "bem melhor que o anterior". **Fase 5 encerrada com ressalvas pelo usuário.** Não testados: 6DoF + mãos,
profundidade com régua, segundo plano (P5-2, P5-3).

Pendências P3-1..P3-6 e P4-1..P4-6 continuam abertas (`VALIDATION_SUMMARY.md`).

## 6. Roteiro físico curto
IPA acima pelo Sideloadly; SteamVR aberto no PC. Tela **Rastreamento**, ligar **Mãos pela câmera** (e **2 mãos**).
1. **3DoF + mãos**: Iniciar, mostrar uma mão à câmera traseira a ~40 cm → a seção Mãos desenha os pontos; "esquerda" /
   "direita" corretos; qps e ms por quadro aparecem.
2. **Pinça**: juntar polegar e indicador → "PINÇA"; abrir → "aberta".
3. **2 mãos**: as duas ao mesmo tempo → azul = esquerda, laranja = direita.
4. **6DoF + mãos**: repetir 1–3 no 6DoF (a câmera é a do ARKit; a posição da cabeça continua funcionando).
5. **SteamVR**: com o celular no headset, ver a mão no SteamVR e a pinça virar trigger.
6. **Segundo plano**: ir para a tela inicial e voltar → sessão encerrada ("app em segundo plano").
Copiar o relatório ao fim de cada item e colar aqui.

Arquivos originais (Android, driver, firmware, protocolo): nenhum alterado (433/433 conferidos por SHA-256).
