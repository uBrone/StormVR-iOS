# Fase 3 — Relatório (protocolo SteamVR, PCLink UDP, cliente Apollo com pareamento por PIN)

> Data: 2026-12-04. Estados usados: `WRITTEN` (escrito, sem compilar) · `IMPLEMENTED` (código completo) ·
> `BUILD_VERIFIED` (compila no CI e os testes automatizados passam) · `DEVICE_VERIFIED` (validado por você no aparelho) · `BLOCKED`.
> **Nenhum item desta fase está `DEVICE_VERIFIED`**: isso depende do roteiro `PHASE_3_DEVICE_TEST.md`.

## 1. O que foi entregue

| Entrega | Onde | Estado |
|---|---|---|
| Todos os pacotes Kbt (STH1 60 B, KBH1 92 B, KBT1 42 B, KBQ1 46 B, KBP 54 B, KbtCommand 8 B, BLE 14/18 B), little-endian campo a campo | `StormCore/Protocol/` | BUILD_VERIFIED |
| Regras de aceitação do driver (janela do quaternion, seq, detecção de ESP32) | `StormCore/Protocol/KbtDriverRules.swift` | BUILD_VERIFIED |
| PCLink: 4 sockets UDP unicast (5556 cabeça, 5557 mãos, 5555/5558 controle), escuta do `KbtCommand`, `deviceId`/`session`/`seq`/`timeUs`, parada segura, reação à rede | `StormCore/PCLink/` | BUILD_VERIFIED |
| Tela "Teste de conexão com o SteamVR" (pacotes **sintéticos** rotulados, escada de evidência, confirmação manual separada) | `App/Sources/PCLinkDiagnosticsView.swift` | BUILD_VERIFIED |
| Cliente NvHTTP completo: `serverinfo`, `applist`, `appasset`, `pair`, `unpair`, `launch`, `resume`, `cancel` (os 3 últimos **fora** da interface) | `StormStreaming/Sources/Moonlight/` | BUILD_VERIFIED |
| Pareamento real por PIN (SHA-256/SHA-1, AES-ECB, assinaturas), identidade RSA-2048 no Keychain, certificado do servidor fixado | `PairingManager.swift`, `ClientIdentity.swift`, `StormCrypto.c`, `NWHTTPTransport.swift` | BUILD_VERIFIED |
| Telas do Moonlight: PCs por IP, PIN, desparear, remover, lista de apps com capas; aviso "streaming na Fase 6" e "busca automática pendente" | `App/Sources/MoonlightViews.swift` | BUILD_VERIFIED |
| Vetores dourados conferidos contra o `protocol.h` e o `PairingManager.java` **originais** | `Tests/Golden/` + job `checks` do CI | BUILD_VERIFIED |
| Testes Swift (protocolo, PCLink, HTTP, pareamento, integração com servidor Apollo **simulado**) | `Tests/Unit/` (74 testes no total do alvo) | BUILD_VERIFIED |
| Investigação do agente de autorização da v0.4 (sem contornar) | `LIMITATIONS.md` L-19 | concluída (só leitura) |
| Busca automática de PCs da v0.4 | — | pendente, documentada (L-20) |

Os originais (Android, driver Windows, firmware) não foram alterados: o CI confere os 433 arquivos contra o manifesto.

## 2. Decisões técnicas
- **Network.framework** em vez de `URLSession` no NvHTTP: pinning e certificado do cliente explícitos, tempos de conexão e de leitura separados como no OkHttp, sem exceções do ATS. Detalhes em `ARCHITECTURE.md` §6.
- **OpenSSL 3.5.10** (já obrigatória para o moonlight-common-c) para gerar o X.509 do cliente igual ao do Android e para AES-ECB sem padding.
- **Segurança TLS não foi enfraquecida**: o certificado do servidor só é aceito se for igual ao fixado no pareamento (cadeia de 1 certificado) ou se a cadeia for válida pelas ACs do sistema — a mesma regra do `NvHTTP.java:131-175`. Um certificado diferente vira "não pareado / pareie de novo", nunca aceitação silenciosa. O `check_project.py` impede `verify_block` fora do transporte e `complete(true)` no app.
- **Nada sensível em log**: o PIN aparece só na tela; chave privada e certificados ficam no Keychain (`AfterFirstUnlockThisDeviceOnly`); o "Copiar relatório" do diagnóstico leva só IP do PC, portas, ids aleatórios e contadores.
- **Sem broadcast/multicast**: só UDP unicast para o IP digitado (verificado pelo `check_project.py`).

## 3. Níveis de evidência no diagnóstico SteamVR
1. **socket preparado** — o iOS abriu o socket UDP (não prova nada sobre o PC);
2. **pacote enviado** — o iOS entregou o datagrama à rede (UDP não confirma entrega);
3. **resposta recebida** — chegou algum datagrama do PC naquele socket;
4. **confirmado pelo driver** — chegou um `KbtCommand` válido (só acontece nos canais de controle; a cabeça e as mãos **não** têm resposta no protocolo);
5. **validado por você** — marcação manual depois de conferir no SteamVR ou no `vrserver.txt`.

## 4. Agente de autorização da v0.4 (resumo de L-19)
Pelas strings do binário público (sem executar nem descompilar): o driver v0.4 tem `ctl_require_auth`, e o `stormvr_agent.exe` pergunta ao dono do PC **"StormVR - permitir controle?"** quando um celular sem a busca automática manda pacotes de controle. O caminho legítimo é você clicar **Sim** no seu PC, ou usar o driver compilado do fonte publicado. O app não imita o agente nem o protocolo de busca. Se a cabeça e as mãos também dependem dessa autorização ainda não se sabe: o roteiro A.4 verifica.

## 5. Compilação e testes (CI)
- Execução verde: **GitHub Actions run 47261096669**, commit `f30a0c5` (2026-12-04), runner macOS, Xcode 26.3.
- Job `checks`: preservação dos 433 originais OK; `check_project.py` OK; vetores dourados **protocolo: 18 vetores, 9 tipos → OK** contra o `protocol.h` original (g++) e **pareamento: 20 valores → OK** contra o `PairingManager.java` (JCE); `gen_vectors.py` regenerado sem diferenças.
- Job de build: `xcodebuild -sdk iphoneos` arm64 sem assinatura OK; **74 testes no simulador, 0 falhas, 1 pulado** (`testKeychainStoreRoundTrip`: o bundle de testes sem app hospedeiro não tem o entitlement do Keychain, erro −34018; a mensagem do teste diz "Validado no aparelho", mas isso **ainda não** aconteceu — o Keychain real é exercitado no roteiro B5/B7).
- Execuções anteriores com falha, corrigidas: 47259440535 (init de `PCLink.ChannelStatus` inacessível ao alvo de testes) e 47260387024 (o servidor **simulado** lia a porta 0 do `NWListener` antes de ficar pronto; o código do app não mudou).

## 6. IPA
- Arquivo: **`C:\Projetos\StormVR-iOS\artifacts\StormVR-f30a0c5a07db-unsigned.ipa`** (25.234.527 bytes; SHA-256 `3bf913a07996574ff0cb64030892c7ca75115e62df974f5761843d720fed3660`).
- Sem assinatura: o Sideloadly assina com o seu Apple ID na instalação. Verificação automática do IPA no CI (`ipa-verification.json`): arm64, `iphoneos`, iOS mínimo 15.0, permissões de câmera, movimento e Rede Local presentes → OK.

## 6.1 Resultado no aparelho — Parte A (SteamVR), 2026-12-04
Executado pelo usuário: iPhone SE 2020 (`iPhone12,8`, iOS 18.6.2), app `f30a0c5`, Wi-Fi doméstico; PC Windows 11 com SteamVR 2.19.6 e o driver **compilado do fonte publicado** (`Source/pc_driver/package/stormvr`, instalado com `install.bat`; **não** é o driver v0.4, então o agente de autorização não participou).

| Passo | App (relatório copiado) | `vrserver.txt` (driver) | Resultado |
|---|---|---|---|
| A1 Cabeça | 180 enviados (10.800 B), 0 erros | `Pose da cabeca: recebendo de <iPhone>` e, ~5 s depois do fim, `SEM PACOTES` (o `head_hold` de 5 s) | **DEVICE_VERIFIED** |
| A2 Mãos | 180 enviados (16.560 B), 0 erros | `Maos rastreadas: recebendo de <iPhone>` e depois `SEM PACOTES` | **DEVICE_VERIFIED** |
| A3 Controle direito | 180 enviados, **KbtCommand SET_MODE canal=AUTO** recebido em 20 ms (`4B 42 54 31 02 00 00 00`) | `Controle <iPhone> (celular) ocupa a mao DIREITA`, `Controle direito conectado`, `Canal do ESP32 (direito): Auto` | **DEVICE_VERIFIED** |
| A4 Controle esquerdo | 180 enviados, KbtCommand SET_MODE recebido **no socket da 5558** | `… ocupa a mao ESQUERDA`, `Controle esquerdo conectado` | **DEVICE_VERIFIED** |
| A5 Nova sessão | cada "Abrir conexão" gerou sessão nova (`7A45129D`, `412FC99D`, `072EE86B`…) e a contagem recomeçou | o driver aceitou a sessão nova pelo cabo (linhas `recebendo de` após reabrir) | **DEVICE_VERIFIED** |
| A6 Queda de rede | 1ª tentativa: a rajada pós-retorno saiu antes de o Windows reconectar (perdida). **2ª tentativa (sessão `4CCD69F5`):** rajada OK → Acesso Pessoal desligado: **180 erros** `POSIX 49`, contados como erros e não como enviados → religado, ~20 s de espera → rajada OK **na mesma sessão, sem reabrir** | `07:18:33 Pose da cabeca: recebendo de 172.20.10.1` → rede do cabo cai 07:18:44 e volta 07:19:11 (eventos NetworkProfile) → **`07:19:16 Pose da cabeca: recebendo de 172.20.10.1`** | **DEVICE_VERIFIED** |
| A7 Segundo plano | "— fim: app em segundo plano" (2×), os 4 canais "encerrado", rajada em curso interrompida (155/180) | — | **DEVICE_VERIFIED** |
| A8 IP errado | rodadas feitas sem querer para um IP inexistente: só "pacote enviado", nunca "confirmado pelo driver" | nada no log | **DEVICE_VERIFIED** |

**Caminho alternativo validado:** o PC ligado ao **Acesso Pessoal do iPhone pelo cabo USB** (PC `172.20.10.2`, iPhone `172.20.10.1`, sem dados móveis) — A1–A4 repetidos e confirmados no `vrserver.txt` e por `KbtCommand`. Numa rede Wi-Fi de visitantes o teste não foi feito (isolamento de clientes provável; não marcar rede pública como privada).

Observações:
- O driver identificou o iPhone como **celular** (não ESP32), como esperado pelos campos `rssi = 0`/`gyro = 0`.
- Na abertura, os 4 sockets ficaram ~3,4 s em "aguardando rede: POSIX 50 (Network is down)" e depois em "socket preparado" — compatível com o pedido de permissão de Rede Local do iOS em andamento **[I]**. A tela continuou mostrando esse "último erro" depois da recuperação: melhoria de texto anotada para o próximo lote (sem build só para isso).
- **Melhorias anotadas para o próximo lote (sem build só para isso):** (1) o indicador de rede diz "só dados móveis (o PC precisa estar na mesma rede Wi-Fi)" mesmo com o PC no Acesso Pessoal pelo cabo, que funciona — texto errado; (2) erros repetidos devem ser agrupados no registro (180 linhas iguais no A6); (3) limpar o "último erro" depois da recuperação; (4) mostrar a falha no estado do canal durante a queda (ficou "socket preparado"); (5) o relatório copiado só traz os contadores da última sessão; (6) a mensagem do teste de Keychain pulado diz "Validado no aparelho" antes de isso ocorrer. (7) quando o `/unpair` voltar 404 (Apollo), dizer ao usuário para remover o aparelho no painel do Apollo, em vez de "endereço não encontrado". **Tratadas na revisão: ver `PHASE_3_REVIEW.md`.**
- Com um monitor só, o driver usa o monitor principal como tela do "headset" (comportamento documentado no `LEIA-ME.txt` do driver); o teste foi feito lendo o log depois.

## 6.2 Resultado no aparelho — Parte B (Apollo), 2026-12-04
Executado pelo usuário: mesmo iPhone; PC com **Apollo 0.4.6** (commit `0cd32ab`, instalador oficial da release v0.4.6), ligado ao iPhone pelo Acesso Pessoal via USB (PC `172.20.10.2`). Estado do servidor conferido no `sunshine_state.json` do Apollo (só nomes/contagem dos aparelhos, sem certificados).

| Passo | Resultado no app | Conferência no PC | Estado |
|---|---|---|---|
| B1 Adicionar por IP | nome do PC + "não pareado" | `serverinfo` HTTP 200 | **DEVICE_VERIFIED** |
| B2/B5 Parear com PIN certo | tela do PIN fecha sozinha; "pareado" sem precisar atualizar | Apollo: 1 aparelho (`iPhone12,8`) | **DEVICE_VERIFIED** |
| B3 PIN errado | não pareou | painel do Apollo diz "Pair success!" (só confirma o recebimento do PIN; o erro só aparece na troca de desafios, onde o app recusa) | **DEVICE_VERIFIED** |
| B4 Cancelar | tela fecha; "Pareamento cancelado." | — | **DEVICE_VERIFIED** |
| B6 Apps | lista real com capas; tocar num app mostra o aviso da Fase 6 e **nada abre no PC** | — | **DEVICE_VERIFIED** |
| B7 Reabrir o app | continua "pareado" | — | **DEVICE_VERIFIED** |
| B8 `Restart-Service ApolloService` | volta a "pareado" | — | **DEVICE_VERIFIED** |
| B9 Apollo parado / iniciado | "offline — tempo esgotado: sem conexão em 3 s" (o Windows descarta, não recusa, a conexão para porta fechada); depois do `Start-Service`, volta a "pareado" | serviço Stopped/Running; pareamento salvo | **DEVICE_VERIFIED** |
| B10 Desparear | **o Apollo 0.4.6 não implementa `/unpair`** (HTTP 404, reproduzido no PC com `Invoke-WebRequest`); o app avisa "O PC não confirmou o despareamento (Endereço não encontrado no servidor: /unpair). O certificado foi apagado deste celular mesmo assim." | Apollo continua com 1 aparelho | comportamento correto e honesto; limitação do servidor (`LIMITATIONS.md` L-21) |
| B11 Parear de novo | OK | — | **DEVICE_VERIFIED** |
| B12 Remover | remove mesmo pareado; ao adicionar de novo aparece "não pareado" (certificado apagado aqui) | — | **DEVICE_VERIFIED** |
| B13 Certificado novo do servidor | não executado (exige redefinir o Apollo) | — | pendente (coberto só pelo teste com servidor simulado) |

Observações:
- Um aviso "O PC não reconhece mais este celular" apareceu uma vez no meio da sequência; a causa provável é o estado divergente criado pelo `/unpair` sem efeito no Apollo (celular sem certificado × Apollo lembrando, ou o inverso após remoção no painel). Não se repetiu na repetição controlada do B9.
- O instalador do Apollo cria regras de firewall para **todos** os perfis (inclusive rede pública); recomendação ao usuário: restringir ao perfil Privado ou parar o serviço em redes públicas.
- Sunshine não testado.

## 7. Limitações conhecidas desta fase
- Compatibilidade com Apollo e SteamVR **real** ainda não comprovada; os testes automatizados usam um servidor Apollo **simulado** e um receptor UDP local (rotulados como tal).
- Sunshine não está no roteiro desta fase.
- Teste de Keychain no simulador sem host app pode ser pulado (`errSecMissingEntitlement`); no aparelho o Keychain é exercitado pelo pareamento real (B5/B7).
- Cabeça e mãos reais: Fases 4 e 5. Streaming de vídeo e áudio: Fase 6.

## 8. Próximo passo
Executar `PHASE_3_DEVICE_TEST.md` e enviar os resultados. A Fase 4 **não** começa sem a sua autorização.
