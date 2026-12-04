# StormVR iOS — Revisão e consolidação da Fase 3

Data: 2026-12-04. Escopo: só a Fase 3. **A Fase 4 não foi iniciada.**

Legenda dos estados:
- **RESOLVED**: corrigido no código, com teste de regressão.
- **BUILD_VERIFIED**: compilou e os testes passaram no CI.
- **DEVICE_VERIFIED**: confirmado no iPhone/PC.
- **EXTERNAL_LIMITATION**: depende de software de terceiros.
- **BLOCKED**: não dá para avançar sem algo externo.
- **PENDING**: falta executar.

Marcadores de evidência: **[V]** verificado (código-fonte lido, teste executado ou observado no PC); **[I]** inferência; **[N]** não verificado.

Nada aqui é dado como resolvido só porque foi documentado. Onde a correção depende do aparelho, o estado diz isso.

Build desta revisão: CI **47323308764**, IPA `C:\Projetos\StormVR-iOS\artifacts\StormVR-c6fd26c2e51c-unsigned.ipa` (ver §14). Depois do roteiro físico: CI **47335455197**, commit 3440e0b, com duas correções achadas no aparelho.

**Resultados do roteiro físico (2026-12-04): `PHASE_3_REVIEW_DEVICE_RESULTS.md`.**

---

## Resumo

| # | Item | Estado |
|---|---|---|
| 1 | Rede mal identificada no Acesso Pessoal por USB | Falhou no aparelho em c6fd26c (linha geral) → corrigido em 3440e0b · **DEVICE_VERIFIED** (R1) |
| 2 | Erros repetidos agrupados no registro | RESOLVED · BUILD_VERIFIED · **DEVICE_VERIFIED** (R2) |
| 3 | "Último erro" limpo após recuperação, com histórico | RESOLVED · BUILD_VERIFIED · **DEVICE_VERIFIED** (R2) |
| 4 | Estado do canal durante falhas | RESOLVED · BUILD_VERIFIED · **DEVICE_VERIFIED** (R2) |
| 5 | Histórico de sessões anteriores no relatório | RESOLVED · BUILD_VERIFIED · **DEVICE_VERIFIED** (R3, inclusive após fechar o app) |
| 6 | Mensagem enganosa do teste de Keychain pulado | RESOLVED · BUILD_VERIFIED (o teste continua pulado no CI) |
| 7 | HTTP 404 do Apollo no `/unpair` | RESOLVED (tratamento) · EXTERNAL_LIMITATION (revogação só no painel) · **DEVICE_VERIFIED** (R4) |
| A | Investigação do despareamento | Concluída (§8) |
| B | B13 — troca de certificado do servidor | **DEVICE_VERIFIED** em instância isolada do Apollo (R6); Apollo principal intocado |
| C | Driver v0.4 | **DEVICE_VERIFIED** (R8): 4 canais e `SET_MODE` nos 2 controles, sem pergunta de autorização na configuração padrão; driver anterior restaurado e conferido por hash. Com o agente instalado: não testado |
| D | Busca automática de PCs | USB **DEVICE_VERIFIED** (R5b, Apple ID gratuito); Wi-Fi de casa PENDING (R5a); erro -65569 visto no aparelho → recriação automática em 3440e0b, BUILD_VERIFIED (não reobservado) |
| E | Sunshine | Compatível pelo código (§11) · **PENDING**, sem validação física |
| F | Auditoria | 1 defeito real corrigido (recepção não rearmada); demais itens sem problema comprovado (§12) |

---

## 1. Rede mal identificada no Acesso Pessoal por USB

- **Problema:** com o PC ligado ao iPhone pelo cabo (Acesso Pessoal), a tela dizia "só dados móveis (o PC precisa estar na mesma rede Wi-Fi)". Mesmo assim o envio funcionava (A1–A4 confirmados pelo USB).
- **Causa [V]:** o `NWPathMonitor` olhava só a rota padrão do aparelho (`usesInterfaceType`). No Acesso Pessoal, a rota padrão é a rede celular. O PC fica numa interface `bridgeNNN`, cujo tipo não é `.wifi` nem `.cellular`.
- **Evidência:** relatório do teste A pelo USB (PC em 172.20.10.2, texto "só dados móveis").
- **Solução:**
  - O resumo da rede considera todas as `availableInterfaces`. `bridge*` vira "Acesso Pessoal com cliente". Funções puras: `PCLinkDiagnostics.InterfaceKind` e `networkSummary`.
  - Cada canal mostra a **rota real do socket** até o PC ("Rota até o PC: Acesso Pessoal (bridge100)"), lida de `NWConnection.currentPath`.
  - Se o IP do PC está em 172.20.10.0/28, o registro avisa que é a faixa do Acesso Pessoal.
- **Arquivos:**
  - `StormCore/PCLink/PCLinkReport.swift` (novo)
  - `StormCore/PCLink/PCLink.swift` (`route`, `pathUpdateHandler`)
  - `App/Sources/PCLinkDiagnosticsView.swift`
- **Testes:** `PCLinkReviewTests.testPersonalHotspotIsNotReportedAsCellularOnly`.
- **Resultado:** RESOLVED · BUILD_VERIFIED.
- **Validação física:** R1. O nome `bridge100` é o que o iOS usa para o Acesso Pessoal **[I]** (padrão conhecido do iOS, não lido no aparelho). Se o iOS usar outro nome, o texto cai em "interface X", e R1 mostra isso.
- **Limitações:** nenhuma conhecida.

## 2. Erros repetidos agrupados no registro

- **Problema:** no A6 o registro ficou com 180 linhas iguais ("ERRO de envio: POSIX 49").
- **Causa [V]:** cada evento virava uma linha.
- **Solução:**
  - `PCLinkLog` agrupa linhas **consecutivas** iguais numa só, com `×N` e o horário da primeira e o da última (`HH:mm:ss.SSS–HH:mm:ss.SSS … (×180)`).
  - Linhas iguais não consecutivas não se fundem, para manter a ordem dos fatos.
  - O registro fica limitado a 400 entradas e diz quantas foram descartadas.
  - O horário foi separado da mensagem (`logMessage`), porque sem isso nenhuma linha seria igual à outra.
- **Arquivos:**
  - `PCLinkReport.swift`
  - `PCLinkDiagnostics.swift` (`logLine` passa a usar `logMessage`)
  - `PCLinkDiagnosticsView.swift`
- **Testes:**
  - `testRepeatedLinesAreGroupedWithCountAndTimes`
  - `testLogIsBoundedAndSaysHowManyLinesWereDropped`
  - `testLogMessageCarriesNoTimestampAndLogLineDoes`
- **Resultado:** RESOLVED · BUILD_VERIFIED.
- **Validação física:** R2.

## 3. "Último erro" ativo depois da recuperação

- **Problema:** depois que a rede voltava e o envio funcionava, o canal continuava mostrando o erro em vermelho.
- **Causa [V]:** `lastError` só era escrito, nunca limpo.
- **Solução:** `ChannelStatus` passou a separar dois campos:
  - `activeError`: o erro **em vigor**. É limpo no primeiro envio bem-sucedido ou quando o socket volta a `pronto`.
  - `lastError`, `lastErrorAt` e `recoveredAt`: o histórico.

  A tela mostra o erro ativo em vermelho e o resolvido em cinza ("Último erro (resolvido às …)"). O relatório diz "erro EM VIGOR" ou "último erro (já resolvido) às …, recuperado às …".
- **Arquivos:** `PCLink.swift`, `PCLinkReport.swift`, `PCLinkDiagnosticsView.swift`.
- **Testes:**
  - `testActiveErrorClearsOnRecoveryButHistoryStays`
  - `testReceptionAndErrorStateRecoverAfterThePeerComesBack`: socket real, o "PC" sai e volta.
- **Resultado:** RESOLVED · BUILD_VERIFIED.
- **Validação física:** R2.

## 4. Estado do canal durante falhas

- **Problema:** durante a queda (A6), o canal mostrava "socket preparado" enquanto todos os envios falhavam.
- **Causa [V]:** um socket UDP do `NWConnection` continua `.ready` quando o `send` falha, por exemplo com POSIX 49 (interface sumiu). O estado não refletia os erros de envio.
- **Solução:**
  - `consecutiveSendErrors` mais `stateDescription`: com o socket pronto e envios falhando, o estado passa a ser "socket aberto, mas os envios estão falhando (N seguidos): <motivo>".
  - POSIX 49 (EADDRNOTAVAIL) e 50 (ENETDOWN) ganharam explicação.
- **Defeito correlato encontrado na auditoria [V]:** depois de um **erro de recepção**, o `PCLink` não voltava a chamar `receiveMessage`. Exemplo: ICMP "porta inalcançável", comum quando o SteamVR não está aberto. O canal parava de ouvir o `KbtCommand` do driver até reabrir o socket. Agora a recepção é rearmada após 0,2 s.
- **Testes:**
  - `testActiveErrorClearsOnRecoveryButHistoryStays`
  - `testReceptionAndErrorStateRecoverAfterThePeerComesBack`
- **Resultado:** RESOLVED · BUILD_VERIFIED.
- **Validação física:** R2.

## 5. Histórico de sessões no relatório copiado

- **Problema:** "Copiar relatório" só trazia a sessão atual. Nos testes A5–A8 o contexto das tentativas anteriores se perdia.
- **Solução:**
  - Ao encerrar uma sessão (Parar, sair da tela ou app em segundo plano), um resumo é salvo em `UserDefaults` (`PCLinkSessionHistory`): horário, motivo, rede, estado de cada canal e as últimas 40 linhas do registro agrupado.
  - Ficam no máximo 5 sessões.
  - O relatório lista as anteriores da mais recente para a mais antiga, sem repetir a sessão que está na tela.
  - Só entram dados que já iam no relatório: IP do PC, portas e contadores. Nenhum segredo.
- **Testes:** `testSessionHistoryIsBoundedPersistedAndNewestFirst`.
- **Resultado:** RESOLVED · BUILD_VERIFIED.
- **Validação física:** R3.

## 6. Mensagem do teste de Keychain pulado

- **Problema:** o `XCTSkip` dizia "Validado no aparelho.", mas esse teste nunca rodou em lugar nenhum.
- **Causa [V]:** o bundle de testes não tem app hospedeiro. No simulador, o Keychain devolve −34018 (`errSecMissingEntitlement`).
- **Solução:** a mensagem agora diz "NÃO EXECUTADO … Este teste não validou o Keychain; a única evidência é indireta, no aparelho (pareamento persistiu após fechar o app)". Essa evidência indireta existe: B5–B7.
- **Arquivo:** `Tests/Unit/PairingVectorTests.swift`.
- **Resultado:** RESOLVED · BUILD_VERIFIED. O teste em si **continua pulado** no CI.
- **Limitação:** para rodá-lo de verdade, o alvo de testes precisaria de um app hospedeiro. Isso compila o app inteiro (MediaPipe incluído) para o simulador; não foi feito nesta revisão, para não aumentar o custo do CI.

## 7. HTTP 404 do Apollo no `/unpair`

- **Problema:** "Desparear" mostrava "O PC não confirmou o despareamento (Endereço não encontrado no servidor: /unpair). O certificado foi apagado deste celular mesmo assim."
  - A mensagem era técnica.
  - Apagava o pareamento local sem o usuário pedir.
  - Deixava o Apollo ainda listando o aparelho.
- **Causa [V]:** o Apollo 0.4.6 **não tem** `/unpair` para o cliente (§8). Ele responde 404.
- **Solução:** "Desparear no PC" agora segue o `PcView.doUnpair` do Moonlight oficial (`NvHTTPClient.revokeThisClient`):
  1. Confere o estado pelo `serverinfo` HTTPS.
  2. Pede `/unpair`.
  3. Confere de novo.

  Os resultados possíveis estão em `NvHTTPClient.UnpairOutcome`, e os textos em `PairingGuidance`:

  | Resultado | O que o app faz |
  |---|---|
  | `revoked`: o PC confirmou | Apaga o pareamento local também |
  | `notPairedOnServer`: o PC já não reconhecia o celular | Apaga o local (já não servia) |
  | `unsupportedByServer` (404: Apollo e Sunshine) ou `stillPaired` | **Não apaga nada**. Explica que o servidor não aceita despareamento pelo celular e mostra o caminho no painel: *Pareamento por PIN > Gerenciamento de Dispositivos*, apagar o aparelho com o nome dado ao parear (o celular se apresenta como `iPhone12,8`, por exemplo) |
  | `serverCertificateChanged` | Não revoga nem apaga nada (não há canal confiável) |
  | `failed` (PC offline etc.) | Nada muda |

  Remoção local e revogação remota ficaram separadas:
  - **"Apagar pareamento só neste celular"**: ação própria, com confirmação. O texto diz que o Apollo continua listando o aparelho e que os outros PCs não são afetados.
  - **"Remover da lista"**: com pareamento salvo, pede a mesma confirmação.
- **Arquivos:**
  - `StormStreaming/Sources/Moonlight/NvHTTPClient.swift` (`PinnedTrust`, `lastTrust`, `UnpairOutcome`, `revokeThisClient`)
  - `PairingGuidance.swift` (novo)
  - `App/Sources/MoonlightViews.swift`
  - `Tests/Unit/MockApolloServer.swift`: `supportsUnpair = false` imita o 404; `removeClientsInPanel()` imita o painel
- **Testes (servidor simulado, não prova compatibilidade):**
  - `testApolloWithoutUnpairKeepsLocalPairingAndGuidesToThePanel`
  - `testUnpairIsConfirmedByTheServerBeforeClearingLocalPairing`
  - `testDeviceRemovedInPanelIsDistinguishedFromCertificateChange`
  - `testLocalForgetAffectsOnlyThatHost`
  - `testOutcomeWithoutLocalPairing`
- **Resultado:** tratamento RESOLVED · BUILD_VERIFIED. A revogação pelo celular é **EXTERNAL_LIMITATION** (L-21): o servidor não oferece.
- **Validação física:** R4.

---

## 8. Investigação do despareamento

**Por que o Apollo 0.4.6 não tem `/unpair`** [V, fonte `src/nvhttp.cpp` da tag v0.4.6]:
- As rotas do cliente (HTTP 47989 e HTTPS 47984) são `serverinfo`, `pair`, `applist`, `appasset`, `launch`, `resume` e `cancel`. Não há `unpair`.
- O mesmo vale para o Sunshine atual (tag v2026.914.233613, `src/nvhttp.cpp` linhas 1692–1712).
- A remoção de clientes existe só na **API administrativa do painel**: `POST /api/clients/unpair` e `/api/clients/unpair-all` em `confighttp.cpp`, na porta 47990. Essa API exige o login do painel.
- Os fontes não dizem por que foi removida [N]. Por isso não é afirmado aqui.

**Alternativa oficial pelo cliente:** nenhuma.
- Usar a API do painel exigiria guardar o usuário e a senha do administrador do Apollo no celular.
- O pedido proíbe isso como requisito, e seria pior para a segurança.
- Não foi implementado.

**Moonlight oficial** [V, `PcView.doUnpair`, `moonlight-android`]:
- Faz `getPairState` → `unpair()` → `getPairState`, como o StormVR iOS agora faz.
- Se o `/unpair` der 404 (`FileNotFoundException`), mostra o erro e **não** esquece o certificado.
- Ou seja, contra Apollo e Sunshine o Moonlight oficial também não despareia pelo celular.

**StormVR Android (código publicado)** [V]:
- "Remover" tira o host e apaga `cert_<ip>` localmente, sem falar com o PC.
- O despareamento remoto não existe lá.

**Forma legítima de revogar só este celular:** no PC, painel do Apollo > Pareamento por PIN > Gerenciamento de Dispositivos > lixeira no aparelho. Isso revoga só aquele certificado de cliente. O app agora guia até lá.

**A remoção local afeta outros PCs?** Não [V].
- Cada PC tem a própria chave `cert_<endereço>` no Keychain.
- A identidade do cliente (certificado e chave) é compartilhada e nenhuma ação de host a apaga.
- Teste: `testLocalForgetAffectsOnlyThatHost`, mais o B13 simulado com "outro PC" salvo.

**Pareamento falho ou cancelado deixa estado inconsistente?** O Apollo só grava o cliente depois do último passo (`pairchallenge`), e o celular só grava o certificado do PC depois do mesmo passo [V em `nvhttp.cpp` e `PairingManager.swift`]. Casos:
- **Cancelar antes do fim:** nenhum lado grava nada.
  - A sessão pendente no Apollo expira ("Pairing session expired", 408) ou é substituída na próxima tentativa (409/503 se outra estiver ativa).
  - O `bestEffortUnpair` do cliente bate em 404 no Apollo, o que é inofensivo.
- **Janela restante:** o Apollo conclui e a resposta final não chega ao celular. O PC lista o aparelho e o celular fica sem o certificado.
  - Na próxima "Parear", o `serverinfo` por HTTP diz não pareado e um novo PIN resolve.
  - A entrada antiga no painel fica duplicada até ser apagada. Isso é cosmético, mas ela continua válida para a mesma identidade.
  - **[I]** Não foi reproduzido no aparelho.
- **PIN errado (B3):**
  - O Apollo mostra "Pair success!" na página do PIN, porque só confere a assinatura depois.
  - O celular detecta o PIN errado na conferência do hash e não grava nada.
  - Observado no aparelho [V]: o celular disse "PIN incorreto" e o PC não listou o aparelho.

**Causa de "O PC não reconhece mais este celular":**
- O app mostrava isso sempre que havia certificado local e o PC dizia `PairStatus = 0`.
- No Apollo 0.4.6, um certificado de cliente desconhecido gera **401** no HTTPS [V, `nvhttp.cpp` 1685–1695, `on_verify_failed`].
- No episódio do teste, o `sunshine_state.json` do Apollo caiu para 0 aparelhos às 07:36:06, enquanto o usuário navegava no painel. Às 07:37:54 o log mostra `SSL Verification error`.
- Isso é compatível com o aparelho ter sido apagado no painel **[I]**: é a explicação mais provável, não comprovada.

O app agora distingue os dois casos pelo `lastTrust`:
- **401 com o mesmo certificado do PC:** "aparelho apagado no painel do Apollo ou estado do Apollo perdido".
- **Certificado do PC diferente:** "o certificado deste PC mudou …" (B13).

## 9. B13 — troca do certificado do servidor

**Garantias no código** [V em `NvHTTPClient`/`NWHTTPTransport`, testadas com servidor simulado]:

| Requisito | Como é garantido |
|---|---|
| Certificado novo não é aceito sozinho | O TLS só aceita uma cadeia de 1 certificado igual ao fixado. Qualquer outro dá `certificateMismatch` (`applist` falha) |
| A troca é detectada | `lastTrust = .serverCertificateChanged`, com aviso específico na lista de PCs |
| Novo pareamento possível e seguro | "Parear" usa PIN, conferência de assinatura do servidor (anti-MITM) e só então troca o certificado fixado |
| Outros PCs não são afetados | `cert_<endereço>` separado por PC. A identidade não muda |
| O app não fica preso ao certificado antigo | Desparear não apaga nada nesse caso, mas parear de novo substitui |

Teste: `testServerCertificateChangeIsDetectedNotAcceptedAndOtherHostsKeepTheirPairing`.

**Teste físico isolado, sem tocar no Apollo instalado.** O Apollo aceita um arquivo de configuração como argumento (`config.cpp:1419`). Uma **segunda instância**, com configuração, certificado, estado, credenciais e logs próprios, roda em outra porta ao lado do serviço normal.

Ensaio no PC em 2026-12-04 [V]:
- A instância subiu em 48989 (HTTP), 48984 (HTTPS), 48990 (painel) e 49010.
- O `serverinfo` dela respondeu `hostname=StormVR-B13`.
- Apagar `cacert.pem`/`cakey.pem` e reiniciá-la gerou um certificado diferente.
- O Apollo principal (47989) continuou respondendo, com o mesmo aparelho pareado.
- A instância foi encerrada no fim do ensaio.

Ficou no PC a pasta `%USERPROFILE%\StormVR-B13` (config e certificado **da instância de teste**, não do Apollo principal). Pode ser apagada depois do R6.

Para o celular falar com a instância, o app passou a aceitar `IP:porta`, como o Moonlight. O certificado fixado fica por endereço, então `IP` e `IP:48989` são PCs separados para o app. Testes:
- `testHostPortParsingLikeMoonlight`
- `testEachAddressKeepsItsOwnPinnedCertificate`

Roteiro: R6.

## 10. Driver v0.4 (prioridade)

**Método:**
- Análise **estática** de strings dos binários da release v0.4 (`driver_stormvr.dll`, `stormvr_agent.exe`), comparadas com a DLL compilada do fonte publicado.
- Sem descompilação, sem execução e sem instalação.
- O driver instalado no PC **não foi alterado**.

**O que muda em relação ao driver publicado** [V, strings que só existem na v0.4]:

| Área | Mudança na v0.4 |
|---|---|
| Autorização | Chave `ctl_require_auth` e arquivo `%APPDATA%\StormVR\authorized.txt`. Marcador `STORMVR_BLOCKED <ip>`. Memória compartilhada `Local\StormVRLive` e sinal `STORMVR_DRIVER_UP 0/1` com o agente |
| Agente | `stormvr_agent.exe`. Responde a celulares com um protocolo JSON (`{"stormvr":1,"t":…}`: `authok`, `authno`, `authwait`, `LAUNCHING`, `RUNNING`). Lê o `MachineGuid` do Windows. Pode abrir o SteamVR (`steam://rungameid/250820`). Instala-se na inicialização do Windows: `--install`/`--uninstall`, valor `StormVRAgent` em `…\CurrentVersion\Run` |
| Pergunta ao usuário | Caixa "StormVR - permitir controle?". Texto: "Foi um celular com o StormVR antigo (sem busca automatica) mandando controle para este PC. Se foi voce que pediu no celular, clique em Sim (so pergunto esta vez). Permitir?" |
| Painel | Painel web na porta 8787 (Python) |
| Portas | Mensagem "Porta invalida (%s=%d): usando %d" (portas configuráveis com validação) |
| Mensagens mantidas | "Pose da cabeca: recebendo de", "Maos rastreadas: recebendo de", "Controle %s (%s) ocupa a mao %s", "celular", "6DoF (posicao do celular)" |

**Compatibilidade (inferências [I], a confirmar em R8):**
- **Pacotes UDP:** as mensagens de recebimento e os nomes dos campos são os mesmos. Nada indica mudança de formato do `KbtPacket`, `KbtHeadPacket` ou `KbtHandPacket`. A única mudança visível é a autorização **antes** de aceitar.
- **Reconhecimento como "celular":** a string `celular` e o texto "Controle %s (%s) ocupa a mão %s" continuam.
- **`ctl_require_auth`:** o próprio texto do agente descreve o caso do iOS, um "StormVR antigo (sem busca automática)" mandando controle. O PC pergunta **uma vez** e, com "Sim", grava a autorização.
  - Esse é o caminho legítimo: **o usuário autoriza no PC**.
  - O app iOS não imita o agente nem o protocolo JSON (não há fonte publicado e seria inventar protocolo) e não tenta contornar o bloqueio.
- **Cabeça e mãos:** o texto da pergunta fala em "controle". Não dá para saber, pelas strings, se cabeça e mãos também são bloqueadas [N]. R8 verifica.
- **Comandos de retorno:** o `SET_MODE` aos controles existe no fonte. Na v0.4 não foi verificado [N]. R8 olha a evidência "confirmado pelo driver".
- **Sessões:** sem evidência de mudança [N].

**Procedimento seguro (manual, pelo usuário):** R8 traz o backup, a instalação, o teste e a restauração completa, incluindo o agente e a chave de inicialização. **Estado:** PENDING. Bloqueia nada no iOS: com o driver do fonte publicado tudo funciona (Parte A DEVICE_VERIFIED).

## 11. Busca automática de PCs

**O que o Apollo realmente usa** [V]:
- `src/platform/windows/publish.cpp` (Apollo v0.4.6) registra `_nvstream._tcp` por DNS-SD do Windows (`DnsServiceRegister`), com SRV na porta HTTP.
- No PC de teste, uma consulta mDNS crua recebeu `_nvstream._tcp.local`, com SRV 47989 e registro A com o IPv4 do PC.
- O Sunshine atual anuncia o mesmo tipo (`platform/common.h`: `SERVICE_TYPE = "_nvstream._tcp"`).
- O Moonlight procura o mesmo serviço (`MdnsDiscoveryAgent`).

**Implementação (`PCDiscovery.swift`):**
- `NWBrowser` com `.bonjour(type: "_nvstream._tcp")`.
- Para cada serviço, uma conexão TCP curta resolve o IP e a porta, lidos de `currentPath.remoteEndpoint`. Nada é enviado.
- A lista aparece em "PCs encontrados na rede", com "Adicionar".
- **O cadastro por IP continua**, inclusive `IP:porta`.

**Requisitos:**
- **Info.plist:** `NSBonjourServices = ["_nvstream._tcp"]` (checado por `check_project.py` e `verify_ipa.py`) e `NSLocalNetworkUsageDescription`.
- **Entitlement de multicast (`com.apple.developer.networking.multicast`):** não é necessário. O `NWBrowser` usa o mDNSResponder do sistema e não abre socket multicast próprio.
  - Base: documentação da Apple sobre privacidade da rede local (TN3179), em que o entitlement só é exigido para envio/recebimento multicast/broadcast direto **[I, documentação, não testado no aparelho]**.
  - Por isso funciona com assinatura gratuita (Sideloadly), que não concede esse entitlement.

**Diferença em relação à v0.4 do Android:**
- A v0.4 usa **broadcast UDP** (255.255.255.255) para achar o PC pelo agente (V04-02). Isso exigiria o entitlement de multicast no iOS, indisponível com assinatura gratuita, além de um protocolo sem fonte.
- O iOS acha o **Apollo** por mDNS, que é o que o Moonlight usa.
- Para o SteamVR, o IP do PC é o mesmo do Apollo encontrado.

**Testes:**
- `testIPv4IsExtractedFromResolvedEndpoints`
- `testFoundListIsSortedByName`
- `testDiscoveredAddressIncludesNonDefaultPort`

**Estado:** BUILD_VERIFIED · PENDING no aparelho (R5). Pelo Acesso Pessoal o mDNS pode não passar **[N]**. Nesse caso, use o IP.

## 12. Sunshine

Comparação de código com o Sunshine atual (v2026.914.233613) [V]:

| Ponto | Sunshine atual | Efeito no app |
|---|---|---|
| `appversion` | Mesmo do Apollo, `7.1.431.-1` (`nvhttp.h`) | Pareamento com SHA-256 |
| `serverinfo` | Traz `uniqueid`, `appversion`, `PairStatus`, `state`, `HttpsPort`, `currentgame`, `hostname`. Não traz os extras do Apollo (`Permission`, `VirtualDisplay*`, `currentgameuuid`) | O app já trata esses extras como opcionais |
| Cliente desconhecido | Mesmo 401 no HTTPS (`on_verify_failed`) | O aviso "apagado no painel" funciona igual |
| `/unpair` | Não existe para o cliente (só `/api/clients/unpair` no painel) | Mesmo tratamento do Apollo (item 7) |
| mDNS | Mesmo `_nvstream._tcp` | A busca automática encontra |

Ajuste feito: o rótulo agora diz "Apollo" quando detecta as extensões do Apollo, e "Sunshine ou outro servidor GameStream" quando não detecta (antes, "Apollo/Sunshine" só aparecia para o Apollo).

**Estado:** compatível pelo código; validação física **PENDING** (opcional). O Apollo continua obrigatório e prioritário; nada do Apollo instalado foi substituído.

## 13. Auditoria geral

| Tema | Resultado |
|---|---|
| Recepção UDP após erro | **Defeito real corrigido** (item 4): a recepção não era rearmada depois de um erro |
| Sockets abertos | `PCLink.stop` cancela as 4 conexões. A tela fecha os sockets ao sair e em segundo plano. O `NWHTTPTransport` cancela a conexão em todos os caminhos (`cleanup`). A descoberta para ao sair da tela. Sem problema encontrado |
| Vazamentos | Closures com `[weak self]`. O `Timer` da tela é invalidado em `stop`/`deinit`. O `NWPathMonitor` é cancelado no `deinit`. Sem problema comprovado |
| Concorrência | `PCLink`: estado numa fila serial; o `pathUpdateHandler` novo roda na mesma fila. Telas: atualizações via `@MainActor`, e a descoberta foi colocada no `MainActor` explicitamente. Sem problema comprovado |
| Reconexão | `.failed` reabre em 0,5 s (já validado no A6) e a recepção agora é rearmada |
| Logs sem limite | Registro da tela limitado a 400 entradas agrupadas. Histórico: 5 sessões × 40 linhas |
| Keychain | Identidade e certificados no Keychain. O teste unitário não roda no CI (item 6) |
| TLS | Pinning inalterado. Nenhuma validação foi enfraquecida. Certificado trocado nunca é aceito sem PIN (B13) |
| Estado de pareamento | Item 8: sem estado inconsistente irrecuperável |
| Dados sensíveis | Nenhum `print`/`NSLog`/`os_log` no código do app. O PIN só aparece na tela de pareamento. Relatórios só têm IP, portas, ids aleatórios e contadores |
| Regressão em relação ao Android | "Remover" mantém a semântica do Android (apaga o certificado local), agora com confirmação. IP manual mantido |
| Wi-Fi/USB | Item 1 |

## 14. Build e testes

- Verificação local: `Source/ios/scripts/check_project.py` → OK (inclui o novo `NSBonjourServices`).
- Não há compilador Swift no Windows. O código foi revisado manualmente e compilado só no CI.
- CI: run 47323308764 (commit c6fd26c, Xcode 26.3, macos-15): 92 testes no simulador, 0 falhas, 1 pulado (Keychain, com a mensagem nova); vetores dourados (protocol.h e PairingManager.java) OK; 433/433 originais idênticos; testes do verificador de IPA 11/11. O run anterior (47322829154) falhou só no teste do verificador de IPA, cuja fixture não tinha `NSBonjourServices`; o build iOS nem chegou a rodar. Fixture corrigida, mais um teste de ausência.
- IPA: `C:\Projetos\StormVR-iOS\artifacts\StormVR-c6fd26c2e51c-unsigned.ipa` (arm64, iphoneos, sem assinatura, `NSBonjourServices` presente; SHA-256 `80f24a0e8ba34c360af967e84e9a4c34eb9a6fcdf9de8d4452de6b7a3bcf01ae`; verify_ipa.py OK no CI e localmente)

## 15. Roteiro físico (o que você precisa executar)

> **Versão completa e atualizada: `PHASE_3_REVIEW_DEVICE_TEST.md`.** Ela traz os passos de Windows e iPhone, o R5 em Wi-Fi **e** USB, o R8 com backup e restauração verificados por hash, e as notas de verificação do rearme UDP e da assinatura gratuita. O resumo abaixo foi mantido como histórico; em caso de diferença, vale o documento novo.

**Escopo aprovado (2026-12-04):** busca Bonjour, `IP:porta`, despareamento dividido e tela de diagnóstico SteamVR, que permanece na versão final. Sunshine continua PENDING, sem validação física.

Instale o IPA novo pelo Sideloadly, como antes. Em cada item, cole o relatório copiado ou descreva o que viu.

**R1 — Rede pelo cabo (item 1):**
1. Wi-Fi do PC desligado. Cabo USB e Acesso Pessoal ligados.
2. Teste de conexão SteamVR, IP `172.20.10.2`, Abrir conexão.
3. Esperado:
   - "Rede do celular" diz "Acesso Pessoal com cliente…", não "só dados móveis".
   - Cada canal mostra "Rota até o PC: Acesso Pessoal (bridge…)".
   - O registro avisa da faixa 172.20.10.x.

**R2 — Queda e volta (itens 2, 3 e 4):**
1. Com a conexão aberta (Wi-Fi de casa ou cabo), mande uma rajada na cabeça.
2. Durante a rajada, desligue o Acesso Pessoal (ou o Wi-Fi do celular) por ~5 s e religue.
3. Esperado:
   - Durante a queda, o estado do canal diz "socket aberto, mas os envios estão falhando (N seguidos): …", não "socket preparado".
   - O registro tem **uma** linha `… ERRO de envio: … (×N)` com horário inicial e final.
   - Depois que a rede volta e uma nova rajada é enviada, o erro vermelho some e aparece "Último erro (resolvido às …)" em cinza.
4. Repita com o SteamVR **fechado** e o controle direito. Depois abra o SteamVR e mande rajada de novo. Esperado: "confirmado pelo driver" sem precisar Parar/Abrir.

**R3 — Histórico (item 5):** faça 2 sessões (Abrir → Parar), abra a terceira e copie o relatório. Esperado: seção "Sessões anteriores" com as 2, a mais recente primeiro. Feche o app de vez, abra e copie de novo: elas continuam lá.

**R4 — Desparear (item 7):**
1. Com o PC pareado: menu (…) > **Desparear no PC**. Esperado:
   - Mensagem dizendo que o PC não aceita despareamento pelo celular, com o caminho do painel e o nome do aparelho.
   - O PC **continua** "pareado" no app e em Apps.
2. No painel do Apollo > Pareamento por PIN > Gerenciamento de Dispositivos, apague o aparelho. No app, atualize. Esperado: "O PC não reconhece mais este celular (aparelho apagado no painel do Apollo…)".
3. Menu > **Desparear no PC** de novo. Esperado: "O PC já não reconhecia este celular… O pareamento também foi apagado deste celular."
4. Pareie de novo. Menu > **Apagar pareamento só neste celular**. Esperado: confirmação explicando que o Apollo continua listando o aparelho; depois, "não pareado" no app e o aparelho ainda listado no painel.
5. Apague o aparelho no painel e pareie de novo para continuar.

**R5 — Busca automática:**
1. Wi-Fi de casa, Apollo aberto. Na tela Moonlight, o PC aparece em "PCs encontrados na rede" com o IP. Se o iOS pedir permissão de Rede Local, toque em Permitir.
2. Toque em Adicionar e confirme que o IP é o certo.
3. Repita pelo cabo (Acesso Pessoal) e diga se aparece ou não.
4. Em Ajustes > Privacidade > Rede Local, desligue o StormVR. Esperado: aviso pedindo para ativar.

**R6 — B13, certificado do servidor trocado (sem mexer no seu Apollo).** Use o PowerShell **comum** (não precisa ser administrador). A instância de teste usa a pasta `%USERPROFILE%\StormVR-B13`, que já tem o `b13.conf` preparado, e as portas 48989/48984/48990, ao lado do seu Apollo (47989).

Comandos:
- **Iniciar:**
  ```
  $d = "$env:USERPROFILE\StormVR-B13"
  (Start-Process "C:\Program Files\Apollo\sunshine.exe" -ArgumentList "`"$d\b13.conf`"" -WorkingDirectory "C:\Program Files\Apollo" -WindowStyle Hidden -PassThru).Id | Set-Content "$d\pid.txt"
  ```
- **Parar só a instância de teste:**
  ```
  Stop-Process -Id (Get-Content "$env:USERPROFILE\StormVR-B13\pid.txt")
  ```
- **Trocar o certificado** (com ela parada):
  ```
  Remove-Item "$env:USERPROFILE\StormVR-B13\credentials\cacert.pem","$env:USERPROFILE\StormVR-B13\credentials\cakey.pem"
  ```

Passos:
1. Inicie. Abra `https://localhost:48990`: é o painel **da instância de teste** (crie um usuário/senha só para ela; o do seu Apollo não muda).
2. No app, adicione `<IP-do-PC>:48989`. Deve aparecer "StormVR-B13". Pareie, digitando o PIN no painel da 48990.
3. Confira que o seu PC normal (sem porta) continua "pareado".
4. Pare, troque o certificado e inicie de novo.
5. No app, atualize. Esperado:
   - "StormVR-B13" mostra "O certificado deste PC mudou…".
   - Apps **não** abre.
   - O PC normal continua "pareado" e abre Apps.
6. Menu > Desparear no PC na B13. Esperado: "O certificado deste PC mudou… Nada foi alterado".
7. Pareie de novo a B13. Esperado: pareia e Apps abre.
8. Limpeza: pare a instância, remova `<IP>:48989` do app e apague a pasta `%USERPROFILE%\StormVR-B13`.

Se o celular não alcançar a porta 48989, me mande a mensagem antes de mexer no firewall. As regras do Apollo são por programa e devem cobrir o mesmo `sunshine.exe` [I].

**R7 — Regressão rápida:**
- A1–A4 no Wi-Fi de casa.
- Pareamento e Apps no PC normal.
- Remover da lista, com confirmação.

**R8 — Driver v0.4 (opcional e manual; faça só se quiser testar):**
1. Feche o SteamVR. Faça backup da pasta do driver atual:
   ```
   $sv = "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\drivers"
   Copy-Item "$sv\stormvr" "$env:USERPROFILE\stormvr-driver-backup" -Recurse
   ```
   (Se o driver foi instalado em outro lugar, use o caminho que o `install.bat` mostrou.)
2. Extraia `driver.stormvr.para.pc.zip` da release v0.4 e copie a pasta `stormvr` por cima da do SteamVR.
3. Abra o SteamVR. No app, Teste de conexão, rajada no controle direito.
   - Se aparecer "StormVR - permitir controle?", clique **Sim**: essa é a autorização legítima.
   - Depois, rajada na cabeça e nas mãos.
4. Anote:
   - se a pergunta apareceu;
   - se o controle chegou a "confirmado pelo driver";
   - as linhas "Pose da cabeca/Maos rastreadas/Controle … (celular)" no `vrserver.txt`;
   - se cabeça e mãos chegaram sem autorização.
5. Restauração (mesmo que algo falhe), com o SteamVR fechado:
   ```
   & "$sv\stormvr\bin\win64\stormvr_agent.exe" --uninstall
   Get-Process stormvr_agent -ErrorAction SilentlyContinue | Stop-Process
   Remove-Item "$sv\stormvr" -Recurse
   Copy-Item "$env:USERPROFILE\stormvr-driver-backup" "$sv\stormvr" -Recurse
   reg query HKCU\Software\Microsoft\Windows\CurrentVersion\Run /v StormVRAgent
   ```
   A última linha deve dizer que o valor não existe. O arquivo `%APPDATA%\StormVR\authorized.txt` pode ficar (só a v0.4 o lê) ou ser apagado.

## 16. Limitações que continuam

- **L-21:** o Apollo e o Sunshine não aceitam despareamento pelo celular. Só o painel revoga (EXTERNAL_LIMITATION).
- **L-19:** driver v0.4 testado na configuração padrão (R8: funciona sem autorização). Com o agente instalado ou `ctl_require_auth` ligado: não testado.
- O teste unitário do Keychain não roda no CI (item 6).
- Streaming, rastreamento real e mãos continuam nas Fases 4–6. **Fase 4 não iniciada.**
