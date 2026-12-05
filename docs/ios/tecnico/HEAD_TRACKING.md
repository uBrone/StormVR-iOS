# StormVR iOS — Rastreamento da cabeça (Fase 4)

Estado: **IMPLEMENTED** (commit da Fase 4). BUILD_VERIFIED só após o CI; DEVICE_VERIFIED só após o roteiro
`PHASE_4_DEVICE_TEST.md` no iPhone. Nada aqui foi validado fisicamente ainda.

Referências do original (somente leitura, não alterados):
`Source/android/app/src/main/java/com/stormvr/app/HeadTracker.kt`, `PoseSender.kt`, `PoseService.kt`, `Prefs.kt`,
`vrroom/VrRenderer.kt`, `vrroom/PcLink.kt`, `vrroom/VrState.kt`; `Source/pc_driver/driver/driver.cpp` (1790–1900),
`Source/pc_driver/common/protocol.h`, `common.h`.

## 1. Como o Android faz (auditoria)

### 1.1 3DoF — "Rastreamento SteamVR" (PoseService + PoseSender + HeadTracker)
- Sensor `TYPE_GAME_ROTATION_VECTOR` (giroscópio + acelerômetro, **sem magnetômetro**, rumo arbitrário, z para cima),
  `SENSOR_DELAY_FASTEST` (HeadTracker.kt:22, 43).
- `R = getRotationMatrixFromVector` = aparelho → mundo (HeadTracker.kt:58).
- `A = M·R` com M = mundo (z cima) → SteamVR: `x_v = x_w, y_v = z_w, z_v = −y_w`.
- `B = A·C` troca colunas conforme o lado do topo do celular no headset (`Prefs.orientation`: 1 = topo à esquerda,
  2 = topo à direita, padrão 2; sem modo automático, Prefs.kt:17-19).
- `matrixToQuat` (Shepperd), saída w, x, y, z (HeadTracker.kt:82).
- Sem recentro no app: o driver recentra (yaw0) em sessão nova ou quando `recenterCount` muda. Taxa `Prefs.rate`
  (padrão 120 Hz, limitada a 20..500). `flags` 0 (ou 2 com extras de barômetro/inclinação, opcionais), `trackingMode` 0.

### 1.2 6DoF — Sala VR "só rastreamento" (VrRenderer + PcLink)
- **A rotação continua vindo do giroscópio**, numa thread própria "HeadSampler" a `headHz` (padrão 100), **sem
  previsão** — comentário do original: "o driver prevê e suaviza" (VrRenderer.kt:152-166).
- Recentro no app: `heading0 = atan2(imuFx, imuFy)` com `imuFx = −rotMap[2]`, `imuFy = −rotMap[6]` (frente da câmera
  traseira no plano horizontal), só se `|imuFx|+|imuFy| > 0,1`; `headRecenterCount++` (VrRenderer.kt:913-919).
  `VrState.recenter` começa verdadeiro (a primeira amostra define a frente).
- Posição pelo ARCore: `raw = (t0, −t2, t1)` (VrRenderer.kt:374). Alinhamento de rumo AR↔giroscópio `yawOff`, só com
  `angSpeed < 0,6 rad/s`, acompanhando 8% por quadro (VrRenderer.kt:384).
- Velocidade por diferença (média 50%, ±3 m/s) reforçada pelo acelerômetro linear (`imuPos`, vazamento 1,5/s,
  limiar 0,08 m/s²); atraso da câmera em EMA (padrão 45 ms).
- Saída: `idade = (agora − chegada) + 0,8·atraso`, limitada a 0..0,11 s (VrRenderer.kt:938); `alvo = raw + v·idade`;
  `posS += (alvo − posS)·0,5` por quadro; giro `heading0 − yawOff`; caixa x ±1,6, frente −1,6..1,9, altura ±0,9 m;
  SteamVR = `(x, z, −y)` da cena.
- Pacote (PcLink.kt:96-104): `flags = POS` e `trackingMode = 1` só com `posOk` (ARCore em TRACKING); senão sai como
  3DoF (flags 0) com a mesma rotação. `timeUs` = instante da amostra da cabeça.

### 1.3 O que o driver faz com o pacote (driver.cpp 1797-1900)
- Normaliza o quaternion e ignora norma fora de 0,5..1,5 (1804).
- `six = trackingMode == 1 && (flags & POS)`; posição só usada se `track_mode == 1` (config do driver).
- Sessão nova: `yaw0 = six ? 0 : YawOf(q)`; `recenterCount` mudou: zera buffers e, em 3DoF, `yaw0 = YawOf(q)` (1819-1821).
- Buffer de jitter por `timeUs`, filtro One Euro (`head_smooth` 35%) e **previsão `head_predict_ms` 20 ms** (máx. 80).
- `head_hold` 5 s: a última pose continua válida depois que os pacotes param.
- O protocolo **não tem** bandeira de "pose inválida": a única forma de não afirmar posição é mandar flags 0.

## 2. Referenciais
| Referencial | Eixos |
|---|---|
| Aparelho (iOS = Android) | x borda direita em retrato, y topo, z saindo da tela (para os olhos) |
| Mundo do sensor (CoreMotion `.xArbitraryZVertical` ≈ GAME_ROTATION_VECTOR) | z cima, x/y horizontais, rumo arbitrário |
| ARKit `worldAlignment = .gravity` (= ARCore) | y cima, −z frente inicial |
| "raw" do AR (Sala VR) | z cima, y frente: `(x, −z, y)` do ARKit |
| SteamVR / KbtHeadPacket | x direita, y cima, −z frente |

**Convenção do quaternion do CoreMotion.** O app trata `attitude.quaternion` como aparelho → mundo (Hamilton), a mesma
convenção do `getRotationMatrixFromVector`. Em vez de ajustar sinais à mão, a convenção é **conferida em tempo de
execução** pela gravidade (`CMDeviceMotion.gravity`, no referencial do aparelho): prevê-se a gravidade pelas duas leituras
possíveis (R e Rᵀ) e, com o aparelho inclinado o suficiente para distinguir (> 20°), 20 votos decidem. Se a leitura
inversa vencer, a matriz é transposta e o app recentra de novo. O veredito aparece na tela e no relatório
("convenção do quaternion"). Deitado de tela para cima as duas leituras coincidem e nenhuma amostra vota.

## 3. Orientação (3DoF e 6DoF)
`HeadFrames.headRotation = M · Rz(heading0) · R · C` (StormTracking/Head/HeadMath.swift):
- C (cabeça no aparelho): topo à direita → direita = +y, cima = −x, trás = +z; topo à esquerda → direita = −y, cima = +x.
  É a troca de colunas do HeadTracker.kt.
- `Rz(heading0)` é o recentro da Sala VR. Diferença do 3DoF Android: lá o recentro é só do driver; aqui o app recentra
  nos dois modos (como a Sala VR) e manda `recenterCount`, então o driver também zera os buffers. Com `yaw0` do driver
  calculado sobre uma pose já recentrada, o resultado é o mesmo.
- Sem previsão de rotação no app (o driver prevê 20 ms; prever aqui também seria previsão dupla).

## 4. Envio
- CoreMotion a 100 Hz (máximo prático do `CMDeviceMotion`; a taxa real é medida e mostrada), fila própria.
- Cada amostra válida vira um pacote (limitado por `Prefs.rate`, 120 Hz). Amostras atrasadas > 50 ms são descartadas;
  não há fila de poses (a última vence). Nada roda na thread principal.
- Validação: NaN/∞ e norma fora de 0,5..1,5 rejeitados e contados; quaternion normalizado; `timeUs` = instante da
  amostra (mesma base CLOCK_UPTIME_RAW), forçado estritamente crescente (correções contadas).
- Só o socket da cabeça (UDP 5556) é aberto, como o PoseService. Pacote `KbtHeadPacket` STH1 de 60 B, little-endian,
  pelo `PCLink` da Fase 3 (sessão nova a cada início, seq por sessão). Antes de o socket ficar pronto, nada é enviado
  (contado como "sem socket pronto").
- Segundo plano: o iOS não permite rastreamento contínuo em segundo plano como o serviço foreground do Android; ao sair
  do app, sensores, câmera e socket são encerrados. O driver segura a última pose por `head_hold` (5 s) e depois a
  considera perdida.

## 5. Posição 6DoF (ARKit)
`ARWorldTrackingConfiguration`, câmera traseira, sem LiDAR (iPhone SE 2020), `worldAlignment = .gravity`, sem planos,
formato de vídeo mais leve com 60 qps. Porte do pipeline da Sala VR (`PositionTracker.swift`), mesmas constantes.

| Situação | Comportamento |
|---|---|
| Inicializando, pouca luz/textura, movimento excessivo, relocalizando | ARKit "limitado" → pacote **3DoF** (flags 0), tela mostra "FALLBACK 3DoF" e o motivo |
| Sem quadro novo por > 150 ms | idem (posição não é mais "medida") |
| Interrupção (câmera tomada) | `sessionWasInterrupted`; relocalização tentada (`sessionShouldAttemptRelocalization = true`) |
| Volta com salto > 25 cm | salto absorvido (a pose continua de onde estava), contado em "relocalizações absorvidas" |
| Falha do ARKit / sem permissão da câmera | mensagem e fallback; nunca posição inventada |

No SteamVR, o fallback faz a cabeça ir para a origem (o driver ignora a posição em pacotes sem `POS`) e voltar quando a
posição retorna: um pulo visível, igual ao Android. Confirmado no aparelho (S5); o usuário decidiu manter assim
(`PHASE_4_DEVICE_RESULTS.md`, L-25).

## 6. Diferenças em relação ao Android (todas documentadas)
1. Suavização da posição por constante de tempo (`1 − 0,5^(dt·60)`), equivalente aos 50% por quadro de 60 Hz do Android,
   porque aqui a posição é amostrada a 100 Hz junto com a rotação.
2. Salto de relocalização absorvido (não existe no Android; o ARCore não relocaliza da mesma forma).
3. Recentro no app também em 3DoF (ver §3).
4. Sem extras de barômetro/inclinação (`flags` 2) nesta fase — opcionais no Android, ficam para a Fase 8.
5. Sem serviço em segundo plano (limitação do iOS, LIMITATIONS.md L-05).
6. Posição enviada a 100 Hz com a rotação (no Android a posição sai no ritmo da tela e a rotação a headHz).

## 7. Renderizador estéreo de diagnóstico
`StormRender/StereoDiagnosticsRenderer.swift`: Metal, shaders compilados em tempo de execução, dois olhos lado a lado,
IPD 0,063 m, altura 1,65 m (padrões do driver), FOV 80°. Desenha a **mesma pose enviada ao PC**. Cena: grade no chão
(0,5 m), eixos (vermelho +x, verde +y, azul frente), cubos a 2 m: **azul à frente, vermelho à direita, amarelo à
esquerda, magenta atrás, verde alto acima da frente**. Sem lentes, timewarp, vídeo ou streaming (Fase 7).

## 8. Arquitetura de câmera para a Fase 5
- `CameraOwnership`: um único dono da câmera (ARKit no 6DoF; na Fase 5, `AVCaptureSession` para as mãos em 3DoF).
- `CameraFrame`: `CVPixelBuffer` do próprio ARKit (sem cópia), `timestamp` na mesma base do protocolo, intrínsecos,
  resolução, câmera → mundo (só em rastreamento normal) e orientação EXIF para cada lado do headset.
- `CameraFrameHub`: entrega só a consumidores livres (sem fila; o MediaPipe ocupado perde quadros, como o
  `HandTracker` do Android), não retém consumidores nem quadros; o quadro nem é montado sem consumidor.
- Mãos em 3DoF sem ARKit (Fase 5): `AVCaptureSession` traseira como outra fonte de `CameraFrame` (sem `cameraToWorld`),
  orientação da cabeça pelo `HeadTrackingEngine.reference` (heading0/recenterCount), como o Android usa o giroscópio
  quando não há ARCore. Nenhuma inferência do MediaPipe foi adicionada nesta fase.

## 9. Métricas (medidas no aparelho, sem metas inventadas)
Taxa do sensor, do ARKit e de envio; latência **local** (amostra do sensor → pacote entregue ao socket, média e máximo
de 2 s); amostras rejeitadas/atrasadas; erros de envio; CPU do processo (kernel, % de um núcleo); memória
(`phys_footprint`); estado térmico. **Não há medição de latência ponta a ponta** (exigiria câmera de alta velocidade ou
fotodiodo apontado para a tela do PC); nenhuma afirmação é feita sobre ela.
