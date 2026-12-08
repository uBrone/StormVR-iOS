# Fase 8 — Checklist de testes no aparelho

IPA: `StormVR-80b141640fc0` (commit 80b1416, CI 47456920800). SHA-256: `9e7e1e5b346003fc1d0c227243f2817ebaea4ff9a0e7b29637dd060b66a19b81`.
Nada daqui foi validado ainda. Marque ✅ (ok) ou ❌ (com uma frase ou foto do que aconteceu).
Prioridade: itens **1, 2, 4, 6 e 12**.

## 1. Sala VR (Moonlight › PC › Sala VR) — precisa do PC com o Apollo
| # | Teste | Resultado |
|---|---|---|
| 1 | **Mira com a mão (P7-1):** cursor mais firme que na Fase 7; não "pula" ao fechar a pinça | ❌ (IPA 80b1416) bolas da mão largas, cliques pegando o botão do lado, "Mãos" desligado sem querer, telona longe para ler → ajuste do 0433c8d revertido (inventava regras: segurar 0,6 s, telona 2,5 m); aguardando auditoria da Sala VR contra o original |
| 2 | **Clique e arrasto:** pinçar num ícone do desktop clica; pinçar, segurar e mover arrasta uma janela | |
| 3 | **Telona:** puxar um canto redimensiona; arrastar a barra de baixo move a tela | |
| 4 | **Teclado:** botão Teclado; digitar pinçando e tocando com o indicador; Shift, Enter e Apagar chegam ao PC | |
| 5 | **Clicar olhando:** com as mãos desligadas, olhar 1,2 s para um botão da barra clica nele | |
| 6 | **Navegador:** Home → navegador; clicar num link; arrastar rola; digitar um site no campo de endereço + Enter; Home volta ao PC | |
| 7 | **Câmera ao fundo:** "Câmera" no menu mostra a câmera atrás da telona | |

**Observações do teste da Sala 3D (IPA 80b1416, anotadas em 2026-12-07):** o "Centrar" não traz a telona para a frente;
as mãos vão bem no teste inicial e pioram dentro da sala (mexer o médio e o anelar confunde); a pinça dispara ao
fechar a mão ou com movimentos pequenos; segurar a pinça para arrastar a telona faz a tela balançar. A comparação com
o código do Android está em `REGISTRO_DO_PORT.md` §4.4: os quatro comportamentos são os do original. As diferenças
encontradas são só de desenho (§4.3): mão, cenário e lasers já foram corrigidos (conferir no aparelho: sala de estar, mão com ossos, laser com cabo).

**Roteiro de repetição (cerca de 10 vezes cada; é teste, não treino: o MediaPipe vem pronto):** anotar quantas vezes falhou.
| Gesto | Falhas / 10 |
|---|---|
| Abrir e fechar a mão inteira, sem pinçar (não deve clicar) | |
| Mover a mão aberta de um lado para o outro (não deve clicar) | |
| Pinça parada sobre um botão (deve clicar uma vez) | |
| Pinçar, segurar e arrastar a barra da telona (anotar se balança) | |
| Olhar para o lado, tocar em "Centrar" olhando para a frente | |

## 2. Gamepad (se houver)
| # | Teste | Resultado |
|---|---|---|
| 8 | Na sala: analógico move o laser, gatilho clica | |
| 9 | Start 2× → gamepad vai ao PC (aparece como Xbox 360); Start 2× de novo volta à sala | |
| 10 | Ao sair da transmissão, nenhum botão fica preso no PC | |

## 3. StormSaber (não precisa de PC)
| # | Teste | Resultado |
|---|---|---|
| 11 | Importar… um .zip do BeatSaver | |
| 12 | Jogar com os dedos: áudio toca, cubos no ritmo, pontuação e tela de resultado | |

## 4. Modo controle — 2 celulares, ou 1 celular + PC
| # | Teste | Resultado |
|---|---|---|
| 13 | Controles › Modo controle com o IP do PC → Começar; com o SteamVR aberto, o controle aparece, segue o celular e os botões funcionam | |
| 14 | ESP32 (se houver): aparece em Ajustes › Controles e move o sabre no StormSaber | |
| 14a | Modo controle › Editar botões e analógico: arrastar move, Menor/Maior muda o tamanho, Ativo desliga o botão, Restaurar volta ao padrão; ao Começar, o controle usa o novo layout e deslizar o dedo de A para B troca o botão | |
| 14b | Bolinhas: no celular-controle, Modo controle › Posição: Bolinhas › Começar (aparecem 14 bolinhas brancas, brilho no máximo). Na Sala › Mãos e 6DoF › Fonte: CONTROLE COM BOLINHAS, ajuste a largura/altura da tela do controle, entre no VR e aponte o controle para a câmera: a mão (direita ou esquerda) segue o controle. Saia do VR com o controle a 40 cm e toque em Calibrar | |

## 5. Só com o VR Box (pode ficar para depois)
| # | Teste | Resultado |
|---|---|---|
| 15 | Conforto: IPD, lente e distância entre as imagens (P7-3) | |
| 16 | Inclinar a cabeça para o lado e agachar (extras do 3DoF) | |
| 17 | SteamVR com os dois olhos: `P7-2_ROTEIRO_STEAMVR.md` | |

## Ainda não portado na Fase 8 (código, não teste)
- ~~Sala VR aberta sem PC, com a grade de apps (TvHome)~~: portada em dc240d7 e 88b51f0 (Moonlight dentro da telona).
- ~~Tela inicial da Sala no celular (`buildStartPanel`: abas, "ENTRAR NO MODO VR", "TELA CHEIA")~~: portada em ccc5a2c.
- ~~StormSaber dentro da telona~~: portado em 220ab90.
- ~~Ponteiro do sabre nos menus do StormSaber~~: portado em 08332a8 (com o jogo avulso igual ao original).
- ~~Posição 6DoF do celular-controle~~: bolinhas portadas em a77c243; a posição pelo ARCore/ARKit no celular-controle continua fora.
- ~~Mover e redimensionar os botões do controle na tela~~: portado em 83ce613.

Pendências físicas relacionadas: P6-4, P6-5, P7-1 a P7-4, P8-1 a P8-4 (`VALIDATION_SUMMARY.md`).
