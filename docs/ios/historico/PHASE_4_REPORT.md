# Fase 4 — Rastreamento real da cabeça (3DoF e 6DoF): relatório

**Encerrada com ressalvas em 2026-12-04** (autorização do usuário); pendências P4-1..P4-6 em `VALIDATION_SUMMARY.md`. Data: 2026-12-04. Resultados físicos parciais: `PHASE_4_DEVICE_RESULTS.md` (3DoF, posição 6DoF e fallback DEVICE_VERIFIED; estabilidade pendente). Autorização do usuário: "Rastreamento real da cabeça (3DoF e 6DoF)". **A Fase 4 só será considerada
concluída após a validação física do usuário no iPhone** (`PHASE_4_DEVICE_TEST.md`). A Fase 5 não foi iniciada.

Estados: WRITTEN · IMPLEMENTED · BUILD_VERIFIED · DEVICE_VERIFIED · BLOCKED · PENDING.

## 1. Estado por entrega
| Entrega | Estado |
|---|---|
| 3DoF CoreMotion (`.xArbitraryZVertical`, quaternion, paisagem esquerda/direita, recentro, sem integração do acelerômetro, para em segundo plano, sem câmera) | BUILD_VERIFIED · DEVICE PENDING |
| Conferência da convenção do quaternion pela gravidade | BUILD_VERIFIED · DEVICE PENDING |
| 6DoF ARKit (câmera traseira, sem LiDAR, inicialização/limitado/pouca luz/movimento/interrupção/relocalização, sem saltos, fallback 3DoF explícito) | BUILD_VERIFIED · DEVICE PENDING |
| Conversões de coordenadas, previsão (só posição, ≤ 0,11 s, ≤ 3 m/s) e suavização; sem previsão dupla de rotação | BUILD_VERIFIED |
| Envio STH1 60 B pela porta 5556 via `PCLink` (só esse socket), NaN/∞ rejeitados, normalização, `timeUs` crescente, sem fila, fora da thread principal | BUILD_VERIFIED · DEVICE PENDING |
| Arquitetura de câmera para a Fase 5 (dono único, quadro sem cópia, timestamp, intrínsecos, orientação, sem fila) | BUILD_VERIFIED (sem consumidor real ainda) |
| Tela de rastreamento (modo, PC, iniciar/parar, recentralizar, estados, taxas, pacotes/erros, rota, relatório) | BUILD_VERIFIED · DEVICE PENDING |
| Renderizador estéreo Metal de diagnóstico | BUILD_VERIFIED (matemática testada) · DEVICE PENDING (desenho) |
| Métricas (taxas, latência LOCAL, CPU, memória, térmico) | BUILD_VERIFIED · DEVICE PENDING (números) |
| Extras de inclinação/barômetro (flags 2) | PENDING (Fase 8; opcionais no Android) |
| Latência ponta a ponta | BLOCKED sem instrumento externo (L-24) |
| Funcionalidades da Fase 3 (teste sintético, Moonlight/Apollo) | preservadas; regressão automatizada passou |

## 2. Arquitetura
Ver `HEAD_TRACKING.md` (referências ao original, referenciais, decisões) e `ARCHITECTURE.md` §4.2.
```
CMMotionManager 100 Hz (fila StormVR-HeadMotion) ─┐
ARSession 60 qps (fila StormVR-ARKit) ─► PositionTracker ─┤
                                                     HeadTrackingEngine (M·Rz(h0)·R·C, validação, timeUs)
                                                          └─► PCLink.sendHead → STH1 60 B → UDP 5556
ARFrame.capturedImage ─► CameraFrameHub (Fase 5, sem consumidor)        └─► StereoDiagnosticsRenderer (mesma pose)
```

## 3. Comparação com o Android
| Aspecto | Android | iOS (Fase 4) |
|---|---|---|
| Sensor de rotação | GAME_ROTATION_VECTOR, FASTEST | CMDeviceMotion `.xArbitraryZVertical`, 100 Hz |
| Conversão para SteamVR | `A = M·R`, `B = A·C` (HeadTracker.kt) | idêntica (`HeadFrames.headRotation`) |
| Previsão de rotação para o PC | nenhuma (o driver prevê 20 ms) | nenhuma |
| Recentro | 3DoF: driver; Sala VR: app (heading0 + recenterCount) | app nos dois modos + recenterCount |
| Posição | ARCore, yawOff, velocidade + acelerômetro, idade ≤ 0,11 s, 50%/quadro, caixa | ARKit, mesmas constantes; suavização por tempo; salto de relocalização absorvido |
| Sem posição | flags 0 / trackingMode 0 | igual, com aviso "FALLBACK 3DoF" |
| Segundo plano | serviço foreground (3DoF) | não existe no iOS: encerra (L-05) |
| Extras barômetro/inclinação | opcionais (flags 2) | não nesta fase |

## 4. Arquivos
Novos: `StormTracking/Head/{HeadMath, HeadTrackingEngine, PositionTracker, HeadTrackingSession, TrackingMetrics}.swift`,
`StormTracking/Camera/{CameraFrames, ARCameraSource}.swift`, `StormRender/StereoDiagnosticsRenderer.swift`,
`App/Sources/HeadTrackingView.swift`, `Tests/Unit/HeadTrackingTests.swift`, `docs/ios/tecnico/HEAD_TRACKING.md`,
`PHASE_4_DEVICE_TEST.md`, este relatório.
Alterados: `App/Sources/{AppDelegate, HomeView}.swift` (trava de paisagem, botão do rastreamento),
`StormCore/PCLink/PCLink.swift` (`start(channels:)`, padrão continua abrindo os 4), `StormCore/StormSettings.swift`
(chave `orient` do Prefs.kt), `StormCore/FeatureCatalog.swift` (F-PC-01 disponível, F-PC-03 parcial),
`Tests/Unit/StormCoreTests.swift` (teste do catálogo atualizado para o novo estado), docs ARCHITECTURE, FEATURE_PARITY,
HAND_TRACKING, LIMITATIONS (L-24, L-25), ROADMAP, TEST_PLAN. PROTOCOLS e BUILD_IOS não precisaram mudar (protocolo e
build inalterados). Nenhum arquivo original, Android, driver, firmware ou protocolo foi alterado.

## 5. Testes e CI
- Execução 1 — CI **47360109122** (commit f6194ee): compilou o app e os testes; 141 testes, **1 falha**, 1 pulado.
  A falha era do próprio teste: o ângulo entre rotações por `acos` do produto escalar não representa valores abaixo de
  ~1,7e-6° e `testMatrixToQuatAllBranches` exigia < 1e-6°. Corrigido trocando a medida por `2·atan2(|v|, |w|)` do
  quaternion relativo (conferida à parte em Python), **sem afrouxar a tolerância** (commit d99b9ad).
- Execução 2 — CI **47360783650** (commit **d99b9ad**, macos-15-arm64, Xcode 26.3): **sucesso**. **141 testes, 0 falhas,
  1 pulado** (o teste do Keychain, P3-5). Os 94 testes anteriores continuam passando (3 deles foram ajustados ao novo
  estado do catálogo e das configurações); 47 testes novos da Fase 4.
- Novos (`HeadTrackingTests.swift`): HeadMathTests 13, PoseValidationTests 3, HeadTrackingEngineTests 6,
  PositionTrackerTests 12, CameraArchitectureTests 4, TrackingMetricsTests 4, StereoRendererMathTests 4,
  HeadTrackingTransportTests 1. Esperados montados com um quaternion do próprio teste e raciocínio físico (não com as
  funções testadas).
- Local: `check_project.py` OK; `originals_manifest.py verify` → **433/433 idênticos**; testes dos scripts 11/11 OK.
- IPA: `artifacts/phase4-ci-47360783650/StormVR-d99b9ad92363-unsigned-ipa/StormVR-d99b9ad92363-unsigned.ipa`,
  app 0.1.0 (**10**), 25 474 038 B, SHA-256 `b580e39e03d929ebbc265ed5a67d898786e1e801570fbad5e6e7223e3d9e58eb`;
  `verify_ipa.py` OK (commit gravado, só arm64, iOS aparelho, modelo e licenças, sem assinatura).
- Testes automatizados não provam o rastreamento real: CoreMotion e ARKit não existem no simulador. DEVICE_VERIFIED
  depende do roteiro `PHASE_4_DEVICE_TEST.md`.

## 6. Limitações restantes
L-05 (sem segundo plano), L-13 (câmera exclusiva do ARKit), L-24 (sem latência ponta a ponta), L-25 (sem "pose
inválida" no protocolo); deriva de rumo do giroscópio sem magnetômetro (como no Android; corrige com Recentralizar);
convenção do CoreMotion conferida só em execução (o resultado no aparelho precisa ser anotado); pendências P3-1..P3-6
da Fase 3 continuam abertas e não validadas.

## 7. Para a Fase 5 (não iniciada)
Consumidor MediaPipe do `CameraFrameHub` (conversão YCbCr → entrada do HandLandmarker, sem reter o `ARFrame`);
fonte `AVCaptureSession` para mãos em 3DoF sob o `CameraOwnership`; alinhamento das mãos com `HeadTrackingEngine.reference`;
envio KBH1 pela porta 5557 (`PCLink.start(channels: [.head, .hand])`).
