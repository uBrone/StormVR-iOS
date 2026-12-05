# StormVR iOS — Resultados do roteiro físico da revisão da Fase 3 (R1–R8)

Data: 2026-12-04. Aparelho: iPhone12,8 (iPhone SE 2ª geração), iOS 18.6.2, Apple ID gratuito (Sideloadly). PC: Windows 11, Apollo 0.4.6, SteamVR com o driver StormVR do fonte publicado (DLL `0703C6FDBAAC266B…`).

Roteiro: `PHASE_3_REVIEW_DEVICE_TEST.md`. **A Fase 4 não foi iniciada.**

Builds usados:
- **c6fd26c** (CI 47323308764, build 7): R1–R8.
- **3440e0b** (CI 47335455197, build 8, 94 testes, 0 falhas, 1 pulado): correção de dois achados deste roteiro (R1 e R5c), conferida de novo no aparelho.
  IPA `C:\Projetos\StormVR-iOS\artifacts\StormVR-3440e0b-unsigned.ipa`, SHA-256 `0e542e802e1b1b71b9d18a04cd63bea75a562157e23e36b30baa8dfda74c25e0`.

Evidência: relatórios copiados do app ("Copiar relatório e registro"), log do `vrserver.txt` e estado do PC lido por PowerShell. Pacotes do teste de conexão são **sintéticos**: provam transporte e recepção pelo driver, não rastreamento real.

## Resumo

| Teste | O que valida | Resultado |
|---|---|---|
| R7 | Regressão: 4 canais, Moonlight, apps e capas | **DEVICE_VERIFIED** |
| R1 | Rede pelo cabo USB (item 1) | Falhou em c6fd26c (linha geral) → corrigido em 3440e0b → **DEVICE_VERIFIED** |
| R2 | Queda e volta (itens 2, 3, 4) e rearme da recepção | **DEVICE_VERIFIED** |
| R3 | Histórico de sessões (item 5) | **DEVICE_VERIFIED** |
| R4 | Despareamento dividido (item 7) | **DEVICE_VERIFIED** |
| R5a | Busca automática no Wi-Fi de casa | **PENDING** (feito só fora de casa) |
| R5b | Busca automática pelo Acesso Pessoal USB | **DEVICE_VERIFIED** |
| R5c | Busca com a permissão de Rede Local negada | Parcial em c6fd26c (erro -65569 cru) → corrigido em 3440e0b; ver detalhes |
| R6 | B13: certificado do servidor trocado (instância isolada) | **DEVICE_VERIFIED** |
| R8 | Driver oficial v0.4, com backup e restauração | **DEVICE_VERIFIED** (com observações) |
| — | Sunshine | **PENDING** (não testado; não marcar como validado) |

## R7 — Regressão

- Os 4 canais chegaram ao driver pela rede Wi-Fi de visitantes (iPhone 192.168.6.53): log do `vrserver.txt`.
- Moonlight pelo cabo (172.20.10.2): o pareamento **sobreviveu à atualização do IPA** (c6fd26c instalado por cima). Apps e capas carregaram.
- "Remover da lista" pede confirmação quando há pareamento.

**Observação de rede (não é defeito do app):** na rede de visitantes, o Moonlight para 192.168.6.237 deu "Tempo esgotado: sem conexão em 3s". No PC: Apollo escutando em 0.0.0.0, firewall com regra de entrada liberada e sem regra de bloqueio. Um monitor de conexões no PC **não viu nenhum TCP** vindo do iPhone, enquanto o UDP do mesmo iPhone chegava. Inferência [I]: a rede de visitantes bloqueia TCP entre clientes. Não comprovado (sem acesso ao roteador). Pelo cabo, tudo funcionou.

## R1 — Rede pelo cabo USB

Em **c6fd26c**:
- ✅ Rota por canal: "Acesso Pessoal (bridge100)" nos 4 canais.
- ✅ Aviso de IP na faixa do Acesso Pessoal (172.20.10.x).
- ✅ `SET_MODE` recebido pelo cabo.
- ❌ Com o Wi-Fi do iPhone desligado, a linha "Rede do celular" dizia "só dados móveis (o PC precisa estar…)". Causa: no aparelho, o `NWPathMonitor` **não lista** a interface `bridge100`; só a rota do socket (`NWConnection.currentPath`) a mostra. O teste automatizado anterior simulava uma lista de interfaces que o aparelho real não entrega.

Correção em **3440e0b**: a linha também considera as rotas reais dos canais. Teste novo em `testPersonalHotspotIsNotReportedAsCellularOnly`.

Reteste em 3440e0b (sessão 181A8E27, Wi-Fi do iPhone desligado, cabo ligado): "rede: **Acesso Pessoal com cliente (PC pelo cabo USB ou pelo Wi-Fi do celular) + dados móveis**". ✅

Limite conhecido: antes de **Abrir conexão** não há socket, então a linha ainda pode dizer "só dados móveis". Ela se corrige assim que a conexão abre.

## R2 — Queda e volta, rearme da recepção

**Parte A** (sessão 7D0923F3):
- Durante a queda, 180 erros POSIX 49 viraram **uma linha**: `08:48:48.048–08:48:51.534 … (×180)`.
- Depois da volta: "último erro (já resolvido) às 08:48:51.534, recuperado às 08:49:25.173". O erro ativo sumiu; o histórico ficou.
- Durante a queda, o estado mostrava os envios falhando (item 4), conforme relatado pelo usuário.

**Parte B, rearme da recepção** (sessão 7C43E67F, uma conexão só, sem Parar/Abrir):
- 08:57:44: rajada no controle direito com o SteamVR **fechado**. Nenhuma resposta (esperado).
- 08:58:15: SteamVR aberto, nova rajada **na mesma conexão**. `SET_MODE` recebido 3 ms depois.

Ressalva: o app não registra erros de recepção no log, então não dá para afirmar que um erro de recepção ocorreu nesta execução. O resultado é o esperado com a correção; a prova direta do caminho de erro é o teste automatizado com socket real (`testReceptionAndErrorStateRecoverAfterThePeerComesBack`).

## R3 — Histórico de sessões

- Até 5 sessões anteriores no relatório copiado, a mais recente primeiro, com o motivo do fim ("app em segundo plano", "parado pelo usuário", "tela fechada").
- **Sobrevive a fechar o app de vez:** depois de fechar pelo seletor e reabrir, a sessão 7C43E67F continuava em "Sessões anteriores".
- A sessão atual, depois de parada, não se repete como "anterior" enquanto está na tela (comportamento previsto).
- O histórico aparece só no texto copiado, não na tela. Isso confundiu o usuário uma vez; fica registrado como ponto de usabilidade, sem mudança nesta revisão.

## R4 — Despareamento (Apollo 0.4.6, pelo cabo)

1. "Desparear no PC" com o iPhone pareado: mensagem de que o PC não aceita despareamento pelo celular, com o caminho do painel. **Pareamento mantido.** ✅
2. iPhone apagado no painel (Pareamento por PIN > Gerenciamento de Dispositivos): a lista mostrou "O PC não reconhece mais este celular (aparelho apagado no painel do Apollo…)". ✅
3. "Desparear no PC" de novo: "O PC já não reconhecia este celular… O pareamento também foi apagado deste celular." ✅
4. Novo pareamento por PIN, depois "Apagar pareamento só neste celular": confirmação apareceu; o app ficou "não pareado"; **o iPhone continuou listado no painel do PC**. ✅

## R5 — Busca automática (Bonjour, `_nvstream._tcp`)

- **R5b (Acesso Pessoal USB):** o PC apareceu sozinho como "<nome-do-PC>", com IP 172.20.10.2, e marcado como pareado. ✅ Funciona com **Apple ID gratuito** (assinatura do Sideloadly, sem entitlement de multicast).
- **R5a (Wi-Fi de casa):** **PENDING.** Na rede de visitantes não serve de referência (ver R7).
- **R5c (permissão de Rede Local):**
  - c6fd26c, permissão desligada com o app aberto: aviso laranja "Busca automática indisponível: … NWError … -65569 DefunctConnection". O app não ficou procurando para sempre, mas a mensagem era técnica. O código só tinha orientação para -65570.
  - Ao religar a permissão e entrar de novo na tela, a busca voltou.
  - Depois, com a permissão **ligada**, o mesmo -65569 apareceu sozinho após uns 15 s parado na tela. Ou seja, o iOS pode derrubar a busca sem relação com a permissão.
  - Correção em 3440e0b: a busca se recria até 3 vezes (1 s, 2 s, 4 s), mostrando "tentando de novo (N de 3)"; só então mostra orientação (Ajustes > Rede Local, entrar de novo na tela, cadastro por IP). Testes: `testDiscoveryErrorsSeenOnDeviceHaveGuidance`, `testDefunctBrowserIsRecreatedAFewTimesThenGivesUp`.
  - Reteste em 3440e0b: 30–60 s parado na tela, o PC continuou listado e **nenhum aviso apareceu**. **O erro não se repetiu, então o caminho de recriação não foi observado no aparelho** (só BUILD_VERIFIED). A mensagem com a permissão negada também não foi reobservada em 3440e0b.

## R6 — B13 em ambiente isolado

Segunda instância do Apollo (`sunshine.exe` com config própria em `%USERPROFILE%\StormVR-B13`, portas 48989/48984/48990, credenciais, certificado, estado e apps próprios). **O Apollo principal não foi alterado** e respondeu normalmente o tempo todo.

1. `172.20.10.2:48989` cadastrado como "StormVR-B13" e pareado por PIN no painel da 48990. O PC normal continuou pareado: **dois pareamentos independentes no mesmo IP**. ✅
2. Certificado da instância apagado e regenerado: o app mostrou "O certificado deste PC mudou… O celular não aceitou o certificado novo…", sem botão Apps. O PC normal continuou pareado e com Apps. ✅
3. "Desparear no PC" com certificado trocado: nada foi alterado.
4. Novo pareamento por PIN: pareou e a lista de apps abriu. ✅ A lista mostrou só "Virtual Display" porque a instância de teste não tem `apps.json` (log: "Couldn't read apps.json properly!"), por escolha, para não copiar nada da instalação principal.
5. Limpeza: StormVR-B13 removido da lista, instância parada e pasta apagada. Conferido no PC: pasta ausente, portas 48989/48990 fechadas, Apollo principal respondendo.

Incidentes durante o teste (sem efeito no resultado):
- O login criado para a instância de teste foi digitado errado. O arquivo de credenciais **só da instância de teste** foi apagado para recriar o login.
- Uma segunda cópia da instância, iniciada por engano pelo assistente, não conseguiu as portas e foi encerrada.

## R8 — Driver oficial v0.4

**Backup** (`%USERPROFILE%\StormVR-R8-backup`): driver com 18 arquivos, DLL `0703C6FDBAAC266B…`; `%LOCALAPPDATA%\StormVR` (`keys.ini`, `state.ini`). Uma cópia repetida por engano foi conferida como idêntica, hash a hash, e removida.

**Pacote:** `driver.stormvr.para.pc.zip` da release v0.4, SHA-256 `C937F191…84A0` (conferido).

**Achado de instalação:** o zip **não traz** `driver.vrdrivermanifest` nem `resources/`. Como o roteiro apagava a pasta antes de copiar, o SteamVR não carregaria o driver. A instalação foi completada com o manifesto e os `resources` do driver anterior, como numa atualização por cima. Inferência [I]: o pacote foi feito para sobrescrever uma instalação existente. Consequência: o perfil de entrada e as configurações padrão usados no teste vieram do fonte publicado, não da v0.4.

**Resultado com a v0.4** (DLL `C3B2F6B091DBD50E…`, SteamVR iniciado às 09:22:33; log "Painel WEB iniciado (pyw.exe -3) porta 8787", que só existe na v0.4):

| Canal | App (relatório) | Driver v0.4 (`vrserver.txt`) |
|---|---|---|
| Controle direito | `SET_MODE` em 3 ms (09:24:18) | "Controle 172.20.10.1 (celular) ocupa a mao DIREITA" |
| Controle esquerdo | `SET_MODE` em 4 ms (09:26:14) | "… ocupa a mao ESQUERDA" |
| Cabeça | enviado (o driver não responde neste canal) | "Pose da cabeca: recebendo de 172.20.10.1" |
| Mãos | enviado (o driver não responde neste canal) | "Maos rastreadas: recebendo de 172.20.10.1" |

- **Autorização:** nenhuma pergunta "permitir controle?" apareceu. O agente `stormvr_agent.exe` não foi iniciado nem instalado (sem valor `StormVRAgent` em Run), e `%APPDATA%\StormVR\authorized.txt` não foi criado. **Com a configuração padrão, a v0.4 aceitou o iPhone sem autorização.** Se isso muda com o agente instalado ou com `ctl_require_auth` ligado é [N]. Nada foi forçado nem contornado.
- **Efeitos no PC:** a v0.4 iniciou o painel web na porta 8787 e alterou `keys.ini` e `state.ini` (conteúdo não lido, pode conter chaves).
- O app iOS **não precisou de nenhuma mudança** para a v0.4.

**Restauração:** driver anterior recolocado. Conferido **hash a hash, idêntico ao backup** (18 arquivos); `keys.ini` e `state.ini` idênticos ao backup; porta 8787 fechada. Depois, com o SteamVR aberto, o controle direito recebeu `SET_MODE` (09:30:51). `--uninstall` e a limpeza da chave Run não foram necessários (o agente nunca foi instalado). O backup fica guardado por alguns dias.

## Correções geradas por este roteiro

Commit **3440e0b** (CI 47335455197, 94 testes, 0 falhas, 1 pulado — o Keychain de sempre; 433/433 originais idênticos; IPA verificado):
1. Linha "Rede do celular" usa também as rotas reais dos canais (R1).
2. Busca Bonjour recriada após -65569, com limite e orientação final (R5c).

## O que continua pendente

- **R5a:** busca automática no Wi-Fi de casa (fazer com o build 3440e0b). Se falhar, registrar a limitação; o cadastro por IP continua.
- **R5c no build novo:** observar o "tentando de novo" quando o -65569 voltar a ocorrer, e a mensagem com a permissão negada.
- **Sunshine:** compatível pela leitura do código, sem teste físico.
- **v0.4 com o agente instalado / `ctl_require_auth` ligado:** não testado.
- O teste do Keychain continua pulado no CI.
