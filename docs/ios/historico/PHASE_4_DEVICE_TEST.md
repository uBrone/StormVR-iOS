# Fase 4 — Roteiro de validação física (iPhone SE 2020)

Objetivo: confirmar no aparelho o rastreamento REAL da cabeça (3DoF e 6DoF) até o SteamVR. Nada desta fase está
DEVICE_VERIFIED antes deste roteiro. Use o driver do fonte (ou a v0.4 na configuração padrão, como na R8 da Fase 3).
O app **não** altera firewall nem driver: as portas UDP 5555-5558 já foram liberadas na Fase 3.

Anote para cada passo: **passou / falhou / não deu para testar**, e cole o relatório (botão "Copiar relatório").

## 0. Preparação
1. Instale o IPA desta fase (o mesmo processo da Fase 3; ver `INSTALAR_NO_IPHONE.md`). Em Diagnóstico ou Sobre,
   confira o commit do build.
2. PC: SteamVR aberto, driver StormVR carregado. Rede: mesmo Wi-Fi ou Acesso Pessoal (cabo), como na Fase 3.
3. Tela inicial do app → informe o IP do PC → **Abrir rastreamento 3DoF**.

### Como ver o movimento com um só monitor
A janela do headset do SteamVR ocupa o monitor. Três formas, todas só de leitura:
- **Painel web do driver (recomendado):** o driver abre `web/stormvr_web.py` junto com o SteamVR (porta 8787, opção
  `web_autostart`). No navegador do PC, abra `http://localhost:8787`: a linha "Cabeça" mostra pacotes/s e
  yaw/pitch/roll ao vivo. Se o painel pedir PIN, use o PIN que você configurou nele.
- **Registro em texto (PowerShell, sem janela por cima):** num PowerShell do PC, rode
  `while ($true) { $t=(Invoke-RestMethod http://localhost:8787/api/state).t.head; "{0:HH:mm:ss} {1} Hz ypr={2} pos={3}" -f (Get-Date),[int]$t.rate,($t.ypr -join ','),($t.pos -join ','); Start-Sleep -Milliseconds 500 }`
  (com PIN: acrescente `?pin=SEU_PIN` à URL). Deixe esse PowerShell lado a lado com a janela do SteamVR ou numa
  segunda Área de Trabalho do Windows (Win+Ctrl+→).
- **App de configuração do driver** (`stormvr_config`): mostra yaw/pitch/roll ao vivo.
- Visual: a janela **VR View** do SteamVR (menu do SteamVR → Exibir VR View) pode ficar numa segunda Área de Trabalho
  virtual do Windows; alterne com Win+Ctrl+←/→.

Convenção dos números do driver e do app (mesma fórmula): **yaw + = virou para a esquerda, pitch + = olhou para
cima, roll + = inclinou para a esquerda.**

## 1. 3DoF (CoreMotion)
| # | Passo | Esperado |
|---|---|---|
| D1 | Escolha "Topo do celular à direita", 3DoF, **Iniciar**. Celular no headset (ou na mão, deitado em paisagem com a tela para você e o topo à direita), olhando para a frente | Tela: sensor ≈ 100 Hz, envio ≈ 100 Hz, "Recentro: aplicado (1)", socket "socket preparado"; PC: Cabeça com ~100 pacotes/s; yaw/pitch/roll ≈ 0 |
| D2 | Vire a cabeça 90° para a **esquerda**, devagar | yaw ≈ +90 no app e no PC; pitch e roll ≈ 0. Na VR View o mundo gira para a direita |
| D3 | Volte e vire 90° para a **direita** | yaw ≈ −90 |
| D4 | Olhe ≈ 45° para **cima** e depois para **baixo** | pitch ≈ +45 / −45; yaw quase sem mudar |
| D5 | Incline a cabeça (orelha **esquerda** para baixo) | roll positivo; (orelha direita para baixo) roll negativo |
| D6 | Gire 180° | yaw ≈ ±180, sem salto estranho na VR View |
| D7 | Vire para outro lado e toque **Recentralizar** | yaw volta a ≈ 0 no app e no PC; "Recentro: aplicado (2)" |
| D8 | Pare, troque para "Topo do celular à esquerda", inicie com o celular invertido no headset e repita D2–D5 | Mesmos sinais. Se o mundo ficar de cabeça para baixo, o lado escolhido está errado (anote) |
| D9 | Com o rastreamento ativo, vá para a tela inicial do iPhone e volte | Registro: "fim: app em segundo plano"; o PC mostra a cabeça parar (pose segura 5 s e depois perdida). Não há envio em segundo plano |
| D10 | Visualização estéreo de diagnóstico | Tela em paisagem com dois olhos; cubo **azul** à frente, **vermelho** à direita, **amarelo** à esquerda, **magenta** atrás, **verde** alto à frente. Virar a cabeça para a esquerda mostra o amarelo. Toque duplo recentraliza; ✕ sai |

Anote também na tela/relatório: "convenção do quaternion do CoreMotion" (esperado "aparelho → mundo (esperada)").

## 2. 6DoF (ARKit)
| # | Passo | Esperado |
|---|---|---|
| S1 | Modo 6DoF, **Iniciar**. Na primeira vez, permita a câmera | ARKit "inicializando"; Posição: "FALLBACK 3DoF … inicializando" em laranja; o PC continua recebendo a rotação |
| S2 | Mova o celular devagar num ambiente iluminado e com textura | ARKit "normal" em poucos segundos; Posição "MEDIDA pelo ARKit (pacote 6DoF)"; pacote flags=1 trackingMode=1 no relatório |
| S3 | Dê um passo (~30 cm) para a **direita**, depois para a **frente**; agache ~20 cm | App: x ≈ +0,3; z ≈ −0,3 (frente é −z); y ≈ −0,2. PC (`pos` do `/api/state`): mesmos sentidos (o driver soma a altura de 1,65 m em y) |
| S4 | Volte ao ponto inicial e toque Recentralizar | Posição volta a ≈ 0 |
| S5 | Tape a câmera traseira com a mão por 3 s | ARKit "limitado: pouca textura…"; FALLBACK 3DoF; ao destapar, volta a "MEDIDA" **sem pulo** na posição |
| S6 | Apague a luz (ou aponte para uma parede lisa) | FALLBACK 3DoF com o motivo; nada de posição congelada sendo enviada como 6DoF |
| S7 | Sacuda o celular rápido | Possível "movimento rápido demais"; volta sozinho |
| S8 | Puxe a Central de Controle / receba uma notificação de tela cheia (interrupção) e volte | Registro com "sessão interrompida" e "tentando relocalizar"; se a posição voltar com salto grande, "relocalizações absorvidas" aumenta e a pose não pula |
| S9 | Saia para a tela inicial do iPhone | Encerramento: câmera e socket fechados (registro "fim: app em segundo plano") |

## 3. Comunicação
| # | Passo | Esperado |
|---|---|---|
| C1 | Em 3DoF e 6DoF, compare "enviados" do app com os pacotes/s do PC | ~100 pacotes/s nos dois lados; erros = 0 |
| C2 | Desligue o Wi-Fi (ou tire o cabo) por 5 s e religue | Erros/“sem socket pronto” sobem e param ao voltar; o envio retoma sozinho |
| C3 | Abra "Testar conexão com o SteamVR" (Fase 3) depois de parar o rastreamento | Tela da Fase 3 igual: pacotes SINTÉTICOS marcados como tal, sem regressão |

## 4. Estabilidade e desempenho (anote os números da tela, sem metas prévias)
| # | Passo | Anotar |
|---|---|---|
| E1 | 3DoF por **5 min** | taxas, latência local média/máx., CPU, memória, térmico no início e no fim; drift de yaw olhando para a frente (quantos graus em 5 min) |
| E2 | 6DoF por **5 min** | idem + ARKit Hz, tempo em FALLBACK, relocalizações |
| E3 | 6DoF por **15 min** | idem; o estado térmico mudou? as taxas caíram? |

A latência mostrada é **local** (sensor → socket). Não é latência ponta a ponta e não deve ser relatada como tal.

## 5. Visual no SteamVR
| # | Passo | Esperado |
|---|---|---|
| V1 | Com a VR View visível (segunda Área de Trabalho), vire a cabeça | O mundo responde no mesmo sentido, sem tremedeira visível parado |
| V2 | 6DoF: aproxime-se e afaste-se de um objeto da sala do SteamVR | Paralaxe coerente com o movimento |

## O que enviar de volta
O relatório copiado de cada modo (3DoF e 6DoF), a tabela acima preenchida e, se possível, algumas linhas do
registro do PowerShell (§0) durante D2–D5 e S3.
