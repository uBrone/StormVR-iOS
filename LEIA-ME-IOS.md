# StormVR para iPhone (porte iOS)

Este repositório contém o **StormVR original** (Android, driver de PC, firmware ESP32), sem nenhuma alteração, e o **porte para iOS**, em `Source/ios/`.

**Estado: fase 10 de 10.** O código está pronto e compila no CI, e a revisão completa contra o app Android terminou ([relatório](docs/ios/RELATORIO_ORIGINAL_X_INVENTADO.md)). Falta a parte física da Fase 10 (testes no aparelho e otimização). Ainda é uma prévia: muita coisa não foi testada num iPhone.

## Sou o autor do StormVR (ou quero revisar o porte)
👉 **[docs/ios/PARA_O_AUTOR.md](docs/ios/PARA_O_AUTOR.md)**: o que é o porte, onde está cada coisa (Android → iOS), o que mudou e por quê, e o que ainda não foi testado num iPhone.

## Quero instalar no meu iPhone
👉 **[docs/ios/INSTALAR_NO_IPHONE.md](docs/ios/INSTALAR_NO_IPHONE.md)**: passo a passo para Windows com o Sideloadly e um Apple ID gratuito, incluindo os problemas já encontrados e como resolver cada um.

## Quero entender ou compilar o projeto
- [docs/ios/BUILD_IOS.md](docs/ios/BUILD_IOS.md): como o app é compilado no GitHub Actions (não precisa de Mac)
- [docs/ios/testes/VALIDATION_SUMMARY.md](docs/ios/testes/VALIDATION_SUMMARY.md): o que já foi conferido num iPhone
- [docs/ios/FEATURE_PARITY.md](docs/ios/FEATURE_PARITY.md): funcionalidades do Android e o estado de cada uma no iOS
- [docs/ios/LIMITATIONS.md](docs/ios/LIMITATIONS.md): o que o iOS não permite e as alternativas
- [docs/ios/REGISTRO_DO_PORT.md](docs/ios/REGISTRO_DO_PORT.md): o que o port mudou, manteve e adaptou em relação ao original
- [docs/ios/CONTRIBUICAO_UPSTREAM.md](docs/ios/CONTRIBUICAO_UPSTREAM.md): o port é uma contribuição ao projeto original (repositórios, regras e plano do Pull Request)

## Licença
AGPL-3.0, a mesma do projeto original (arquivo [LICENSE](LICENSE)). Projeto original: https://github.com/oluke0f-art/StormVR
