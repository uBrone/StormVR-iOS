# Fase 6 — Streaming de vídeo e áudio (Moonlight/Apollo): relatório

Data: 2026-12-04. Autorizada pelo usuário. Estado: **ENCERRADA COM RESSALVAS pelo usuário** (referência: commit 030cfe7, build 0.1.0 (20)); pendentes P6-2..P6-5.

## 1. Implementado
- **Ponte C** (`StormStreaming/Native/StormStream.c`): `LiStartConnection` com os mesmos parâmetros do `MoonBridge`
  do Android (H.264 + HEVC se houver hardware, Rec. 709 limitado, estéreo, `ENCFLG_ALL`, chave/IV de entrada remota
  como no `NvConnection`), Opus multistream decodificado em C, quadros Annex B para o Swift, entradas.
- **Vídeo** (`StreamVideoDecoder`): VideoToolbox por hardware; `CVPixelBuffer` 4:2:0 compatível com Metal (base da
  TV da Sala VR na Fase 7); pede IDR quando falta parâmetro ou a sessão é invalidada.
- **Áudio** (`StreamAudioPlayer`): AVAudioEngine; anel de PCM com alvo ~20 ms e teto ~60 ms.
- **Sessão** (`StreamSession`): porte do `NvConnection.startApp` (launch/resume/fechar o app anterior, mensagens
  470/525/599, app "só entrada"), rede local pela sub-rede (pacote 1392) ou automática, keep-alive de IDR a cada
  1,2 s (`MoonlightSession`), "Encerrar sessão" (cancel) e "Só sair".
- **Entradas** (`StreamMouse`): porte 1:1 do `MoonMouse` (absoluto, touchpad, toque nativo com volta ao absoluto).
- **Tela**: toque num app → tela cheia em paisagem (lado do headset), menu ■ (encerrar, sair, mouse, estatísticas,
  copiar relatório); opções de resolução, qps, bitrate, preencher tela, áudio no PC, mouse (chaves do Android).

## 2. Diferenças em relação ao Android
- AV1 não é oferecido (decodificação AV1 por hardware só existe em aparelhos recentes; o SE 2 não tem).
- Sem "Mapear gamepad" e sem gamepad → PC (`MoonPad`): ficam para a fase dos controles (P6-4).
- Ao ir para o segundo plano a transmissão é desconectada (o app continua no PC), como sair da Activity no Android.

## 3. Testes e CI
- CI **47404247121** (**b631e09**): **sucesso**, **181 testes, 0 falhas, 1 pulado** (Keychain). Os 165 anteriores
  continuam passando; 16 novos em `StreamingTests.swift`: Annex B, decodificação real de um quadro H.264 gerado pelo
  codificador do VideoToolbox, pedido de IDR, anel de áudio, os 3 modos de mouse, decisão launch/resume/quit,
  sub-rede e padrões das preferências. Esperados montados à mão.
- Antes: 47403013923 (chave engolida por comentário) e 47403497577 (testes OK; dois erros de compilação do app).
- 433/433 originais idênticos.

## 4. IPA
`artifacts/phase6-ci-47404247121/StormVR-b631e09364aa-unsigned-ipa/StormVR-b631e09364aa-unsigned.ipa`, 25 883 047 B,
SHA-256 `086ec6eab99f1fa11166eef3c2f433aa12b88d3c03a2528083ae3e24963b53a3`; `verify_ipa.py` OK.

## 5. Pendências e roteiro curto
| # | Pendência |
|---|---|
| P6-1 | Roteiro físico curto (abaixo) |
| P6-2 | 15 min a 1080p60 HEVC sem travar; temperatura |
| P6-3 | Latência ponta a ponta (só há medidas locais: PC, chegada→decodificador, RTT) |
| P6-4 | Gamepad → PC (`MoonPad`) e mapeamento |
| P6-5 | Toque nativo no Apollo; rolagem e arrastar no touchpad |

| P6-6 | ✅ Picotes no áudio: corrigidos com reserva de ~40 ms (build 030cfe7: vídeo do YouTube por 3 min, só um picote no início). Ajuste fino da reserva fica para depois |
| P6-7 | ✅ "Encerrar sessão": corrigido e validado no build 030cfe7 (sai na hora; o Big Picture fecha no PC) |

**Resultado físico parcial (2026-12-04, build 19, b631e09, iPhone SE 2):** Desktop e Big Picture transmitidos; HEVC
1920×1080, 543/543 quadros decodificados, 0 erros, 3,5 ms por quadro; latências locais: PC 1,6 ms, chegada→
decodificador 2,7 ms, RTT 7 ms; áudio no celular e no PC ("Áudio também no PC" ligado, padrão do Android); mouse
absoluto e touchpad funcionando; "Só sair" funcionando. ~13 qps com o Desktop parado (o Apollo só envia quando a
imagem muda). Problemas: P6-6 e P6-7.

**Segundo teste (build 030cfe7, CI 47407427286, 182 testes):** vídeo do YouTube por 3 min com som no celular, um
picote só no começo; "Encerrar sessão" fechou o Big Picture no PC e voltou à lista. Validados no aparelho: vídeo HEVC,
áudio, mouse absoluto, touchpad, Desktop, Big Picture, Só sair, Encerrar sessão.

**Sessão longa (relatório do build 19):** 12 730 quadros HEVC recebidos e decodificados, 0 erros de decodificação.
Uma rajada de perda de pacotes no Wi-Fi (~1 s) derrubou quadros de vídeo e blocos de áudio; o núcleo pediu IDR e a
conexão voltou a "boa" em ~3 s, sem intervenção. Comportamento esperado do moonlight-common-c em Wi-Fi.

Roteiro: **Moonlight** → PC pareado → toque em **Desktop**.
1. Vídeo aparece em paisagem; áudio sai no celular.
2. Mouse absoluto: tocar move e clica; menu ■ → trocar para touchpad e testar mover/clicar/2 dedos.
3. Menu ■ → Mostrar estatísticas; deixar ~2 min; menu ■ → **Copiar relatório** e colar aqui.
4. Menu ■ → Só sair; abrir de novo (deve **retomar**); depois menu ■ → Encerrar sessão.
