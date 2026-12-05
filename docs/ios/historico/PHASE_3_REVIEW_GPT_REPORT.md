# StormVR iOS — Relatório da validação física da revisão da Fase 3

Data: 2026-12-04. Escopo: só a porta iOS do StormVR. Android, driver do PC, firmware e protocolo **não foram alterados** (433/433 arquivos originais idênticos, conferidos no CI). **A Fase 4 não foi iniciada.**

Detalhes completos e evidências: `docs/ios/historico/PHASE_3_REVIEW_DEVICE_RESULTS.md`.

## Ambiente

- iPhone SE (2ª geração, iPhone12,8), iOS 18.6.2, instalado pelo Sideloadly com **Apple ID gratuito**.
- PC Windows 11, Apollo 0.4.6, SteamVR com o driver StormVR do fonte publicado.
- Conexões usadas: cabo USB (Acesso Pessoal, PC em 172.20.10.2) e a rede Wi-Fi de visitantes. O Wi-Fi de casa ainda não foi usado.
- Pacotes do teste de conexão são **sintéticos**. Eles provam transporte e recepção pelo driver, não rastreamento real.

## Builds

| Commit | CI | Testes | Uso |
|---|---|---|---|
| c6fd26c (build 7) | 47323308764 | 92, 0 falhas, 1 pulado | Roteiro R1–R8 |
| **3440e0b (build 8)** | **47335455197** | **94, 0 falhas, 1 pulado** | Correções de dois achados do roteiro, reconferidas no aparelho |

O teste pulado é o de Keychain, que não roda no CI por falta de app hospedeiro, como antes.
IPA atual: `StormVR-3440e0b-unsigned.ipa`, SHA-256 `0e542e802e1b1b71b9d18a04cd63bea75a562157e23e36b30baa8dfda74c25e0`.

## Resultados

| Teste | O que valida | Resultado |
|---|---|---|
| R7 | Regressão: 4 canais, Moonlight, apps e capas | ✅ DEVICE_VERIFIED |
| R1 | Rede pelo cabo USB (item 1) | ❌ em c6fd26c → corrigido → ✅ DEVICE_VERIFIED em 3440e0b |
| R2 | Erros agrupados, erro ativo × histórico, estado na falha (itens 2–4), rearme da recepção | ✅ DEVICE_VERIFIED |
| R3 | Histórico de 5 sessões, inclusive após fechar o app (item 5) | ✅ DEVICE_VERIFIED |
| R4 | Despareamento dividido (item 7) | ✅ DEVICE_VERIFIED |
| R5b | Busca automática pelo cabo USB | ✅ DEVICE_VERIFIED (Apple ID gratuito) |
| R5c | Busca com erro do iOS / permissão negada | ⚠️ Achado em c6fd26c → corrigido em 3440e0b, só BUILD_VERIFIED |
| R5a | Busca automática no Wi-Fi de casa | ⏳ PENDING |
| R6 | B13: certificado do servidor trocado | ✅ DEVICE_VERIFIED (instância isolada; Apollo principal intocado) |
| R8 | Driver oficial v0.4, com backup e restauração | ✅ DEVICE_VERIFIED na configuração padrão |
| — | Sunshine | ⏳ PENDING (não testado; **não** marcado como validado) |

## Achados e correções (commit 3440e0b)

**1. R1: a linha "Rede do celular" dizia "só dados móveis" com o PC pelo cabo.**
- A rota de cada canal já mostrava "Acesso Pessoal (bridge100)" corretamente.
- Causa: no aparelho real, o `NWPathMonitor` não lista a interface `bridge100`; só a rota do socket (`NWConnection.currentPath`) a mostra. O teste automatizado anterior simulava uma lista de interfaces que o iPhone não entrega.
- Correção: a linha também considera as rotas reais dos canais. Há teste de regressão novo.
- Reteste no aparelho, com o Wi-Fi do iPhone desligado: "Acesso Pessoal com cliente (PC pelo cabo USB…) + dados móveis". ✅
- Limite: antes de "Abrir conexão" não existe socket, então a linha só se corrige quando a conexão abre.

**2. R5c: a busca mostrava o erro técnico "-65569 DefunctConnection".**
- Apareceu ao desligar a permissão de Rede Local com o app aberto e, depois, também **com a permissão ligada**, após uns 15 s parado na tela.
- Conclusão: o iOS pode derrubar a busca sozinho.
- Correção: a busca se recria até 3 vezes (após 1 s, 2 s e 4 s), mostrando "tentando de novo (N de 3)". Se as três falharem, mostra uma orientação (Ajustes > Rede Local, entrar de novo na tela, cadastro por IP). Há dois testes novos.
- **Ressalva:** no reteste, o erro não voltou em 60 s. A recriação automática **não foi observada no aparelho**; está só BUILD_VERIFIED.

## Destaques por teste

- **R2, rearme da recepção:**
  - Numa conexão só, foi mandada uma rajada com o SteamVR fechado (sem resposta) e outra depois de abrir o SteamVR, sem tocar em Parar/Abrir. O `SET_MODE` chegou em 3 ms.
  - Ressalva: o app não registra erros de recepção. O resultado bate com a correção, mas a prova direta do caminho de erro é o teste automatizado com socket real.
- **R4:**
  - Com o Apollo, "Desparear no PC" não apaga nada e mostra o caminho do painel.
  - Quando o aparelho é apagado no painel, o app avisa.
  - "Apagar só neste celular" pede confirmação e não mexe no PC, que continua listando o aparelho.
- **R6:**
  - Uma segunda instância do Apollo (porta 48989), com config, certificado e credenciais próprios, foi pareada ao mesmo tempo que o Apollo principal.
  - Depois de trocar o certificado dela, o app recusou o certificado novo e o outro PC não foi afetado.
  - Um novo PIN resolveu. Depois, a instância e a pasta foram apagadas.
- **R8, driver v0.4:**
  - O zip oficial (SHA-256 conferido) **não traz** `driver.vrdrivermanifest` nem `resources/`. A instalação foi completada com os do driver anterior. Inferência: o pacote foi feito para sobrescrever uma instalação existente.
  - Com a v0.4, cabeça, mãos e os dois controles foram aceitos (log do `vrserver.txt`), com `SET_MODE` nos controles.
  - **Nenhuma pergunta de autorização apareceu.** O agente não foi instalado nem iniciado, e o `authorized.txt` não foi criado.
  - A v0.4 abriu um painel web na porta 8787 e alterou `keys.ini`/`state.ini`. O conteúdo não foi lido.
  - O app iOS não precisou de nenhuma mudança.
  - Restauração conferida hash a hash: 18 arquivos do driver e a configuração idênticos ao backup. Depois disso, o `SET_MODE` voltou a chegar com o driver antigo.
- **Outras observações:**
  - O pareamento do Moonlight sobreviveu à atualização do IPA.
  - Na rede de visitantes, o UDP do iPhone chegava ao PC, mas nenhum TCP chegava ao Apollo, então o Moonlight não conectava. Inferência: a rede bloqueia TCP entre clientes. Não foi comprovado, porque não há acesso ao roteador.

## Pendências

1. **R5a:** busca automática no Wi-Fi de casa, com o build 3440e0b. Se falhar, vira limitação documentada, e o cadastro por IP continua.
2. **Recriação da busca após -65569:** observar no aparelho quando o erro voltar a ocorrer.
3. **Driver v0.4 com o agente instalado ou `ctl_require_auth` ligado:** não testado. O caminho previsto é o dono do PC clicar em "Sim"; o app não contorna nem imita o agente.
4. **Sunshine:** compatível pela leitura do código, sem teste físico.
5. **Keychain:** o teste continua pulado no CI.

## Restrições respeitadas

- O driver instalado nunca foi trocado automaticamente: o R8 foi manual, com backup e restauração verificados.
- O Apollo principal não foi resetado nem reconfigurado. O B13 usou uma instância separada.
- Não houve credenciais administrativas no fluxo normal do app, nem redução da segurança TLS ou do pareamento.
- Nenhum segredo foi registrado.
- Depois da sua aprovação, houve uma única compilação no CI (3440e0b), feita porque havia código a corrigir.
- Não houve Pull Request nem publicação do repositório.
- **A Fase 4 não foi iniciada.**
