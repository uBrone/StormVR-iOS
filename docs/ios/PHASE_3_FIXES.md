# StormVR iOS — Erros corrigidos na revisão da Fase 3

Data: 2026-12-04. Escopo: só a porta iOS do StormVR. Android, driver do PC, firmware e protocolo **não foram alterados**: os 433 arquivos originais foram conferidos pelo CI e estão idênticos. A Fase 4 não foi iniciada.

Build: CI 47323308764, commit c6fd26c. Resultado: 92 testes no simulador, 0 falhas, 1 pulado (Keychain, item 6). IPA arm64 sem assinatura, verificado.

**Atualização (2026-12-04, depois do roteiro físico):** resultados em `PHASE_3_REVIEW_DEVICE_RESULTS.md`. Itens 1–5 e 7 DEVICE_VERIFIED. O item 1 falhou no aparelho em c6fd26c e foi corrigido em 3440e0b (CI 47335455197), junto com a recriação da busca após o erro -65569.

## Erros vistos no teste físico

| # | Erro observado | Causa | Correção | Teste automatizado | Teste físico |
|---|---|---|---|---|---|
| 1 | Com o PC ligado pelo cabo USB (Acesso Pessoal), a tela dizia "só dados móveis", embora o envio funcionasse | O app olhava só a rota padrão do iPhone (a rede celular). O PC fica numa interface `bridge` | A tela considera todas as interfaces e mostra "Acesso Pessoal". Cada canal mostra a rota real do socket até o PC | `testPersonalHotspotIsNotReportedAsCellularOnly` | R1 ✅ (após 3440e0b) |
| 2 | Na queda de rede (A6), o registro ficou com 180 linhas iguais | Cada erro virava uma linha | Linhas iguais seguidas viram uma só, com ×N e o horário da primeira e da última. O registro tem limite de 400 linhas | `testRepeatedLinesAreGroupedWithCountAndTimes`, `testLogIsBoundedAndSaysHowManyLinesWereDropped` | R2 ✅ |
| 3 | O erro continuava em vermelho depois que a rede voltou | O último erro era gravado e nunca limpo | Erro **ativo** separado do **histórico**: o ativo some na recuperação e o histórico fica, em cinza, com o horário da recuperação | `testActiveErrorClearsOnRecoveryButHistoryStays` | R2 ✅ |
| 4 | Durante a queda, o canal dizia "socket preparado" enquanto todos os envios falhavam | Um socket UDP continua "pronto" mesmo quando o envio falha | O estado passa a dizer "socket aberto, mas os envios estão falhando (N seguidos)". Os erros POSIX 49 e 50 ganharam explicação | `testActiveErrorClearsOnRecoveryButHistoryStays` | R2 ✅ |
| 5 | O relatório copiado só trazia a última sessão | Nada era guardado entre sessões | O relatório traz até 5 sessões anteriores, guardadas no aparelho, só com dados não sensíveis | `testSessionHistoryIsBoundedPersistedAndNewestFirst` | R3 ✅ |
| 6 | O teste de Keychain pulado dizia "Validado no aparelho", o que era falso | Mensagem escrita antes da validação | A mensagem agora diz "NÃO EXECUTADO". O teste continua pulado no CI: o bundle de testes não tem app hospedeiro | Visto no log do CI | — |
| 7 | "Desparear" mostrava "Endereço não encontrado: /unpair" e apagava o pareamento do celular | O Apollo 0.4.6 não tem `/unpair` para o cliente (404); só o painel do PC revoga | O app confere o estado antes e depois, como o Moonlight oficial. No 404, não apaga nada e indica o painel (Pareamento por PIN > Gerenciamento de Dispositivos) | `testApolloWithoutUnpairKeepsLocalPairingAndGuidesToThePanel` e mais 4 | R4 ✅ |

## Defeito encontrado na auditoria

| Erro | Causa | Correção | Teste |
|---|---|---|---|
| Depois de um erro de recepção (por exemplo, com o SteamVR fechado), o app parava de ouvir a resposta do driver até reabrir a conexão | A recepção UDP não era rearmada após um erro | A recepção é rearmada após 0,2 s | `testReceptionAndErrorStateRecoverAfterThePeerComesBack`, com socket real: o "PC" sai e volta |

## Mensagem corrigida

"O PC não reconhece mais este celular" aparecia para duas situações diferentes. Agora são dois avisos:
- **o aparelho foi apagado no painel do Apollo:** o PC responde 401 e o certificado do PC não mudou;
- **o certificado do PC mudou:** Apollo reinstalado, configuração apagada ou outro PC no mesmo IP. O certificado novo **nunca** é aceito sem um novo pareamento por PIN.

Teste: `testDeviceRemovedInPanelIsDistinguishedFromCertificateChange`.

## Acréscimos que não existem no código publicado (APROVADOS em 2026-12-04)

Os quatro foram aprovados. A tela de diagnóstico SteamVR permanece na versão final.

1. **Busca automática de PCs por Bonjour (`_nvstream._tcp`).**
   - O código publicado só tem cadastro por IP, que continua.
   - A v0.4 do Android busca por broadcast via agente: não tem fonte publicado e exigiria permissão de multicast, indisponível com assinatura gratuita.
2. **Endereço `IP:porta`**, como no Moonlight. Serve para o teste B13 com uma segunda instância do Apollo, sem mexer na instalação principal.
3. **Despareamento dividido em dois:** "Desparear no PC" e "Apagar pareamento só neste celular", com confirmação ao remover. O Android só tem "Remover", que apaga o pareamento local sem perguntar.
4. **Tela "Teste de conexão SteamVR"** (já vinha da Fase 3). É uma ferramenta de diagnóstico, não funcionalidade do original.

## O que continua pendente

- R5a: busca automática no Wi-Fi de casa.
- Recriação da busca após -65569: só BUILD_VERIFIED (o erro não voltou no reteste).
- Driver v0.4: testado na configuração padrão (R8 ✅); com o agente instalado, não testado.
- Sunshine: compatível pela leitura do código, sem teste físico.
- O Apollo não permite despareamento pelo celular: limitação externa, documentada.
