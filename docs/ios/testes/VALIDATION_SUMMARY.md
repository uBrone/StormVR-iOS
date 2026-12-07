# StormVR iOS — O que já foi validado no aparelho (resumo para o Pull Request)

Documento vivo: cada fase acrescenta a sua parte. Reúne **só o que foi conferido de verdade** num iPhone, com o
build usado e onde está a evidência detalhada. O que não foi testado fisicamente aparece como pendente e não deve ser
lido como funcionando.

Última atualização: 2026-12-04 (Fase 4).

## Ambiente dos testes
| Item | Valor |
|---|---|
| Aparelho | iPhone SE 2020 (iPhone12,8), iOS 18.6.2 |
| Instalação | Sideloadly com Apple ID gratuito (IPA sem assinatura gerado pelo GitHub Actions) |
| PC | Windows 11, SteamVR com o driver StormVR do fonte publicado; Apollo 0.4.6 |
| Redes | Acesso Pessoal do iPhone pelo cabo USB (PC 172.20.10.2) e Wi-Fi doméstico; Wi-Fi de visitantes em parte da Fase 3 |
| Driver oficial v0.4 | testado uma vez (Fase 3, R8), com backup e restauração |

Legenda: ✅ validado no aparelho · ⚠️ validado com ressalva · ⏳ pendente (não testado fisicamente) · ℹ️ comportamento
esperado/limitação externa.

## Fase 2 — Infraestrutura e compilação
Build da Fase 2 (CI verde, 13 testes). Evidência: `PHASE_2_REPORT.md`.
| Item | Resultado |
|---|---|
| IPA instalado pelo Sideloadly (Apple ID gratuito) e app abrindo | ✅ |
| Tela Diagnóstico: aparelho físico, arm64, Opus 1.5.2, OpenSSL 3.5.10, modelo das mãos com SHA-256 conferido | ✅ |
| MediaPipe HandLandmarker rodando no aparelho (64 ms criação + inferência, CPU) | ✅ |

## Fase 3 — Comunicação com o SteamVR e com o Apollo
Builds c6fd26c (build 7) e **3440e0b** (build 8, tag `v0.2.0-ios-phase3`). Evidência: `PHASE_3_REPORT.md` §6,
`PHASE_3_REVIEW_DEVICE_RESULTS.md`.

**SteamVR (pacotes de teste sintéticos: provam transporte e recepção, não rastreamento)**
| Item | Resultado |
|---|---|
| Cabeça (5556) e mãos (5557) recebidas pelo driver (`vrserver.txt`: "recebendo de …") | ✅ |
| Controles direito (5555) e esquerdo (5558): driver responde `KbtCommand SET_MODE` e associa a mão certa | ✅ |
| Nova sessão a cada abertura, aceita pelo driver | ✅ |
| Queda e volta da rede na mesma sessão, erros agrupados no registro, recepção rearmada | ✅ |
| Encerramento ao ir para segundo plano | ✅ |
| IP errado nunca aparece como "confirmado pelo driver" | ✅ |
| Rede pelo cabo USB (Acesso Pessoal) identificada corretamente | ✅ (corrigido em 3440e0b e reconferido) |
| Histórico das sessões anteriores no relatório, inclusive após fechar o app | ✅ |
| Driver oficial v0.4 (configuração padrão): 4 canais aceitos sem pedido de autorização | ✅ |
| Driver v0.4 com o agente de autorização instalado (`ctl_require_auth`) | ⏳ (P3-3) |

**Apollo (Moonlight: pareamento e lista de apps; o streaming é da Fase 6)**
| Item | Resultado |
|---|---|
| Adicionar PC por IP, parear por PIN, PIN errado, cancelar | ✅ |
| Lista de apps com capas (nada é aberto no PC) | ✅ |
| Pareamento persiste ao reabrir o app, reiniciar o serviço do Apollo e atualizar o IPA | ✅ |
| Apollo parado → "offline"; volta a "pareado" ao iniciar | ✅ |
| Certificado do servidor trocado (instância isolada) → pareamento recusado com aviso; outro PC no mesmo IP não é afetado | ✅ |
| Despareamento: o Apollo 0.4.6 não tem `/unpair` (HTTP 404); o app avisa e orienta o painel | ℹ️ limitação do servidor (L-21) |
| Busca automática (Bonjour) pelo Acesso Pessoal USB | ✅ |
| Busca automática no Wi-Fi doméstico | ⏳ (P3-1) |
| Recriação automática da busca após o erro -65569 | ⏳ só testes automáticos (P3-2) |
| Sunshine | ⏳ (P3-4, Fase 9) |
| Rede Wi-Fi de visitantes: UDP chega, TCP não (provável isolamento de clientes) | ℹ️ não comprovado (P3-6, L-23) |

## Fase 4 — Rastreamento real da cabeça
Build **d99b9ad** (build 10, CI 47360783650, 141 testes, 0 falhas). Evidência: `PHASE_4_DEVICE_RESULTS.md`.
| Item | Resultado |
|---|---|
| 3DoF (CoreMotion): virar esquerda/direita, olhar cima/baixo, inclinar, recentralizar — sentidos corretos | ✅ |
| Mesmos yaw/pitch/roll no app e no painel do driver (`http://localhost:8787`) | ✅ |
| Lado do celular no headset: com o lado certo a cena fica de pé; com o lado errado, de cabeça para baixo (esperado) | ✅ |
| Visualização estéreo de diagnóstico (Metal) | ✅ |
| Convenção do quaternion do CoreMotion conferida pela gravidade (3 sessões, erro 0,0°) | ✅ |
| 6DoF (ARKit, sem LiDAR): inicializa em ~2 s, recupera de "movimento rápido demais" | ✅ |
| Posição 6DoF: direita x+, esquerda x−, frente z−, trás z+, agachar y− | ✅ |
| Câmera tapada → "FALLBACK 3DoF" (só rotação) e volta ao normal ao destapar | ✅ |
| Pulo da cabeça no SteamVR durante o fallback (driver põe a cabeça na origem sem posição; igual ao Android) | ℹ️ mantido por decisão do usuário (L-25) |
| Envio a 100 Hz com 0 erros: cabo (3 sessões) e Wi-Fi doméstico (1 sessão, 13 879 pacotes) | ✅ |
| Desempenho medido (sessões de 1–2 min): 3DoF CPU 16–22%, 46–48 MB; 6DoF CPU 55–64%, 114–116 MB; térmico normal; latência local 1–3 ms | ✅ medido (sem metas; não é latência ponta a ponta) |
| Estabilidade 5 min (3DoF) e 15 min (6DoF), deriva de yaw | ⏳ (P4-1) |
| Parede lisa/pouca luz, interrupção pela Central de Controle, saída do app no 6DoF | ⏳ (P4-2) |
| Queda e volta da rede durante o rastreamento | ⏳ (P4-3) |
| Tela de teste da Fase 3 depois da Fase 4 (regressão) | ⏳ (P4-4) |
| Visual dentro do SteamVR (VR View: resposta e paralaxe) | ⏳ (P4-5) |

## Fase 5 — Rastreamento das mãos
Build **39e2c42** (build 12, CI 47382143758, 162 testes, 0 falhas). Evidência: `PHASE_5_REPORT.md`.
| Item | Resultado |
|---|---|
| No SteamVR, o controle da mão segue a mão real (posição) | ✅ (relato do usuário) |
| Rotação do controle pela direção da mão | ⚠️ parece errada (P5-7) |
| Estabilidade (sem "flicadas") | ⚠️ flicadas (P5-8) |
| 3DoF (build 15): imagem em pé, 2 mãos, esquerda/direita corretas, 59/60 qps, 9 ms/quadro (GPU), pinça de propósito | ✅ |
| Pinça disparando num único quadro ao abrir/fechar a mão | ⚠️ (P5-9) |
| MediaPipe na GPU no aparelho (3DoF, 2 mãos) | ✅ (P5-4) |
| 6DoF + mãos, segundo plano, profundidade com régua | ⏳ (P5-2, P5-3) |

## Fase 7 — Renderização VR e Sala VR
**ENCERRADA COM RESSALVAS pelo usuário (2026-12-04).** Referência: commit **8d9c61d**, CI 47412428245, 195 testes.
No iPhone SE 2 sem VR Box: Sala VR com o desktop, perspectiva pela cabeça, mãos 3D, pinça → clique, tudo junto,
sair/encerrar ✅. Mira das mãos difícil (P7-1, segue na Fase 8). **SteamVR estéreo NÃO validado** (P7-2).
Evidência: `PHASE_7_REPORT.md`.

## Fase 8 (em andamento)
Implementado e coberto por testes automáticos (ver `PHASE_8_REPORT.md`): interação da sala (mira com One Euro, pinça, arrasto, cantos, barra, teclado, dwell), entrada da telona (MoonlightPane), MoonPad, extras do 3DoF, StormSaber (mapas, ZIP, jogo), controles ESP32 (UDP/BLE) e modo controle. **Nada da Fase 8 foi validado fisicamente ainda.**

## Pendências abertas (não validadas)
| # | Pendência | Fase |
|---|---|---|
| P3-1 | Busca Bonjour no Wi-Fi doméstico | 3 |
| P3-2 | Recriação da busca após -65569, observada no aparelho | 3 |
| P3-3 | Driver v0.4 com o agente de autorização | 3 |
| P3-4 | Sunshine | 3 → 9 |
| P3-5 | Teste automático do Keychain (pulado no CI) | 3 |
| P3-6 | TCP na rede Wi-Fi de visitantes | 3 |
| P4-1 | Estabilidade 5/15 min e deriva de yaw | 4 |
| P4-2 | 6DoF: parede lisa/pouca luz, interrupção, saída do app | 4 |
| P4-3 | Queda e volta da rede durante o rastreamento | 4 |
| P4-4 | Regressão da tela de teste da Fase 3 | 4 |
| P4-5 | Visual no SteamVR (VR View) | 4 |
| P5-2, P5-3, P5-5..P5-9 | Ver `PHASE_5_REPORT.md` §5 (roteiro curto, régua, desempenho, GPU, Sala VR, SteamVR, rotação, flicadas) | 5 |
| P6-2..P6-5 | Ver `PHASE_6_REPORT.md` §5 (15 min 1080p60, latência ponta a ponta, gamepad, toque nativo). Validados: vídeo HEVC 1080p, áudio, mouse, Desktop/Big Picture, sair/encerrar | 6 |
| P7-1 | Mira das mãos difícil para usar o desktop. Testado com o IPA 80b1416: pinça dispara sem querer, mãos pioram na sala, telona balança ao arrastar, "Centrar" não traz a telona. Pelo código, os quatro são o comportamento do original (`REGISTRO_DO_PORT.md` §4.4); falta o roteiro de repetição do `PHASE_8_CHECKLIST.md` | 7 → 8 |
| P7-2 | Modo PC com SteamVR real (dois olhos, cena gira com a cabeça) | 7 |
| P7-3 | Ajuste óptico no VR Box (IPD, FOV, k1/k2, distância entre imagens) | 7 |
| P7-4 | Desempenho da Sala VR no iPhone SE 2020 | 7 |
| P8-1 | Sala VR: clique, arrasto, redimensionar/mover, teclado (pinça e indicador), dwell, passthrough | 8 |
| P8-2 | StormSaber no aparelho: importação, áudio .egg, sincronia, desempenho do desenho | 8 |
| P8-3 | Modo controle e controles ESP32 (UDP e Bluetooth) com o SteamVR e com a Sala VR | 8 |
| P8-4 | Extras do 3DoF (inclinar e barômetro) no SteamVR | 8 |
| P4-6 | Pulo da cabeça no SteamVR durante o fallback 3DoF (driver original; mantido por decisão do usuário, L-25) | 4 |

Arquivos originais do StormVR (433) conferidos por SHA-256 a cada build: nenhum foi alterado.
