# StormVR — Rastreamento das mãos (análise aprofundada e plano iOS)

> Prioridade máxima do porte. Tudo foi extraído de `Source/android/app/src/main/java/com/stormvr/app/vrroom/`
> (abreviado `vrroom/`), salvo indicação em contrário. Números de linha referem-se ao estado auditado em 2026-12-03.

## 1. Resumo executivo

- O original usa **um único caminho de câmera**: a câmera do **ARCore**, sem Camera2/CameraX para mãos. Quando o ARCore falha, mãos, 6DoF e passthrough são **desligados** e o app volta a usar só a rotação (`VrRoomActivity.startAr`, `VrRoomActivity.kt:986-1033`, em especial 1027-1033). **Não existe modo "NoARCore" para mãos no código publicado.** *(O APK da release v0.4 "SEM ARcore" tem classes de mãos sem ARCore (`HandCameras`, `SimpleHand`, `HandStabilizer`) cujo fonte não foi publicado; ver `AUDIT.md` §19 e V04-01 em `FEATURE_PARITY.md`.)*
- A inferência usa o MediaPipe `HandLandmarker` (tasks-vision 0.10.14) em `RunningMode.VIDEO`, com o modelo `hand_landmarker.task` float16 v1, baixado em tempo de execução (`HandTracker.kt:82-84, 333-372`).
- O 3D não vem de sensor de profundidade (`DepthMode.DISABLED`). A distância é **estimada pela escala**: tamanho da mão em pixels comparado com os world landmarks em metros, usando os intrínsecos da câmera.
- O resultado são 21 pontos 3D por mão, em metros, na cena (X direita, Y frente, Z cima). Eles alimentam a renderização das mãos, o cursor/laser, a pinça (clique), a digitação por toque no teclado virtual e o envio ao driver (pacote `KbtHandPacket` de 92 B na porta 5557: palma, direção e pinça, **sem esqueleto**).
- **Viabilidade no iOS: alta.** O ARKit oferece o equivalente direto: imagem da câmera (`ARFrame.capturedImage`), intrínsecos (`ARCamera.intrinsics`), pose 6DoF e timestamp. O MediaPipe Tasks Vision tem SDK oficial para iOS (Swift Package Manager, iOS 15+, delegate GPU via Metal, modos `.image`, `.video` e `.liveStream`, consultado em 2026-12-03). O mesmo arquivo `.task` funciona nas duas plataformas.

## 2. Pipeline original passo a passo

### 2.1 Sessão e câmera (`VrRoomActivity.kt`, `VrRenderer.kt`)

| Etapa | Detalhe | Evidência |
|---|---|---|
| Sessão ARCore | `updateMode = LATEST_CAMERA_IMAGE`; planos, luz, depth, instant placement e cloud anchors desligados | `startAr` 1000-1009 |
| Foco | `AUTO` com mãos ou passthrough ligados, senão `FIXED` | `applyFocus` 1037-1050 |
| Config de câmera | tenta `TARGET_FPS_60` e depois `TARGET_FPS_30`, `DepthSensorUsage.DO_NOT_USE`; imagem de CPU mais próxima de 640×480 | `pickCameraConfig` 1053-1075 |
| Orientação do sensor | `CameraCharacteristics.SENSOR_ORIENTATION` (padrão 90) | 1012-1018 |
| Update | na thread GL: `setCameraTextureName`, `setDisplayGeometry(rot, w/2, h)`, `frame = session.update()` | `VrRenderer.updateAr` 325-426 |
| Submissão | só com quadro novo, `st.handsOn` e `tracker.ready` | `VrRenderer` 419-421, `submitHandFrame` 503-531 |

`submitHandFrame` copia:
- os planos Y/U/V (YUV_420_888 com strides), em `HandTracker.Job.copyFrom` 115-125;
- os intrínsecos `focalLength`/`principalPoint` de `cam.imageIntrinsics`;
- o `frame.timestamp`;
- a rotação para deixar a imagem em pé (`imageRotation` 459-478, via `transformCoordinates2d`, com fallback `(sensorOrientation − displayRotationDeg) mod 360`);
- a pose **olho→cena** (`eyeToSceneFromAr` 481-501 se o ARCore estiver rastreando com 6DoF; senão `invert(view)`, só com o giroscópio).

### 2.2 Threads e descarte de quadros (`HandTracker.kt`)
- Thread dedicada `"hand-tracker"` com `THREAD_PRIORITY_URGENT_DISPLAY` (215, 247).
- **Fila de um slot, "o último quadro vence"**: dois `Job` reaproveitados, e `submit()` sobrescreve o pendente (231-243). Um `Semaphore` faz `drainPermits()` seguido de `release()`, e o consumidor espera com `tryAcquire(200 ms)` (278-319).
- Limite de taxa: `st.handMaxFps` (padrão 30; faixa 10-60; a UI alterna entre 15/20/30/45/60) (`run` 268-271).
- Resultado publicado em `@Volatile latest: HandsFrame`.
- Fallback de GPU: depois de 2 erros seguidos na GPU, passa para a CPU (303-311).
- **Auto-tune** a cada 40 quadros (`autoTune` 400-417):
  - fase 0: mantém o delegate se a média for de até 28 ms, senão testa o outro;
  - fase 1: volta se o novo não for pelo menos 15% mais rápido;
  - depois: liga `autoHalf` (meia resolução) se a média passar de 26 ms.

### 2.3 MediaPipe (`buildLandmarker` 357-372)

| Opção | Valor |
|---|---|
| Running mode | `VIDEO`, `detectForVideo(mpImage, tsMs)` com timestamps forçados a serem crescentes (671-673) |
| `numHands` | `wantHands`: 1 por padrão, 2 com a opção "2 Mãos" (recria o landmarker) |
| Confidências (detecção / presença / tracking) | 0,5 / 0,5 / 0,5 |
| Delegate | GPU primeiro (`USE_GPU = true`), CPU como fallback (425-439) |
| Modelo | `assets/hand_landmarker.task` se estiver empacotado; senão download único de `https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task` para `filesDir`, rejeitando arquivos com menos de 1.000.000 bytes, e uso via `setModelAssetBuffer` com mmap (333-355) |
| Conversão de imagem | YUV→ARGB manual em inteiros, já girada (`convert` 452-503): `rv=(1436·V)>>10; gv=(352·U+731·V)>>10; bu=(1814·U)>>10`. `convertHalf` (512-554) amostra 1 pixel por bloco 2×2 em modo leve ou `autoHalf`. Bitmap reaproveitado. |

### 2.4 Estimativa 3D (`HandTracker.process` 647-876)

**Intrínsecos após a rotação** (660-669). A escala é ×0,5 em meia resolução.
- 90°: `(fx, fy, cx, cy) → (fy, fx, h−cy, cx)`
- 180°: `(fx, fy, w−cx, h−cy)`
- 270°: `(fy, fx, cy, w−cx)`

**Profundidade da mão pela escala** (694-707):
```
pares = (0,5) (0,9) (0,13) (0,17) (5,9) (9,13) (13,17)
sumW = Σ |wl[a] − wl[b]|_xy      (world landmarks, metros, só XY)
sumP = Σ |p[a] − p[b]|           (pixels na imagem girada)
descarta se sumP < 4 ou sumW < 1e-4
zc = clamp(((fx+fy)/2) · (sumW/sumP) · handScale, 0.10, 1.4)   [m]
```
`handScale` é a calibração do usuário (pref `hscale`, padrão 1,0, faixa 0,3-3; o slider vai de 0,80 a 1,30).

**Retroprojeção por landmark** (711-730):
```
zi  = max(zc + wl[i].z, 0.05)
xc  = (u − cx)/fx · zi ;  yc = (v − cy)/fy · zi        // u = nx·W, v = ny·H
eye = (xc, −yc, −zi)                                   // câmera (y↓, +z frente) → olho GL (y↑, −z frente)
scene = pose_eye→scene (4x4 col-major) · eye
```
Cena = **X direita, Y frente, Z cima**, em metros (comentário em `VrState.kt:38`).

**Razão de pinça** (731-742):
```
r3 = |wl4 − wl8| / |wl0 − wl9|                       (3D world)
r2 = |p4 − p8| / max(|p0 − p9|, |p5 − p17|)          (pixels)
ratio = (r2 + r3)/2
```

**Rejeição de fantasmas:**
- mão minúscula: `d2(0,9) < 12px·sc` (740);
- duplicatas, ordenadas por score: IoU > 0,30, interseção/menor área > 0,5 ou distância L1 dos centros < 0,08 (749-757);
- **mão nova** além de 0,80 m (760-761).

### 2.5 Lateralidade (esquerda/direita) (600-606, 763-795)
- A imagem **não é espelhada**, então o rótulo do MediaPipe vem invertido. `swapVotes` começa em 3, e enquanto for 0 ou mais o rótulo é trocado.
- Autocalibração: com 2 mãos separadas por mais de 0,2 no x normalizado do pulso, a mais à esquerda na imagem é a esquerda real. O voto é +1 se o rótulo disser "Right", −1 caso contrário, limitado a [−20, 20].
- Prioridade de slot:
  1. continuidade (pulso anterior mais próximo, a até 0,25 m; `contSlot` 586-598);
  2. rótulo corrigido;
  3. `u < 0.5` = esquerda.
- Slot 0 = esquerda, 1 = direita.

### 2.6 Filtros e suavização
1. **`HandPrior.enforce`** (antes da suavização, 810):
   - aprende o comprimento dos ossos (EMA 0,05, válido entre 0,5 e 15 cm) só quando `score > 0.6 && ratio > 0.55`;
   - passa a impor os comprimentos após 8 quadros confiáveis;
   - limita a flexão da articulação a 105° (85° no polegar) a partir de k ≥ 2.
2. **One Euro** em 63 floats por mão: `OneEuro(63, minCutoff=2.2, beta=28, dCutoff=1.0)` (classe 36-70, instância 192), com `alpha = 1/(1+tau/dt)`, `tau = 1/(2π·cutoff)` e `dt ≥ 1e-3`.
3. **Velocidade do pulso:** `vel = clamp(0.5·vel + 0.5·Δp/dt, ±3 m/s)` (812-817).
4. **Razão:** `ratioOut = 0.7·ratio + 0.3·old`; derivada `rvF = 0.5·rvF + 0.5·Δratio/dt` (823-824).
5. **Predição no render** (`VrRenderer.updateHands` 534-569):
   - `age = clamp((now−arrival + latNs)/1e9 + camLat)·0.8` em 0..0,14 s;
   - `camLat` = latência medida do ARCore (EMA 0,8/0,2, aceita entre 3 e 250 ms, inicial 45 ms), 0 em passthrough;
   - `target = pts + vel·age`; `r += (target − r)·(1 − e^(−38·dt))`;
   - a mão é descartada após 300 ms sem quadro.
6. **Cursor:** `OneEuro(2, 1.2, 3, 1)` com `minCutoff = 2.2 − 1.4·tolPct/100` (`VrRoomActivity` 1504, 1606).
7. **Bola da pinça:** `tau = pinchSmooth·0.18 s` (pref `pinchsmooth` 0,5) (`VrRenderer.drawHands` 1277-1285).

### 2.7 Gestos: pinça com histerese (`HandTracker` 92-96, 826-849)

| Regra | Valor |
|---|---|
| Liga | `ratio < PINCH_ON = 0.40` (registra `pinchMin`) |
| Solta | `ratio > thr`, com `thr = clamp(pinchMin + 0.15, 0.46, 0.58)`, por 1 quadro se `rvF > 0.4`, senão 2 quadros |
| "Fechando" (congela o cursor) | `ratio < 0.95 && rvF < −0.9`; termina com `ratio > 0.9 \|\| rvF > 0.8` |
| Retenção ao perder a mão | 450 ms se estava pinçando ou `ratio < 0.55`, senão 200 ms (856) |
| Válida | 2 detecções seguidas (`conf >= 2`, 867) |

**Máquina de estados do cursor** (`VrRoomActivity.updateHandsAndTriggers` 1567-1700):
- 0 = aberta: o cursor segue a mira e o offset decai ×0,8 por quadro.
- 1 = fechando: cursor congelado.
- 2 = pinçada: arrasto só depois de se mover mais que `tolM = (8 + tolPct·0.7)/1600·larguraJanela`.

**Mira** (`handAimPoint` 1524-1559):
- `handAim = 0`, o modo padrão: raio do olho através do ponto médio `(p4 + p8)/2`.
- `handAim = 1`, modo braço, não exposto na UI: ombro em cabeça + (±0,17, −0,05, −0,27), ganho ×2,2.

**Digitação por toque** (`updatePoke` 1710-1751): a ponta do indicador (8) "aperta" quando `front` cai abaixo de 0,015 depois de ter passado de 0,03; solta quando `front > 0.045`. Com mãos ativas, o teclado fica a 0,70 m de largura em cabeça + (0, 0,62, −0,12).

### 2.8 Transformações de coordenadas
- **ARCore → cena** (`VrRenderer.updateAr` 373-376; `eyeToSceneFromAr` 481-501): ARCore (Y cima, −Z frente) → cena (Z cima, Y frente), `(rx, ry, rz) = (t.x, −t.z, t.y)`. Depois vem a rotação em Z por `a = heading0 − yawOff` e o deslocamento por `raw0` (posição no recentro).
- **Fusão de yaw ARCore × giroscópio** (378-385): `delta = wrap(atan2(imuFx, imuFy) − atan2(−arM[8], arM[10]))`, com `yawOff += 0.08·wrap(delta − yawOff)` só quando a velocidade angular for menor que 0,6 rad/s e os dois vetores frente tiverem módulo horizontal acima de 0,4.
- **Cena → SteamVR**: `(x, y, z) → (x, z, −y)`.
- **Cena → pacote de mãos** (`PcLink.kt:126-175`): relativo à cabeça e alinhado pelo yaw, com x direita, y cima, z para trás (detalhes em `PROTOCOLS.md` §2.3).

### 2.9 Calibração
- `handScale` (slider) corrige o tamanho real da mão do usuário.
- Calibração pelo controle de pontos: com o controle a 40 cm, `handScale = 0.40/dotsDepthRaw` (`VrRoomActivity` 691-697).

### 2.10 Componentes relacionados
- **`DotDetector.kt` + `DotPattern.kt`**: "controle 6DoF de pontos" (prévia). Outro celular mostra 14 pontos brancos. O detector acha blobs (Y ≥ 205, croma neutra), faz casamento tipo RANSAC por similaridade 2D, refina com Umeyama e gera uma "mão falsa" de 21 pontos. **Possível bug:** usa intrínsecos e pixels **sem rotação**, ao contrário do caminho das mãos. Validar antes de portar (`HandTracker.processDots` 617-645).
- **`FingerAim.kt`**: os dedos na tela touch viram dois controles virtuais (metade esquerda e metade direita). Não é rastreamento por câmera, mas compartilha o consumo (lasers).
- **`StormSaberPane`**: recebe a mira das mãos/controles via `setSaber`.

## 3. Mapeamento para o iOS

| Original (Android) | iOS proposto | Observações |
|---|---|---|
| `Session` ARCore com `LATEST_CAMERA_IMAGE` | `ARSession` + `ARWorldTrackingConfiguration` (planos, ambiente e frame semantics desligados) | Mesmo papel: câmera, pose e intrínsecos de uma fonte só |
| `pickCameraConfig` (60/30 fps, cerca de 640×480 na CPU) | `ARWorldTrackingConfiguration.supportedVideoFormats`: escolher o menor formato a 60 fps | **A verificar no aparelho:** os formatos disponíveis no iPhone SE 2020. O ARKit não expõe 640×480; o pipeline reduz a imagem antes da inferência |
| `Frame.acquireCameraImage()` YUV_420_888 | `ARFrame.capturedImage` (`CVPixelBuffer` biplanar YCbCr 420f) | Sem cópia: o buffer pertence ao ARKit. Reter só o necessário para não travar o pool de buffers da sessão |
| `cam.imageIntrinsics` | `ARFrame.camera.intrinsics` (matriz 3×3, em pixels de `imageResolution`) | Mesma semântica `fx, fy, cx, cy` |
| `SENSOR_ORIENTATION` + `imageRotation` | `capturedImage` sempre vem na orientação nativa do sensor (paisagem). Calcular a rotação com `ARFrame.displayTransform(for:viewportSize:)` ou pela orientação fixa da interface | O app VR trava em paisagem; a rotação é constante por sessão |
| `frame.timestamp` (ns) | `ARFrame.timestamp` (s, base `systemUptime`) | Converter para ms crescentes para `detect(videoFrame:timestampInMilliseconds:)` |
| `eyeToSceneFromAr` | `ARFrame.camera.transform` (câmera→mundo, Y cima, −Z frente), mais o ajuste de orientação | Mesma convenção de eixos do ARCore: o mapeamento `(x, −z, y)` para a cena é preservado |
| Conversão YUV→ARGB em Kotlin | Conversão YCbCr→BGRA com `vImageConvert_420Yp8_CbCr8ToARGB8888` (Accelerate) ou um compute shader Metal, num `CVPixelBuffer` de um `CVPixelBufferPool` reaproveitado, já girado e reduzido | Verificado em 2026-12-03: a documentação do MediaPipe iOS mostra `MPImage(pixelBuffer:)`, mas não lista os formatos aceitos. **Não confirmado**: se 420f é aceito direto. Plano: BGRA (formato usado nos exemplos), medindo o custo |
| `HandLandmarker` Android `VIDEO` | `HandLandmarker` iOS `runningMode = .video`, `detect(videoFrame:timestampInMilliseconds:)` | Mantém a semântica síncrona da thread dedicada. `.liveStream` é alternativa assíncrona, mas mudaria o controle do descarte de quadros |
| `Delegate.GPU` → `CPU` | `baseOptions.delegate = .GPU` (Metal) → `.CPU` | Verificado: o iOS suporta o delegate GPU. Manter o auto-tune |
| Download do `.task` | **Empacotar `hand_landmarker.task` no bundle** (tamanho a confirmar; o original só aceita arquivos com mais de 1 MB; licença Apache-2.0) e manter o download como fallback | Evita depender de rede na primeira execução. Na Fase 5, conferir o tamanho e o hash do arquivo |
| Thread `URGENT_DISPLAY` + Semaphore | `Thread` dedicada com `qualityOfService = .userInteractive` + `DispatchSemaphore`, slot único | Equivalente direto |
| Barômetro, giroscópio (predição de rotação) | `CMMotionManager` (giroscópio), `CMAltimeter` | Usados nas partes de cabeça e extras |

Toda a matemática (`HandTracker.process`, `HandPrior`, `OneEuro`, máquina de pinça, `PcLink`) é **independente de plataforma** e será portada 1:1 para Swift (com `simd`), preservando constantes e ordem das operações.

## 4. ARKit e MediaPipe compartilhando quadros (item 17 do pedido)
- **É possível** e é exatamente o desenho do original (ARCore + MediaPipe sobre o mesmo quadro). O `ARSession` entrega `capturedImage` em `session(_:didUpdate:)`. A cópia ou conversão para o buffer do MediaPipe deve ocorrer **na hora** (sem reter o `ARFrame`), porque reter quadros faz o ARKit avisar e degradar o rastreamento.
- Não é possível abrir uma `AVCaptureSession` na mesma câmera enquanto o ARKit roda. Portanto o ARKit **é** a fonte da câmera, e não há conflito.
- O passthrough (modo "Câmera") usa o mesmo `capturedImage`, via `CVMetalTextureCache` (planos Y e CbCr) e um shader de conversão, equivalente à textura OES do original.

**Fase 4 (implementado, sem inferência):** `StormTracking/Camera/` já tem o dono único da câmera (`CameraOwnership`),
o quadro sem cópia com timestamp, intrínsecos e orientação (`CameraFrame`) e a entrega só a consumidores livres
(`CameraFrameHub`). Para as mãos em 3DoF sem ARKit, a Fase 5 adiciona uma `AVCaptureSession` como outra fonte de
`CameraFrame` e usa a orientação do giroscópio (`HeadTrackingEngine.reference`). Ver `HEAD_TRACKING.md` §8.

## 5. Modos "ARCore" e "NoARCore"
- **Original (código publicado):** só existe o modo ARCore. Sem ARCore, não há mãos. **Binário v0.4:** há um modo de mãos sem ARCore, sem fonte publicado (V04-01).
- **iOS, paridade:** modo ARKit (mãos, 6DoF e passthrough).
- **iOS, extra opcional e não presente no original:** modo "NoARKit", com `AVCaptureSession` na câmera traseira + `CMMotionManager` para a pose olho→cena (3DoF), intrínsecos de `AVCaptureDevice`/`cameraCalibrationData` ou estimados pelo FOV do formato. Útil se o ARKit for pesado demais termicamente no A13. Fica marcado como **melhoria** na matriz de paridade, sem contar para a equivalência.

## 6. Comunicação com o driver
Idêntica à do original: `KbtHandPacket` de 92 B a cerca de 60 Hz para `host:5557` (ver `PROTOCOLS.md`). O driver usa a posição da palma, a direção e o flag de pinça (trigger); ignora `ratio`, `deviceId` e `timeUs`. **O porte não deve "melhorar" o pacote** (por exemplo, enviando um esqueleto), porque isso exigiria mudar o driver, o que é vedado sem necessidade comprovada.

## 7. Riscos específicos
| Risco | Impacto | Mitigação |
|---|---|---|
| Custo de ARKit + MediaPipe GPU + Metal estéreo no A13 (3 GB de RAM) | Queda de FPS e aquecimento | Limite `handMaxFps`, auto-tune, meia resolução, delegate CPU; medir no aparelho |
| Formato de pixel aceito pelo `MPImage` | Conversão extra | Conversão com vImage/Metal em pool; medir |
| Diferença de FOV e resolução da câmera ARKit × ARCore | Escala e profundidade | A fórmula usa os intrínsecos reais; validar `handScale` padrão com uma régua (TEST_PLAN) |
| Latência de câmera do ARKit (ainda não medida) | Predição mal ajustada | Medir `camLat` como o original (EMA) |
| Lateralidade com imagem não espelhada | Mãos trocadas | Manter o algoritmo de voto e testar com 2 mãos |
| `DotDetector` com possível bug de rotação | Controle de pontos impreciso | Portar fiel e registrar o comportamento; corrigir só com evidência |

## 8. Critérios de aceitação (resumo; detalhes em `TEST_PLAN.md`)
1. Testes unitários: a matemática portada reproduz a do Kotlin, com tolerância de 1e-5, para vetores de entrada gravados (landmarks, intrínsecos e pose → 21 pontos na cena, ratio e estados de pinça).
2. No aparelho: 2 mãos detectadas ao mesmo tempo, com lateralidade correta em pelo menos 95% dos quadros de um roteiro gravado.
3. No aparelho: erro de profundidade da palma de até ±5 cm entre 25 e 60 cm, medido com régua, depois de calibrar `handScale`.
4. No aparelho: pinça → clique no navegador VR, e pinça → trigger no SteamVR (driver original sem modificação).
5. Medições registradas: FPS de inferência, latência câmera→render e temperatura após 15 min, **sem metas inventadas**. As metas são definidas após a primeira medição.

## 8. Implementação iOS (Fase 5)
Código em `Source/ios/StormTracking/Hands/` e `Camera/AVCameraSource.swift`; ligado pela tela de rastreamento
("Mãos pela câmera").

| Parte | iOS | Original |
|---|---|---|
| Núcleo (`HandCore.swift`) | `OneEuro`, `HandPrior`, `HandProcessor.process` (profundidade, retroprojeção, pinça, duplicatas, fantasmas, lateralidade, filtros, retenção), `HandRenderPredictor`, `HandPacketBuilder` | `HandTracker.kt` 36-70 e 680-876, `HandPrior.kt`, `VrRenderer.updateHands`, `PcLink.handLoop` 126-175; mesmas constantes, em Float |
| Fila e thread (`HandTracker.swift`) | thread "StormVR-HandTracker", 2 jobs, slot único "o último vence", teto `handfps`, GPU→CPU após 2 erros, auto-ajuste a cada 40 quadros | idem (`submit`, `run`, `autoTune`) |
| Imagem (`HandImageConverter.swift`) | na entrega: planos Y/CbCr reduzidos com vImage (o buffer da câmera não fica retido); na thread: BGRA BT.601 em pé (giro 180° com o topo à direita) | cópia Y/U/V na thread GL; conversão inteira BT.601 já girada |
| Câmera 6DoF | os mesmos quadros do `ARCameraSource` via `CameraFrameHub` | quadros do ARCore |
| Câmera 3DoF | `AVCameraSource` (1280×720 a 60 qps, intrínsecos da câmera ou pelo campo de visão) | não existe no fonte publicado (V04-01 no binário v0.4) |
| Pose olho→cena | `HeadTrackingEngine.handPose`: ARKit no instante do quadro (`heading0 − yawOff`, `raw0`, `rebase`) ou giroscópio + posição da cabeça | `eyeToSceneFromAr` ou `invert(view)` |
| Envio | KBH1 pela 5557 no mesmo `PCLink` da cabeça, ≤ 60/s, depois do pacote da cabeça | `PcLink.handLoop` |
| Diagnóstico | desenho 2D dos 21 pontos, qps, ms por quadro, atraso da câmera, delegate, socket | painel dentro do VR (`info()`) |

Diferenças assumidas: o giro da imagem para o MediaPipe (0/90/180/270) vem da GRAVIDADE, com folga, e não do lado escolhido no headset (no headset dá o mesmo resultado do Android, que usa a rotação da tela; na mão, em pé, a imagem continua em pé — antes chegava virada 90° e o reconhecimento piorava); imagem 640×360 (L-26); `twoHands` e "mãos ligadas" guardados no aparelho (no Android ficam só
na sessão); a previsão das mãos roda no laço de envio (~100 Hz) e não no de render; não portados nesta fase: cursor,
arrastar/zoom, toque no teclado e mãos em 3D (Sala VR, Fase 7), controle de pontos (F-HT-09).
