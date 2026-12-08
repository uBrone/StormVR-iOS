# StormVR iOS: o que é 100% original e o que foi inventado

Revisão completa da Fase 10 (2026-12-05 a 2026-12-08). Cada setor do iOS foi comparado linha a linha com o app
Android (`Source/android`). Os detalhes, com commits e função do original, estão em
[`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md).

**Como ler:**
- **Original**: a mesma regra, os mesmos números e os mesmos textos do Android.
- **Inventado e corrigido**: o iOS fazia diferente sem que isso tivesse sido combinado. Já voltou ao original.
- **Adaptação**: o iPhone não permite fazer igual. A função é a mesma, por outro meio, e está registrada.

**Ainda nada disto foi testado no aparelho com o óculos.** A revisão foi feita no código. Os testes estão no
[`PHASE_8_CHECKLIST.md`](testes/PHASE_8_CHECKLIST.md) e no `REGISTRO_DO_PORT.md` §5.

## Resumo por setor

| Setor | Original | Inventado e corrigido | Adaptação ao iOS |
|---|---|---|---|
| Cabeça (3DoF, 6DoF, recentro, previsão, extras) | Regras, filtros, recentro e previsão | Salto do 6DoF absorvido, taxa 20–500 Hz, centro óptico da câmera (279d574) | Suavização 6DoF por tempo; posição expira em 0,15 s sem quadro; câmera sem ARKit no 3DoF |
| Mãos (MediaPipe, pinça, filtros, mira) | Modelo, pinça (< 0,40 liga, 0,46–0,58 solta), One Euro, anatomia, mira | Segurar 0,6 s, bolas menores, telona a 2,5 m, margem "grudenta" (6067b9b); desenho em linhas finas (2bb9ebc) | Previsão a ~60 Hz junto do envio |
| Mãos → SteamVR (KBH1) | Pacote, conta e intervalo de 16 ms | — | — |
| Sala VR (lógica) | Telona, barra, cliques, teclado, gamepad, dedos | Entrava pela tela Moonlight (88b51f0); menu "Modo PC" próprio do iOS (d0cfd88) | Botão Voltar no canto; navegador `WKWebView` |
| Sala VR (desenho) | Mão, cenário, lasers, telona, barra, teclado | Cenário em grade, lasers com outras cores e só um visível, telona e barra com outras cores (12-07/08) | — |
| Celular como controle | Pacote, eixos, botões na tela, editor, 6DoF pela câmera (`ArPose6`) e pelas bolinhas | "≡" parava a transmissão; "Recentralizar" por cima do controle; tela de configuração própria; envio a todos os IPs (18b8551, 786c44f) | ARKit no lugar do ARCore; sem botões de volume (L-07); sem S Pen |
| Controles ESP32 e reenvio ao PC | Hub, portas, pacotes Wi-Fi e Bluetooth | Reenvio Bluetooth só ligava ao mexer na chave (984b616) | — |
| Gamepad | Tabela de botões, Start 2x, d-pad | — | Mapeamento fica com o iOS (Ajustes › Controle de Jogo) |
| StormSaber | Regras do jogo, músicas, dedos como sabres | Fundo de cabeça para baixo, sem o brilho da barra do cubo, sem a fonte Gugi, resultado com cubos atrás, paredes girando com a cabeça (4e6959b) | Botão "Importar…" no jogo avulso; desenho da telona a 30 qps |
| Streaming (Moonlight) | Sessão, padrões, pedido de quadro, gamepad → Xbox, mouse | Qualidade com 1600×900, só 30/60 fps, bitrate livre; faltavam os botões da telona por controle e do gamepad (59add91) | Sem AV1 |
| Ajustes | Abas e cartões do `SettingsActivity` | Headset com lente/IPD e taxa; Controles com "Escutar", "Trocar mãos" e status; Ajustes › Moonlight com opções (59add91) | Diagnóstico e Sobre a mais |

## O que funciona diferente no uso

- **Tela apagada e segundo plano (L-05).** No Android o rastreamento, o modo controle e o reenvio dos controles Bluetooth
  continuam com a tela apagada (serviço em primeiro plano). O iOS suspende o app: é preciso deixá-lo aberto e com a tela
  ligada. É a diferença de uso mais importante.
- **Navegador da telona (L-01, L-08).** É uma página capturada como imagem, com cliques por JavaScript, e não uma tela
  virtual. Algumas páginas podem se comportar diferente.
- **Mapear gamepad.** Fica nos Ajustes do iPhone (Controle de Jogo), não numa tela do app.
- **Músicas do StormSaber.** Ficam no app Arquivos; o jogo avulso tem "Importar…".
- **Câmera das mãos (L-26).** A imagem chega em 640×360, não 640×480.
- **Desparear pelo celular (L-21).** O Apollo e o Sunshine não aceitam; o app manda fazer pelo painel do PC.
- **A mais no iOS:** as telas Diagnóstico e Sobre e licenças.

## O que não existe no iPhone

Apps do Android dentro da Sala (L-02), root e Shizuku (L-03), S Pen (L-04), botões de volume como botões (L-07), AV1
(L-10) e a busca de PCs do driver v0.4 por broadcast, cujo código não foi publicado (L-20). O comando de calibrar o ESP32
existe no original, mas nada no app o chama, então não foi portado.

## Perguntas para o autor

Estão em [`PARA_O_AUTOR.md`](PARA_O_AUTOR.md) §5, para colar no PR #18:
1. Fechar a mão às vezes vira pinça no Android?
2. O "Centrar" deveria trazer a telona de volta?
3. A telona balança ao arrastar?
4. As mãos ficam piores dentro da sala?
5. O ponto do laser sobre o teclado fica atrás ou na frente?
6. Segurar X ou L1/R1 no gamepad repete a ação?
7. As paredes do StormSaber deveriam girar com a cabeça?

## O que falta

- Testes no iPhone com o óculos (roteiro de repetição no `PHASE_8_CHECKLIST.md`).
- A parte física da Fase 10: medição, Instruments, temperatura.
