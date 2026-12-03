# StormVR iOS — Relatório da Fase 2 (infraestrutura e compilação automatizada)

> Data: 2026-12-03. Ambiente de trabalho: Windows 11, **sem Mac e sem compilador C/C++/Swift local**.
> **Estado em uma linha:** a infraestrutura está escrita e as verificações que rodam no Windows passaram. **Nada foi compilado para iOS ainda**: o workflow nunca rodou, porque não há repositório GitHub configurado. Portanto **não há CI verde, não há IPA e nada foi instalado**.

Legenda de evidência: **[EXEC]** executado de fato, com o resultado mostrado; **[ESCRITO]** código/arquivo criado mas não executado; **[PENDENTE]** depende de execução no CI ou no iPhone.

---

## 1. Estado dos critérios de conclusão

| Critério | Estado | Evidência |
|---|---|---|
| Projeto iOS estruturado | **Feito** [ESCRITO] | `Source/ios/` (§2). `project.yml` lido sem erro como YAML e validado por `check_project.py` [EXEC]. A geração pelo XcodeGen **não** foi executada (o XcodeGen não roda no Windows) |
| Dependências configuradas | **Feito, sem compilação** [ESCRITO] | `ThirdParty/versions.env` com versões e SHA-256 conferidos nos downloads reais (§4) [EXEC]. A compilação de OpenSSL/Opus/moonlight-common-c **não** foi executada |
| Pipeline de CI executando com sucesso | **Não** [PENDENTE] | O workflow existe (`.github/workflows/ios.yml`), mas nunca rodou: não há repositório remoto |
| IPA arm64 real gerado | **Não** [PENDENTE] | Depende do CI |
| IPA assinado e instalado no iPhone | **Não** [PENDENTE] | Depende do IPA e do Sideloadly no seu PC |
| Confirmação do usuário de que o app abre | **Não** [PENDENTE] | Depende da instalação |

**A Fase 2 não está concluída.** Faltam a execução do CI (§9) e a instalação (§10). Não avancei para a Fase 3.

---

## 2. Arquivos criados ou alterados

### 2.1 Novos (46 arquivos de código/configuração + este relatório; nenhum original tocado)
| Caminho | Conteúdo |
|---|---|
| `.gitignore` | Exclui saídas de compilação/caches do Android (`**/build/`, `.gradle/`, `.idea/`, `.cxx/`, `local.properties`) e os gerados do iOS (xcodeproj, DerivedData, downloads, modelo, licenças geradas, IPA) |
| `.gitattributes` | `* -text`: o Git não converte fins de linha, para os originais continuarem byte a byte iguais |
| `.github/workflows/ios.yml` | Workflow (§5) |
| `Source/ios/project.yml` | Projeto XcodeGen: app + 7 alvos + testes |
| `Source/ios/App/Sources/*.swift` (8) | App: `AppDelegate`, `SceneDelegate`, `Theme`, `HomeView`, `SettingsView` (+ `SupportView`), `DiagnosticsView`, `Permissions`, `AboutView` (+ licenças) |
| `Source/ios/App/Assets.xcassets` | Ícone 1024 px derivado do `ic_launcher.png` (xxxhdpi, 192 px) do Android, ampliado sobre o fundo do app; logo; cor de destaque `#9D4EFF` |
| `Source/ios/StormCore/*.swift` (4) | `AppInfo`, `StormSettings` (chaves do Android), `FeatureCatalog` (o que está ou não disponível), `SupportLinks` |
| `Source/ios/StormTracking/*.swift` (3) | `HandModel` (presença/tamanho/SHA-256 do modelo), `HandLandmarkerProbe` (sonda real do MediaPipe), `DeviceCapabilities` |
| `Source/ios/StormStreaming/Sources/NativeLibraries.swift` | Consultas Swift às bibliotecas nativas |
| `Source/ios/StormStreaming/Native/*` (4) | `StormNative` (C/C++): `LiGetLaunchUrlQueryParameters`, versão do Opus e do OpenSSL e `sizeof` das structs do `protocol.h` **original** |
| `Source/ios/StormRender`, `StormInput`, `StormSaber` (1 arquivo cada) | Só a estrutura do módulo, marcada como "não portado" |
| `Source/ios/ThirdParty/versions.env` | Versões, URLs e SHA-256 |
| `Source/ios/ThirdParty/build_native.sh` | Compila OpenSSL 3.5.10, Opus 1.5.2 e moonlight-common-c (iphoneos e iphonesimulator, arm64) e confere arquitetura e plataforma Mach-O |
| `Source/ios/ThirdParty/fetch_resources.sh` | Baixa o modelo de mãos e a licença do MediaPipe (SHA-256) e copia as licenças |
| `Source/ios/Resources/README.md`, `Models/.gitkeep` | Documentação dos recursos gerados |
| `Source/ios/Scripts/originals_manifest.py` | Gera e verifica o manifesto SHA-256 dos 433 arquivos originais |
| `Source/ios/Scripts/check_project.py` | Verificações estáticas do projeto e do workflow |
| `Source/ios/Scripts/verify_ipa.py` | Verificador do IPA (arm64, iphoneos, permissões, modelo, licenças, sem assinatura) |
| `Source/ios/Tests/Unit/*.swift` (3) | XCTest: StormCore, integração nativa, MediaPipe |
| `Source/ios/Tests/Scripts/test_verify_ipa.py` | 10 testes do verificador com IPAs sintéticos |
| `Source/ios/Tests/Preservation/originals.sha256` | Manifesto dos originais |
| `docs/ios/PHASE_2_REPORT.md` | Este relatório |

São cerca de 1.200 linhas de Swift/C/C++ e cerca de 1.300 de scripts, `project.yml` e workflow.

### 2.2 Documentos da Fase 1 corrigidos
| Documento | Correção |
|---|---|
| `AUDIT.md` | Licença: o arquivo `LICENSE` é **AGPL-3.0**; o README do upstream diz GPL-3.0, e a Fase 1 tinha repetido o README. Nova **§19**: o código publicado está atrás das releases v0.2–v0.4 (25 classes só no APK v0.4, driver v0.4 com agente de autorização). "Sem descoberta" passa a valer só para o código publicado. Dependências nativas como bibliotecas estáticas |
| `FEATURE_PARITY.md` | Nova seção **Classificação**: 64 funcionalidades do código publicado, 5 somente-Android, melhorias opcionais (F-ML-15, mDNS de F-ML-03), obrigação de licença (F-DIAG-02). Itens **V04-01..08** (só no binário v0.4, `BLOCKED` por falta de fonte). F-HT-11 e F-ML-03 reclassificados. Estados de F-UI-03, F-UI-05, F-SET-01, F-DIAG-01 e F-DIAG-02 atualizados (`IN_PROGRESS`/`IMPLEMENTED`, **nenhum** `BUILD_VERIFIED`) |
| `BUILD_IOS.md` | Reescrito com o que foi implementado: runner `macos-26`/Xcode 26.6, MediaPipe por SPM com revisão fixa (e por que não CocoaPods), bibliotecas estáticas em vez de XCFrameworks, Info.plist real, instruções do Sideloadly, alerta do `config.h`, AGPL |
| `ARCHITECTURE.md` | Estrutura implementada e decisões da Fase 2 (mesmo caminho do moonlight-common-c, frameworks estáticos, sem `swift test`) |
| `ROADMAP.md`, `TEST_PLAN.md` | Fase 2 e nível 1 de testes alinhados às decisões |
| `HAND_TRACKING.md`, `PROTOCOLS.md` | Notas sobre o modo de mãos sem ARCore e a descoberta, que existem só no binário v0.4 |
| `LIMITATIONS.md` | AGPL-3.0; novo **L-19** (driver v0.4 com agente de autorização) |

### 2.3 Repositório Git local
`git init -b main` em `C:\Projetos\StormVR-iOS`, com `core.autocrlf=false`. **Nenhum commit e nenhum remoto** (não autorizados). O `git add -n .` lista 489 arquivos: 433 originais, 43 em `Source/ios`, 3 na raiz/`.github` e 10 documentos em `docs/ios`. Nenhum `build/`, `.gradle/`, `.idea/` ou `.cxx/` entra **[EXEC]**. Os únicos binários originais incluídos são as `.a` pré-compiladas de OpenSSL/Opus para Android, que fazem parte do fonte upstream e são necessárias ao build Android.

---

## 3. Decisões técnicas

1. **XcodeGen 2.46.0** em vez de `.xcodeproj` versionado: sem Mac, um `project.pbxproj` escrito à mão seria frágil. O YAML é revisável e o projeto é gerado no CI com o binário oficial (SHA-256 conferido).
2. **MediaPipe pelo SPM oficial**, fixado no commit `1b9800ed…` (tag v1.2.3). A documentação oficial descreve o SPM, e o pacote declara checksums dos binários. O CocoaPods publica só a 1.0.1. A dependência é por revisão porque o pacote usa `unsafeFlags(-all_load)`. Detalhes em `BUILD_IOS.md` §2.1.
3. **moonlight-common-c compilado do caminho original**, sem cópia nem alteração (fork Apollo; o fork genérico do Moonlight **não** é usado). As fontes são as mesmas do `Android.mk`, sem a ponte JNI. As macros `HAS_*` são as que o CMake do enet detecta no Darwin. `-Werror` desligado, com os avisos registrados em log.
4. **OpenSSL 3.5.10 (LTS)** em vez da 1.1.1q do Android, que está em fim de vida. O moonlight-common-c exige OpenSSL ≥ 1.0.2 e usa as APIs EVP/RAND (`PlatformCrypto.c`), presentes na 3.x.
5. **Bibliotecas estáticas por plataforma** em vez de XCFrameworks (`BUILD_IOS.md` §2.2).
6. **Módulos como frameworks estáticos do XcodeGen** em vez de pacotes SPM locais: o MediaPipe não tem binário macOS, então `swift test` não ligaria os módulos. Os testes rodam no **simulador iOS só como testes**. O IPA é sempre `-sdk iphoneos`, e o verificador reprova build de simulador.
7. **Modelo `hand_landmarker.task` embutido no app** (o Android baixa na primeira execução). É o mesmo arquivo, conferido por SHA-256 e tamanho. Evita depender de rede no primeiro uso.
8. **Bundle ID próprio** `io.github.stormvr.ios`, configurável por `STORMVR_BUNDLE_ID`. É diferente do `com.stormvr.app` do Android, e o Sideloadly pode reescrevê-lo na assinatura.
9. **Interface:** UIKit (ciclo de vida, cena, trava de orientação por tela) + SwiftUI nas telas comuns, como previsto em `ARCHITECTURE.md`. Visual copiado do `Ui.kt` (cores, cartões, quadros). As telas comuns ficam em retrato, como no Android; o `Info.plist` já aceita paisagem para as telas VR.
10. **Nada simulado.** O botão "Iniciar rastreamento" fica desativado, com o selo "Indisponível — chega na Fase 4". Os 6 atalhos levam a uma tela que explica a fase ou por que não existe no iOS (Aplicativos, S Pen e Shizuku). Os testes garantem que só "Apoie e redes" aparece como disponível. A tela Diagnóstico só mostra valores consultados de verdade (bibliotecas, SHA-256 do modelo, inferência real do MediaPipe, ARKit, sensores, permissões).
11. **Funções do binário v0.4 sem fonte não foram portadas** (V04-xx). Fazer isso seria inventar implementação ou protocolo. Ficam para uma decisão sua (§8).

---

## 4. Dependências e versões (todas conferidas em 2026-12-03)

| Dependência | Versão / revisão | Integridade | Licença | Verificação feita |
|---|---|---|---|---|
| OpenSSL | 3.5.10 | SHA-256 `809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03` | Apache-2.0 | Download real; hash igual ao `.sha256` da release [EXEC] |
| Opus | 1.5.2 | SHA-256 `65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1` | BSD-3-Clause | Download real; hash igual ao `SHA256SUMS.txt` da xiph [EXEC] |
| moonlight-common-c (fork Apollo) + enet + reedsolomon | árvore do repositório (sem commit upstream registrado; `AUDIT.md` §9) | coberto pelo manifesto SHA-256 dos originais | GPL-3.0 (enet: MIT) | Fork confirmado: pacotes 0x3000–0x3002 em `ControlStream.c` [EXEC] |
| MediaPipe Tasks Vision | v1.2.3 = `1b9800ed7baddd397b888eaaaf0c841fe0358241` | checksums SHA-256 do `Package.swift` oficial (o SPM confere) | Apache-2.0 | `Package.swift` da revisão lido; os 3 zips usados existem (11,8 MB, 93,2 MB e 0,5 MB) [EXEC] |
| Licença do MediaPipe | mesma revisão | SHA-256 `8707eef0…0ed8` | — | Download real [EXEC] |
| Modelo hand_landmarker | float16/1 | SHA-256 `fbc2a300…cde1`, 7.819.105 B | Apache-2.0 | Download real [EXEC] |
| XcodeGen | 2.46.0 | SHA-256 `4d9e34b6…6806` | MIT | Download real; hash igual ao digest da API do GitHub [EXEC] |
| Xcode / runner | 26.6 / `macos-26` | — | — | README da imagem do runner [EXEC]; o build em si [PENDENTE] |

As licenças de todos os componentes embutidos são copiadas para o app no build e aparecem em **Sobre → Licenças**. O `verify_ipa.py` reprova o IPA se faltar alguma.

---

## 5. Workflow (`.github/workflows/ios.yml`)
- **Job `checks` (Ubuntu):** manifesto dos originais, `check_project.py` e testes do verificador de IPA.
- **Job `build` (`macos-26`, Xcode 26.6, até 90 min):**
  - ambiente (versões);
  - XcodeGen com SHA-256;
  - cache e compilação nativa;
  - `lipo` arm64;
  - recursos com SHA-256;
  - `xcodegen generate`;
  - resolução do SPM;
  - **XCTest no simulador de iPhone**;
  - **build Release `-sdk iphoneos`** com `CODE_SIGNING_ALLOWED=NO`;
  - empacotamento `Payload/StormVR.app` → `StormVR-<commit>-unsigned.ipa`;
  - `verify_ipa.py`;
  - `BUILD_INFO.txt` (commit, link do run, Xcode, SDK, SHA-256 do IPA, manifesto nativo, `Package.resolved`);
  - artefatos: IPA (30 dias) e logs + `.xcresult` (14 dias, sempre, inclusive em falha).
- Sem `secrets`, sem credenciais Apple, `permissions: contents: read`.
- Commit, data, número do build e link do código entram no `Info.plist` e aparecem no app.

---

## 6. Testes

| Teste | Onde roda | O que prova | Resultado |
|---|---|---|---|
| Manifesto dos originais (433 arquivos, SHA-256) | local + CI | Android, drivers, firmware, LICENSE e README não mudaram | **OK [EXEC]**. Na geração, os 433 também conferiram com o `main` do GitHub (SHA-1 de blob) |
| Listagem/tamanhos de `Source/` (exceto `ios/`) antes × depois | local | Idem, por outro método | **Igual [EXEC]**: md5 `71e2589d…ee99b8` antes e depois |
| `check_project.py` (41 verificações) | local + CI | Pastas, alvos, permissões, orientação, iOS 15, bundle ID, hashes, MediaPipe fixado, uso dos originais, workflow sem segredos e com `iphoneos` | **OK [EXEC]** |
| `test_verify_ipa.py` (10 testes) | local + CI | O verificador reprova simulador, macOS, x86_64, modelo errado, licença ausente, assinatura, commit "local" e não-Mach-O | **10/10 OK [EXEC]** (Python 3, Windows) |
| `bash -n` nos scripts de build | local | Sintaxe dos scripts | **OK [EXEC]** (só sintaxe) |
| `StormCoreTests` (XCTest) | CI, simulador | Padrões e chaves iguais ao Android; só "Apoie" disponível; atalhos na ordem do Android | **Não executado [PENDENTE]** |
| `NativeIntegrationTests` (XCTest) | CI, simulador | `LiGetLaunchUrlQueryParameters()=="&corever=1"`; Opus 1.5.2; OpenSSL 3.5.10; tamanhos 42/46/54/8/60/32/92/14/18 e magics/portas do `protocol.h` original | **Não executado [PENDENTE]** |
| `MediaPipeIntegrationTests` (XCTest) | CI, simulador | Modelo no bundle com SHA-256; `HandLandmarker` carrega e infere numa imagem preta (0 mãos) | **Não executado [PENDENTE]** |
| `build_native.sh` → `lipo` + plataforma Mach-O | CI | Bibliotecas só arm64, iOS (2) ou simulador (7) | **Não executado [PENDENTE]** |
| `verify_ipa.py` no IPA real | CI | Estrutura, `iphoneos`, arm64, plataforma iOS, permissões, modelo, licenças, commit, sem assinatura | **Não executado [PENDENTE]** |
| Abertura no iPhone SE 2020 | você | O app abre; Diagnóstico mostra "Aparelho físico", arm64 e as bibliotecas | **Não executado [PENDENTE]** |

---

## 7. Erros encontrados e corrigidos nesta fase
1. **Constante de plataforma Mach-O errada (meu erro).** O `verify_ipa.py` tratava `1` como iOS, mas em `<mach-o/loader.h>` `PLATFORM_IOS = 2` (1 é macOS). Isso aprovaria um binário macOS e reprovaria o IPA correto. Corrigi e acrescentei um teste que reprova binário macOS.
2. **`otool | awk … exit` com `pipefail`** poderia derrubar o `build_native.sh` por SIGPIPE. Troquei por um `awk` sem saída antecipada. O `otool` pode imprimir o número ou o nome da plataforma, e os dois são aceitos.
3. **Erros de compilação do moonlight-common-c ficariam escondidos** no log de avisos. Agora o script mostra as últimas 60 linhas e para.
4. **Licenças de OpenSSL/Opus** eram copiadas de pastas que não existem quando a compilação vem do cache. Agora são extraídas direto dos tarballs verificados.
5. **IDs de funcionalidades** no catálogo do app não batiam com a matriz. Alinhei com `FEATURE_PARITY.md` e com as fases do `ROADMAP.md`.
6. **Licença AGPL-3.0** registrada como GPL-3.0 na Fase 1. Corrigido em 4 documentos.

Nenhum desses erros chegou a ser executado no CI. Como o código Swift/C não pôde ser compilado aqui, **é provável que a primeira execução do CI revele erros de compilação** (APIs do MediaPipe, ligação estática com `-all_load`, flags do OpenSSL/Opus para iOS). Corrigi-los faz parte do fechamento desta fase.

---

## 8. Pendências e decisões que dependem de você
1. **Executar o CI** (§9). Depois disso, eu corrijo o que falhar até ficar verde. Posso fazer isso sozinho se você autorizar a criação do repositório e fizer login no `gh`.
2. **Instalar e abrir no iPhone** (§10) e me dizer o que a tela **Diagnóstico** mostra.
3. **Release v0.4 sem fonte** (V04-01..08, L-19): pedir o fonte ao autor ou autorizar a análise do binário. Enquanto isso, a paridade-alvo é o código publicado.
4. **`config.h` com credenciais de Wi-Fi reais** do autor original (arquivo original, que não posso alterar): prefira **repositório privado**.
5. **Minutos do GitHub Actions:** em repositório privado, os minutos de macOS são descontados da cota do plano com multiplicador (confira a página de cobrança do GitHub). A primeira execução deve ser a mais longa (OpenSSL compilado duas vezes); as seguintes usam cache. Em repositório público, os runners padrão são gratuitos.

---

## 9. Instruções exatas: criar o repositório e executar o workflow (Windows)

**Pré-requisitos:** Git for Windows (já instalado) e uma conta no GitHub.

1. No navegador, crie um repositório **vazio**: <https://github.com/new>, nome `StormVR-iOS`, **Private**, **sem** README, `.gitignore` ou licença.
2. No PowerShell:
   ```powershell
   cd C:\Projetos\StormVR-iOS
   git config user.name  "Seu Nome"
   git config user.email "seu-email-do-github"
   git add -A
   git commit -m "StormVR iOS: auditoria (Fase 1) e infraestrutura/CI (Fase 2)"
   git remote add origin https://github.com/SEU_USUARIO/StormVR-iOS.git
   git push -u origin main
   ```
   O Git pedirá login no navegador (Git Credential Manager).
3. O `push` em `main` dispara o workflow **iOS** sozinho. Para rodar manualmente: aba **Actions** → **iOS** → **Run workflow** → `main`.
4. Acompanhe os dois jobs. Ao final, em **Artifacts**, baixe `StormVR-<commit>-unsigned-ipa` (zip com o `.ipa`, `BUILD_INFO.txt` e `ipa-verification.json`). Se falhar, baixe `logs-<n>` e me envie o link do run ou o log. Eu corrijo.

*Alternativa:* fazer um fork de `oluke0f-art/StormVR` no GitHub, para manter o histórico e a atribuição do upstream. Forks de repositórios públicos **não podem ser privados**, por isso recomendei um repositório novo e privado.

*Para eu mesmo criar e iterar no CI:* autorize explicitamente e rode `! gh auth login` nesta sessão.

---

## 10. Instalação no iPhone SE 2020 (Sideloadly, Apple ID gratuito)
1. Requisitos no PC: Sideloadly e **iTunes e iCloud do site da Apple** (não da Microsoft Store).
2. iPhone com **iOS 15 ou mais novo** (mínimo do app, exigido pelo MediaPipe); cabo USB; **Confiar neste computador**.
3. Arraste o `.ipa` para o Sideloadly, escolha o iPhone, informe seu Apple ID (fica só no seu PC) e clique em **Start**.
4. No iPhone: **Ajustes → Geral → VPN e Gerenciamento de Dispositivo** → confiar no seu Apple ID.
5. iOS 16 ou mais novo: **Ajustes → Privacidade e Segurança → Modo Desenvolvedor** → ativar e reiniciar.
6. Abra o **StormVR** e depois **🩺 Diagnóstico**. Confira: commit igual ao do `BUILD_INFO.txt`, "Aparelho físico", "arm64", `&corever=1`, Opus 1.5.2, OpenSSL 3.5.10, modelo "ok … SHA-256 conferido", e toque em **Testar MediaPipe agora**.
7. Limites do Apple ID gratuito: o app expira em 7 dias; até 3 apps sideloaded; 10 App IDs novos por semana.

Com isso, os critérios restantes da Fase 2 podem ser marcados com evidência real.
