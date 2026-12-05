# StormVR iOS — Contribuição ao projeto original

Contexto registrado em 2026-12-05, a pedido do usuário, para ser preservado entre sessões de desenvolvimento.

## Objetivo
O port para iOS é uma **contribuição ao StormVR original**, entregue por Pull Request. Não é um projeto independente
nem concorrente.

## Repositórios
| Papel | Endereço | Uso |
|---|---|---|
| Original (OLUKE) | https://github.com/oluke0f-art/StormVR | Destino do Pull Request |
| Fork público | https://github.com/uBrone/StormVR-iOS-Port | Futura branch `feature/ios-support`, de onde sai o Draft PR |
| Desenvolvimento (privado) | https://github.com/uBrone/StormVR-iOS | **Único lugar de trabalho por enquanto** (`origin` atual) |

## Regras até haver autorização explícita do usuário
- Desenvolver **só** no repositório privado, mantendo o `origin` atual.
- **Não** alterar os remotes.
- **Não** publicar código no fork público.
- **Não** abrir nenhum Pull Request (nem Draft) no original ou no fork.

## Plano
1. Validar o **SteamVR estereoscópico** no aparelho (roteiro `P7-2_ROTEIRO_STEAMVR.md`).
2. Fazer uma **auditoria completa** das alterações e do conteúdo a transferir (o que vai e o que fica no privado).
3. Criar `feature/ios-support` no fork público e abrir um **Draft Pull Request** para o original, mesmo com
   funcionalidades ainda em desenvolvimento, para o criador acompanhar e ajudar nos testes e refinamentos.

O contato direto com o OLUKE pelo Instagram não foi possível (mensagens fechadas); o Draft PR também serve de canal.

### Ordem combinada em 2026-12-05
1. Terminar a Fase 8 (o que ainda falta do original, só código).
2. Parte de código da Fase 9 (Modo PC como o original) e as auditorias que faltam (StormSaber, controles, streaming e PC).
3. Uma rodada única de testes no aparelho quando o VR Box chegar (inclui o SteamVR estereoscópico).
4. Auditoria do que vai para o fork, `feature/ios-support` e Draft PR. Depois, contato com o OLUKE pelo Discord.

O usuário disse que **pode querer publicar no fork mais cedo** (por exemplo, logo após a Fase 8). Isso é decisão dele, na
hora; até lá, valem as regras acima (nada no fork e nenhum PR sem autorização explícita).

## Cuidados durante o desenvolvimento (valem para todo commit)
- **Preservar os arquivos originais** do Android (`Source/android`), do driver (`Source/pc_driver`), do firmware
  (`Source/esp32_firmware`) e do `linux_droiddeck`: o port fica em `Source/ios` e `docs/ios`.
- **Manter a licença AGPL-3.0** (`LICENSE`) e os créditos originais (`README.md`: "Desenvolvido por OLUKE").
- **Facilitar a revisão:** commits pequenos e por assunto, mensagens claras, divergências do original registradas em
  `REGISTRO_DO_PORT.md` com o motivo.
- **Não incluir** credenciais, dados pessoais, arquivos temporários ou binários desnecessários (IPAs, logs, builds,
  caches). A auditoria antes da publicação confere isso de novo.
