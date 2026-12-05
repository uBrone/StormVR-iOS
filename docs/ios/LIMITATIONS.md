# StormVR iOS — Limitações reais e alternativas

> Fase 1 (2026-12-03). Cada limitação traz a **causa**, o **impacto** no StormVR, a **alternativa legítima** (APIs públicas, sem jailbreak) e o **grau de equivalência**: Total, Parcial ou Nenhuma. Quando não há equivalência, isso é dito explicitamente.
> Itens marcados **[D]** precisam ser confirmados no iPhone SE 2020; **[I]** é inferência ainda não verificada.

## Resumo

| ID | Limitação | Funcionalidades afetadas | Equivalência |
|---|---|---|---|
| L-01 | Sem VirtualDisplay/Presentation | F-UI-01, F-UI-02, F-ML-12, F-SAB-04 | Parcial (outra arquitetura) |
| L-02 | Não é possível rodar outros apps dentro do StormVR | F-AND-01 | Nenhuma |
| L-03 | Sem root/Shizuku/shell privilegiado | F-AND-02 | Nenhuma |
| L-04 | Sem S Pen | F-CTL-11 | Nenhuma |
| L-05 | Sem execução contínua em segundo plano | F-PC-01, F-CTL-02, F-AND-03 | Parcial |
| L-06 | Recepção de broadcast/multicast UDP restrita | F-CTL-03 | Parcial |
| L-07 | Botões de volume não interceptáveis | F-CTL-06 | Parcial/frágil |
| L-08 | WKWebView: sem toque sintético nem captura direta para GPU | F-UI-01, F-VR-13, F-HT-05 | Parcial |
| L-09 | Restrições de sideload (7 dias, 3 apps, sem entitlements) | Todas | — |
| L-10 | Sem decodificação AV1 por hardware no A13 | F-ML-06 | Parcial (H.264/HEVC) |
| L-11 | AVFoundation não decodifica Ogg Vorbis | F-SAB-03 | Total, com biblioteca |
| L-12 | Permissão de Rede Local obrigatória | Toda a rede LAN | Total (com o aviso ao usuário) |
| L-13 | Câmera exclusiva do ARKit, formatos fixos | F-HT-01 | Total, com redução de escala |
| L-14 | Hardware do iPhone SE 2020 (tela, RAM, térmica) | Todo o app | — (medir) |
| L-15 | DPI físico não exposto pela API | F-VR-01 | Total (tabela por modelo) |
| L-16 | Pastas de arquivos diferentes do Android | F-SAB-01 | Total (app Arquivos) |
| L-17 | Taxa de atualização do barômetro | F-VR-07 | Parcial |
| L-18 | Sem acesso ao endereço MAC/ao `requestMtu` em BLE | F-CTL-01 | Total |
| L-19 | Driver v0.4 com agente de autorização (risco externo, não do iOS) | F-PC-*, F-CTL-* com driver v0.4 | Total com o driver do fonte; v0.4 na configuração padrão: Total, sem autorização (R8, DEVICE_VERIFIED); com o agente instalado: não testado |
| L-20 | Busca automática de PCs da v0.4 (broadcast) sem fonte publicado | F-ML-03 (parte v0.4), V04-02 | Contornada: busca mDNS do Apollo (`_nvstream._tcp`) + IP manual; broadcast da v0.4 não portado |
| L-21 | Apollo 0.4.6 e Sunshine não implementam `/unpair` (HTTP 404) | F-ML-02 (desparear pelo celular) | EXTERNAL_LIMITATION: o app não apaga nada no 404 e guia ao painel (Pareamento por PIN > Gerenciamento de Dispositivos); "Apagar só neste celular" é ação separada |
| L-22 | Teste automatizado do Keychain não roda no CI | Identidade de pareamento (F-ML-02) | Limitação do ambiente de testes; evidência só indireta no aparelho |
| L-23 | TCP bloqueado entre clientes na rede Wi-Fi de visitantes [I] | Moonlight/Apollo nessa rede (F-ML-*) | Provável restrição externa, não comprovada; o cabo USB e outras redes funcionam |
| L-24 | Latência ponta a ponta da cabeça não medida | F-PC-01, F-PC-03 | Só a latência LOCAL (sensor → socket) é medida; ponta a ponta exige instrumento externo (câmera rápida ou fotodiodo) |
| L-25 | Protocolo sem bandeira de "pose inválida" | F-PC-03 | Total: sem posição medida o app envia flags 0 (3DoF), como o Android; o driver segura a última pose 5 s (`head_hold`) após o fim do envio |
| L-26 | Imagem de inferência 640×360 (ARKit 1280×720 reduzido), não 640×480 | F-HT-01, F-HT-02 | Parcial: o ARKit não expõe 640×480; os intrínsecos são escalados, a profundidade por escala não muda; calibrar `handScale` com régua |
| L-27 | Câmera do 3DoF sem intrínsecos em alguns aparelhos | F-HT-11 | Contornada: estimados pelo campo de visão do formato (a tela mostra qual fonte foi usada) |

---

### L-01 — Sem VirtualDisplay + Presentation
- **Causa:** o iOS não permite criar displays virtuais para renderizar uma hierarquia de views numa superfície arbitrária. O original usa `DisplayManager.createVirtualDisplay` + `Presentation` (`VrRoomActivity.kt:790-888`) para jogar WebView, TV, Moonlight, StormSaber e Apps numa `SurfaceTexture` OES.
- **Alternativa:** cada conteúdo renderiza **direto** em `MTLTexture`:
  - Moonlight: VideoToolbox → `CVMetalTextureCache`, sem cópia. É até melhor que o original, porque tira um salto de composição.
  - Painéis nativos (TV, menus, StormSaber): Core Graphics/Core Text → textura, ou Metal direto.
  - Navegador: ver L-08.
- **Equivalência:** Parcial. O resultado é o mesmo para o usuário, mas a arquitetura é diferente e o navegador fica limitado.

### L-02 — Rodar outros apps dentro do StormVR
- **Causa:** o sandbox do iOS impede abrir outro app num display virtual, capturar a tela dele (a ReplayKit só permite a do próprio app ou a do sistema inteiro, com consentimento e sem injeção de entrada) e injetar entradas.
- **Alternativa:** sites e PWAs no navegador VR; apps do PC via Moonlight/Apollo; atalhos para apps iOS via URL scheme, que **saem** da VR.
- **Equivalência:** Nenhuma.

### L-03 — Root, Shizuku e shell privilegiado
- **Causa:** requisito do projeto (sem jailbreak) e o modelo de segurança do iOS.
- **Alternativa:** nenhuma. As funções que dependiam disso (AppLauncher com injeção) não existem no iOS.
- **Equivalência:** Nenhuma.

### L-04 — S Pen
- **Causa:** o SDK Samsung S Pen Remote é proprietário e exclusivo da Samsung.
- **Alternativa:** Apple Pencil não se aplica (o iPhone não suporta). Usar ESP32, outro celular em modo controle ou gamepad.
- **Equivalência:** Nenhuma.

### L-05 — Execução contínua em segundo plano
- **Causa:** o iOS suspende apps em segundo plano. Não há "foreground service" equivalente ao `PoseService`/`KeepAliveService`. Os modos de background permitidos (áudio, localização, VoIP, `bluetooth-central`) não cobrem enviar a pose de sensores por UDP a 120 Hz, e usá-los para isso fere as diretrizes. Num app de sideload isso não passa por revisão, mas continua frágil.
- **Impacto:** o "Rastreamento (SteamVR)" 3DoF e o relay BLE→PC só funcionam com o app **aberto**.
- **Alternativa:** tela "Rastreamento" em primeiro plano com `UIApplication.isIdleTimerDisabled = true`, um overlay preto, brilho reduzido via `UIScreen.brightness` (o SE 2020 tem LCD, então um fundo preto sozinho economiza pouco) e aviso ao usuário. `bluetooth-central` permite manter a conexão BLE em segundo plano, mas sem garantia de taxa.
- **Equivalência:** Parcial.

### L-06 — Recepção de broadcast/multicast UDP
- **Causa:** desde o iOS 14, enviar ou receber broadcast/multicast exige o entitlement `com.apple.developer.networking.multicast`, concedido pela Apple mediante solicitação e **indisponível para Apple ID gratuito** no sideload. O ESP32 envia por broadcast quando `PC_IP` está vazio (`esp32_firmware/src/main.cpp:138-142`).
- **Alternativa:**
  - configurar no ESP32 o IP do iPhone/PC (unicast), que funciona com a permissão de Rede Local;
  - conectar o ESP32 ao iPhone por **BLE** (caminho principal no original para a sala VR);
  - outro celular em modo controle envia por unicast ao IP do iPhone (já é o comportamento do Android).
- **Equivalência:** Parcial. Unicast tem paridade; broadcast, não.

### L-07 — Botões de volume
- **Causa:** não há API pública para interceptar os botões físicos de volume.
- **Alternativa:** botões na tela. O contorno conhecido (observar `AVAudioSession.outputVolume` + `MPVolumeView` oculto) é frágil, altera o volume do sistema e pode deixar de funcionar entre versões do iOS. Pode ser oferecido como opção "experimental".
- **Equivalência:** Parcial e frágil.

### L-08 — WKWebView na VR
- **Causa:**
  1. Não existe API pública para enviar toques sintéticos (`UITouch`) a um `WKWebView`.
  2. O conteúdo é composto fora do processo do app (processo WebContent), e capturar a imagem para a GPU exige `takeSnapshot(with:)` (assíncrono e lento) ou `CALayer.render(in:)`/`drawHierarchy` (custo de CPU; vídeo e WebGL podem sair em branco **[D]**).
- **Alternativa:**
  - Entrada: injeção JavaScript (`PointerEvent`/`MouseEvent`/`TouchEvent` sintéticos via `evaluateJavaScript`, `element.focus()`, `execCommand('insertText')`, `window.scrollBy`). A ponte `VR.onFocus` (`HOOK_JS`) vira `WKScriptMessageHandler`. Eventos sintéticos têm `isTrusted = false`, e alguns sites ignoram isso (por exemplo, ao exigir gesto do usuário para tocar mídia; isso é mitigado com `mediaTypesRequiringUserActionForPlayback = []`).
  - Imagem: protótipo comparando (a) `drawHierarchy(in:afterScreenUpdates:false)` numa janela fora da tela, (b) `takeSnapshot` e (c) mostrar o `WKWebView` **real** na tela no modo "tela cheia" (F-VR-10, que tem equivalência total). Medir FPS e latência.
- **Equivalência:** Parcial. O modo tela cheia é total; o navegador dentro da VR depende da medição.
- **Fase 8 (implementado, falta medir no aparelho):** opção (b). O `WKWebView` fica na janela atrás da cena Metal, `takeSnapshot` a ~12 Hz, conversão para NV12 BT.709 (vImage) e a mesma textura do vídeo. Entrada por JavaScript, com arrastar = rolar e foco em campo = teclado da sala. FPS e latência da captura: PENDING (Fase 10).

### L-09 — Sideload sem conta paga
- **Causa:** com Apple ID gratuito, o certificado de desenvolvimento vale **7 dias**; há limite de **3 apps** ativos e de 10 App IDs por semana. Entitlements especiais (multicast, `increased-memory-limit`, `extended-virtual-addressing`) não estão disponíveis. Com conta paga de desenvolvedor, o certificado vale 1 ano e alguns entitlements podem ser habilitados.
- **Alternativa:** SideStore (reassinatura automática pela rede) ou Sideloadly (reassinatura manual). O app não depende de entitlements especiais.
- **Equivalência:** — (restrição de distribuição).

### L-10 — AV1
- **Causa:** o A13 não tem decodificador AV1 por hardware **[I]**. O original só anuncia AV1 quando `isAv1Supported()` (`MoonlightSession.java:57`).
- **Alternativa:** anunciar só H.264 e HEVC, usando `VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)` em tempo de execução, igual à lógica do original.
- **Equivalência:** Parcial (HEVC cobre o caso de uso).

### L-11 — Ogg Vorbis (`.egg`/`.ogg` dos mapas)
- **Causa:** o AVFoundation não decodifica Ogg Vorbis; o `MediaPlayer` do Android decodifica.
- **Alternativa (adotada na Fase 8):** stb_vorbis 1.25 (domínio público/MIT, um arquivo C em `StormStreaming/Native/third_party`), decodificando para PCM e tocando com `AVAudioEngine`. Substitui a ideia inicial de `libogg` + `libvorbis`.
- **Equivalência:** Total (implementada; falta ouvir no aparelho).

### L-12 — Permissão de Rede Local
- **Causa:** o iOS 14+ pede consentimento para tráfego na LAN. Exige `NSLocalNetworkUsageDescription` (e `NSBonjourServices`, se houver mDNS).
- **Alternativa:** pedir a permissão logo no primeiro uso, com explicação; detectar a recusa e orientar o usuário.
- **Equivalência:** Total.

### L-13 — Câmera sob o ARKit
- **Causa:** enquanto o ARKit roda, ele é o dono da câmera; os formatos são os de `ARWorldTrackingConfiguration.supportedVideoFormats` (não há 640×480 de CPU como no ARCore).
- **Alternativa:** reduzir a escala na conversão para o MediaPipe (que de qualquer forma redimensiona para a entrada do modelo), escolher o menor formato a 60 fps e reaproveitar buffers.
- **Equivalência:** Total.

### L-14 — Hardware do iPhone SE 2020
- **Fatos:**
  - tela LCD de 4,7" com **1334×750** a 326 ppi e 60 Hz, ou seja, **667×750 por olho** (resolução baixa para VR; o original foi pensado para telas maiores);
  - A13 Bionic;
  - 3 GB de RAM [I: valor público, não verificado no aparelho];
  - 1 câmera traseira de 12 MP, sem LiDAR;
  - barômetro presente;
  - botão Home físico.
- **Impacto:** ARKit + MediaPipe (GPU) + VideoToolbox HEVC + Metal estéreo + rede ao mesmo tempo é o **principal risco térmico e de desempenho** (R1). Não há medições: devem ser feitas na Fase 10 (ver `TEST_PLAN.md`).
- **Alternativa:** modo leve, limite de FPS das mãos, auto-tune do delegate, desligar subsistemas não usados, observar `ProcessInfo.thermalState` e reduzir a carga em `.serious`.
- **Equivalência:** — (depende da medição).

### L-15 — DPI físico
- **Causa:** o iOS não expõe `xdpi`. A separação em mm (`updateSepFrac`, `VrRenderer.kt:231-235`) precisa do ppi real.
- **Alternativa:** tabela por identificador de modelo (`utsname.machine`; iPhone12,8 = SE 2020 = 326 ppi), com campo de calibração manual.
- **Equivalência:** Total.

### L-16 — Arquivos
- **Causa:** não existe `Android/data/<pkg>/files`.
- **Alternativa:** `Documents/Playlists` exposto no app Arquivos (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`), mais importação por seletor de documentos e "Abrir com".
- **Equivalência:** Total.

### L-17 — Barômetro
- **Causa:** o `CMAltimeter.relativeAltitude` entrega cerca de 1 atualização por segundo **[I]**. O Android usa `SENSOR_DELAY_GAME`.
- **Alternativa:** manter os filtros do original. Avaliar o `CMAbsoluteAltitudeData` (iOS 15+), sem expectativa de taxa maior.
- **Equivalência:** Parcial (resposta mais lenta ao agachar).

### L-18 — BLE
- **Causa:** o iOS não expõe o endereço MAC (só um UUID opaco por aparelho) e não tem `requestMtu`.
- **Alternativa:** identificar o ESP32 pelo nome anunciado (`StormVR-Ctl-R/L`) e pelo UUID; o MTU é negociado automaticamente e o pacote de 18 B cabe no mínimo de 20.
- **Equivalência:** Total.

### L-19 — Driver da release v0.4 com agente de autorização (risco, não é limitação do iOS)
- **Causa:** o pacote do driver da release v0.4 traz `stormvr_agent.exe`, cujas strings indicam uma autorização de aparelhos (`authok`/`authno`/`authwait`, `authorized.txt`, `STORMVR_BLOCKED`). O código-fonte disso não foi publicado (`AUDIT.md` §19).
- **Efeito possível:** um cliente que só fala o protocolo publicado (o porte iOS) pode ser recusado pelo driver v0.4 [I, não testado].
- **Alternativa legítima:** usar o driver compilado a partir de `Source/pc_driver` (sem o agente), obter do autor o fonte da v0.4 ou autorizar a análise do binário. Implementar o protocolo a partir das strings seria inventá-lo, o que é vedado.
- **Investigação da Fase 3 (2026-12-04), só leitura de strings, sem executar nem descompilar** (asset público `driver.stormvr.para.pc.zip` da release v0.4):
  - `driver_stormvr.dll` (v0.4) tem a opção **`ctl_require_auth`** e as strings `\authorized.txt` e `STORMVR_BLOCKED` — além das mesmas mensagens do fonte (`Pose da cabeca: recebendo de %s`, `Maos rastreadas: recebendo de %s`, `Controle %s (%s) ocupa a mao %s`) **[V]**;
  - `stormvr_agent.exe` mostra ao dono do PC a pergunta **"StormVR - permitir controle?"**: "… quer funcionar como CONTROLE deste PC no StormVR. Foi um celular com o StormVR antigo (sem busca automatica) mandando controle para este PC. … Se foi voce que pediu no celular, clique em Sim (so pergunto esta vez)." **[V]**;
  - conclusão: a autorização da v0.4 é um **consentimento do dono do PC**, pedido numa janela do Windows, e as strings só falam de **controle**. Se cabeça e mãos também passam por ela é **[I]** — o roteiro `PHASE_3_DEVICE_TEST.md` A.4 verifica isso;
  - o app iOS **não** contorna nem imita o agente: com o driver v0.4, o usuário autoriza o próprio iPhone clicando em **Sim** nessa janela (mecanismo previsto pelo autor). O protocolo de busca/autorização em JSON (`{"stormvr":1,"t":…}`) continua sem fonte e **não** foi implementado.
- **Teste físico (R8, 2026-12-04, `PHASE_3_REVIEW_DEVICE_RESULTS.md`):** com a v0.4 instalada (DLL `C3B2F6B0…`) e o agente **não** instalado, cabeça, mãos e os dois controles foram aceitos, com `SET_MODE` nos controles e **nenhuma pergunta**. O zip da v0.4 não traz `driver.vrdrivermanifest` nem `resources/` (foram copiados do driver anterior). O driver anterior foi restaurado e conferido por hash.
- **Equivalência:** com o driver do fonte publicado, Total; com a v0.4 na configuração padrão, Total (DEVICE_VERIFIED); com o agente instalado ou `ctl_require_auth` ligado, não testado (o caminho previsto é o clique "Sim" no PC).

### L-20 — Busca automática de PCs da v0.4
- **Causa:** o APK v0.4 tem `net/Discovery` e `moonlight/PcDiscovery` (busca automática por broadcast UDP), mas o código-fonte não foi publicado (`AUDIT.md` §19). Além disso, receber broadcast/multicast no iOS exige o entitlement `com.apple.developer.networking.multicast` (L-06), que o sideload com conta gratuita não concede.
- **Situação (revisão da Fase 3):**
  - Implementada a busca mDNS `_nvstream._tcp` com `NWBrowser` (`PCDiscovery.swift`). O Apollo e o Sunshine anunciam esse serviço [V].
  - Usa `NSBonjourServices` e a permissão de Rede Local, sem o entitlement de multicast.
  - O IP manual continua, inclusive `IP:porta`.
  - O broadcast/agente da v0.4 **não** foi portado.
- **Equivalência:** Contornada. Encontra o PC pelo Apollo, não pelo agente da v0.4. DEVICE_VERIFIED pelo Acesso Pessoal USB com Apple ID gratuito (R5b). **PENDING:** Wi-Fi doméstico (R5a, P3-1) e recuperação automática após -65569 observada no aparelho (R5c, P3-2; só BUILD_VERIFIED).

### L-21 — Apollo não aceita desparear pelo celular
- **Evidência (2026-12-04):** Apollo 0.4.6 responde **404** a `GET http://<PC>:47989/unpair` (testado no PC do usuário), enquanto `serverinfo` responde 200. O app Android original faz a mesma chamada (`NvHTTP.unpair`, `NvHTTP.java:809-811`), então o comportamento é o mesmo nos dois.
- **Consequência:** "Desparear" no celular apaga o certificado fixado aqui, mas o Apollo continua lembrando do aparelho até ele ser removido no painel web (`https://localhost:47990`).
- **Causa [V]:** o Apollo 0.4.6 e o Sunshine atual não têm a rota `unpair` para o cliente; só a API administrativa do painel (`/api/clients/unpair`, com login). O Moonlight oficial também recebe 404 e não despareia (`PcView.doUnpair`).
- **Tratamento (revisão da Fase 3):**
  - "Desparear no PC" confere o estado antes e depois.
  - No 404, **não apaga nada** e mostra o caminho no painel: Pareamento por PIN > Gerenciamento de Dispositivos.
  - "Apagar pareamento só neste celular" é uma ação separada, com confirmação.
  - Não se usam credenciais do painel.
- **Equivalência:** EXTERNAL_LIMITATION. Tratamento DEVICE_VERIFIED (R4, `PHASE_3_REVIEW_DEVICE_RESULTS.md`).

### L-22 — Teste do Keychain fora do CI
- **Causa:** o bundle de testes roda sem app hospedeiro no simulador do CI, e o acesso ao Keychain falha nesse ambiente. O teste é pulado, com a mensagem "NÃO EXECUTADO".
- **Evidência no aparelho:** só indireta. O pareamento persistiu depois de atualizar o IPA e de fechar o app.
- **Estado:** limitação do ambiente de testes automatizados. **Não** está validada por teste dedicado (P3-5).

### L-23 — TCP na rede Wi-Fi de visitantes [I]
- **Observação (2026-12-04):** na rede de visitantes, o UDP do iPhone chegava ao driver, mas o Moonlight para o Apollo dava "Tempo esgotado: sem conexão em 3s". Um monitor de conexões no PC não viu nenhum TCP do iPhone. No PC, o Apollo escutava em 0.0.0.0 e o firewall liberava a entrada.
- **Inferência:** a rede isola clientes para TCP. **Não comprovada**, porque não há acesso ao roteador (P3-6).
- **Alternativa:** Acesso Pessoal por cabo USB (DEVICE_VERIFIED) ou outra rede Wi-Fi.

---

### L-24 — Latência ponta a ponta da cabeça (Fase 4)
- **Causa:** medir do movimento real até o fóton na tela do PC/headset exige um instrumento externo (câmera de alta velocidade filmando celular e tela, ou fotodiodo). O app só enxerga o próprio lado.
- **Impacto:** a tela e o relatório mostram só a latência LOCAL (instante da amostra do sensor → pacote entregue ao socket). Não há afirmação sobre a latência total.
- **Alternativa:** metodologia externa numa fase de validação (Fase 10).

### L-25 — Protocolo sem "pose inválida" (Fase 4)
- **Causa:** `KbtHeadPacket` (protocol.h, original, não alterado) não tem campo de validade; o driver mantém a última pose por `head_hold` (5 s).
- **Impacto:** quando o ARKit perde o rastreamento, o app não pode marcar a posição como inválida; ele envia flags 0 (só rotação), exatamente como o Android. Ao parar o envio, o SteamVR ainda mostra a última pose por até 5 s.
- **Confirmado no aparelho (Fase 4, S5):** ao tapar e destapar a câmera, a cabeça pula para a origem e volta no SteamVR (o driver usa `usePos = false` sem `POS`). O Android tem o mesmo comportamento.
- **Alternativa:** nenhuma sem alterar o protocolo ou o driver (fora do escopo; exigiria autorização). Segurar a última posição como 6DoF violaria "não apresentar dado antigo como 6DoF". **Decisão do usuário (2026-12-04): manter como está (opção 1).**

---

## Pendências explícitas do encerramento da Fase 3

Referência estável: commit **3440e0b**, build 8, CI **47335455197**, tag `v0.2.0-ios-phase3`, IPA `artifacts/phase3-final/StormVR-3440e0b-unsigned.ipa` (SHA-256 `0e542e802e1b1b71b9d18a04cd63bea75a562157e23e36b30baa8dfda74c25e0`). **Nenhuma pendência abaixo está resolvida ou validada fisicamente.**

| # | Pendência | Estado (não resolvida, não validada fisicamente) | Referência |
|---|---|---|---|
| P3-1 | **R5a:** descoberta Bonjour (`_nvstream._tcp`) pelo Wi-Fi doméstico | PENDING. Validada só pelo Acesso Pessoal USB (R5b). Se falhar, vira limitação; o cadastro por IP continua | `PHASE_3_REVIEW_DEVICE_RESULTS.md` R5 |
| P3-2 | **R5c:** recuperação automática da busca após `DefunctConnection` (-65569) | BUILD_VERIFIED (CI 47335455197). O erro foi visto no aparelho em c6fd26c, mas não se repetiu no reteste com 3440e0b: **recuperação não observada fisicamente** | `PHASE_3_REVIEW_DEVICE_RESULTS.md` R5 |
| P3-3 | **Driver v0.4** com o agente instalado e autorização obrigatória (`ctl_require_auth`) | PENDING. Só a configuração padrão foi testada (R8: aceitou sem autorização). O app não contorna nem imita o agente | L-19 |
| P3-4 | **Sunshine:** validação física | PENDING, prevista para a **Fase 9**. Compatível só pela leitura do código | Fase 9 |
| P3-5 | **Keychain:** o teste automatizado continua pulado no CI (bundle de testes sem app hospedeiro) | Limitação do ambiente de testes automatizados. No aparelho só há evidência indireta: o pareamento persistiu após atualizar o IPA e fechar o app | L-22 |
| P3-6 | **TCP na rede Wi-Fi de visitantes:** o UDP chegava ao PC, mas nenhum TCP chegava ao Apollo | Provável restrição externa (isolamento de clientes), **não comprovada** | L-23 |

---

## Itens que **não** são limitações (verificados)
- **Bluetooth Classic/SPP:** o original **não** usa; o ESP32 é BLE GATT (`BleController.kt:123-186`). Nada de MFi.
- **MediaPipe no iOS:** existe SDK oficial (SPM, iOS 15+, delegate GPU), consultado em 2026-12-03.
- **Licença AGPL-3.0** (arquivo `LICENSE`; o README do upstream diz GPL-3.0): incompatível com a App Store, mas o projeto é distribuído por sideload. Não há conflito, desde que o código-fonte correspondente seja oferecido a quem receber o app. O moonlight-common-c é GPL-3.0, compatível com a AGPL-3.0 (seção 13 de ambas).
- **Joy-Cons:** suportados pelo GameController no iOS 16+ **[I]**.
- **Decodificação H.264/HEVC por hardware:** disponível no A13.
