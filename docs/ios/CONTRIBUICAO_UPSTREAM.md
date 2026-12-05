# StormVR iOS — Contribuição ao projeto original

## Objetivo
O porte para iOS é uma **contribuição ao StormVR original**, para ser entregue por Pull Request. Não é um projeto
independente nem concorrente: os créditos e a licença são os do original.

## Repositórios
| Papel | Endereço | Uso |
|---|---|---|
| Original (OLUKE) | https://github.com/oluke0f-art/StormVR | Destino do Pull Request |
| Fork público | https://github.com/uBrone/StormVR-iOS-Port | Branch `feature/ios-support`: o porte em cima do `main` do original |

## Estado (2026-12-05)
- `feature/ios-support` publicada no fork: o `main` do original com o porte por cima. **Só acrescenta arquivos**
  (`Source/ios/`, `docs/ios/`, `LEIA-ME-IOS.md` e `.github/workflows/ios.yml`); nenhum arquivo do original foi alterado
  ou removido, e o CI confere isso a cada build (`Source/ios/Scripts/originals_manifest.py verify`).
- Fase 8 de 10: código pronto até a Fase 8; faltam a Fase 9 (integração completa) e a Fase 10 (testes no aparelho e
  otimização). Ver [`ROADMAP.md`](ROADMAP.md).
- Draft Pull Request para o original: ainda não aberto.

## Próximos passos
1. Fase 9 (Modo PC como no Android) e as auditorias que faltam (StormSaber, controles, streaming e PC).
2. Uma rodada de testes no aparelho com o headset, incluindo o SteamVR estereoscópico
   ([`P7-2_ROTEIRO_STEAMVR.md`](testes/P7-2_ROTEIRO_STEAMVR.md)).
3. Draft Pull Request para o original, para o OLUKE acompanhar e ajudar nos testes e refinamentos.

## Cuidados (valem para todo commit)
- **Preservar os arquivos originais** do Android (`Source/android`), do driver (`Source/pc_driver`), do firmware
  (`Source/esp32_firmware`) e do `linux_droiddeck`: o porte fica em `Source/ios` e `docs/ios`.
- **Manter a licença AGPL-3.0** (`LICENSE`) e os créditos originais (`README.md`: "Desenvolvido por OLUKE").
- **Facilitar a revisão:** divergências do original registradas em [`REGISTRO_DO_PORT.md`](REGISTRO_DO_PORT.md) com o
  motivo.
- **Não incluir** credenciais, dados pessoais, arquivos temporários ou binários desnecessários (IPAs, logs, builds,
  caches). As chaves em `Source/ios/Tests/Golden/testkeys/` são só de teste e estão documentadas lá.
