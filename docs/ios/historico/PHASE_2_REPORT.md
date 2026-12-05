# StormVR iOS — Relatório da Fase 2 (infraestrutura e compilação automatizada)

> Data: 2026-12-03. Ambiente de trabalho: Windows 11, **sem Mac e sem compilador C/C++/Swift local**.
> **Estado em uma linha (atualizado em 2026-12-03):** **Fase 2 concluída.** O CI ficou **verde** (bibliotecas nativas compiladas, 13 testes XCTest aprovados, IPA arm64 gerado e verificado), e o app foi **instalado com o Sideloadly e aberto no iPhone do usuário**. A tela Diagnóstico mostrou os valores esperados, e o MediaPipe rodou no aparelho (§1).
>
> IPA: `C:\Projetos\StormVR-iOS\artifacts\StormVR-e5b2a5a0cc62-unsigned-ipa\StormVR-e5b2a5a0cc62-unsigned.ipa`, SHA-256 `a0a1876d81bbb6967f7cce3244151ed965e19e27488fcb065c2d2aab3c94f820`. Run: <https://github.com/uBrone/StormVR-iOS/actions/runs/47180020325> (commit `e5b2a5a`). Detalhes em §11.

Legenda de evidência: **[USUÁRIO]** confirmado pelo usuário no aparelho; **[EXEC]** executado de fato, com o resultado mostrado; **[ESCRITO]** código/arquivo criado mas não executado; **[PENDENTE]** depende de execução no CI ou no iPhone.

---

## 1. Estado dos critérios de conclusão

| Critério | Estado | Evidência |
|---|---|---|
| Projeto iOS estruturado | **Feito** [EXEC] | `Source/ios/` (§2). XcodeGen 2.46.0 gerou o projeto no CI sem erro |
| Dependências configuradas | **Feito** [EXEC] | OpenSSL 3.5.10, Opus 1.5.2 e moonlight-common-c (fork Apollo) compilados para iphoneos e iphonesimulator, só arm64, plataforma Mach-O 2/7, 0 avisos no moonlight-common-c; MediaPipe resolvido no commit `1b9800ed…` (§11) |
| Pipeline de CI executando com sucesso | **Sim** [EXEC] | Run 47180020325: os 2 jobs com `success` (checks 7 s; build macOS 3 min 45 s) |
| IPA arm64 real gerado | **Sim** [EXEC] | `StormVR-e5b2a5a0cc62-unsigned.ipa` (24.799.405 B): executável Mach-O arm64, plataforma iOS (2), `DTPlatformName=iphoneos`, SDK iphoneos 26.2; `verify_ipa.py` OK no CI **e** de novo localmente no arquivo baixado |
| IPA assinado e instalado no iPhone | **Sim** [USUÁRIO] | Sideloadly com Apple ID gratuito, depois de instalar o iTunes e o iCloud do site da Apple. No iPhone: "Confiar" no desenvolvedor (Ajustes → Geral → VPN e Gerenciamento de Dispositivo) e Modo Desenvolvedor ativado |
| Confirmação do usuário de que o app abre | **Sim** [USUÁRIO] | O app abre. Diagnóstico informado pelo usuário: Aparelho físico; arm64; corever (o usuário digitou "$corever1=", provável erro de digitação de `&corever=1`); libopus 1.5.2; OpenSSL 3.5.10 (1 dec 2026); modelo "ok 7819105 B, SHA-256 conferido" (7.819.105 B = `HAND_MODEL_SIZE`); Teste do HandLandmarker: "ok: 0 mãos na imagem preta, 64 ms criação + inferência CPU" |

**A Fase 2 está concluída.** A próxima é a Fase 3 (protocolo SteamVR e HTTP/pareamento com o Apollo), conforme o `ROADMAP.md`.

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
| `docs/ios/historico/PHASE_2_REPORT.md` | Este relatório |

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
| Xcode / runner | 26.3 / `macos-15` (padrão); 26.6 / `macos-26` (opcional) | — | — | Build real com Xcode 26.3 (17C529), SDK iphoneos 26.2 [EXEC]; `macos-26` sem capacidade no dia (§11.3) |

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
| `StormCoreTests` (XCTest) | CI, simulador | Padrões e chaves iguais ao Android; só "Apoie" disponível; atalhos na ordem do Android | **7/7 OK [EXEC]** (run 47180020325) |
| `NativeIntegrationTests` (XCTest) | CI, simulador | `LiGetLaunchUrlQueryParameters()=="&corever=1"`; Opus 1.5.2; OpenSSL 3.5.10; tamanhos 42/46/54/8/60/32/92/14/18 e magics/portas do `protocol.h` original | **4/4 OK [EXEC]** |
| `MediaPipeIntegrationTests` (XCTest) | CI, simulador | Modelo no bundle com SHA-256; `HandLandmarker` carrega e infere numa imagem preta (0 mãos) | **2/2 OK [EXEC]** (inferência real em 0,144 s) |
| `build_native.sh` → `lipo` + plataforma Mach-O | CI | Bibliotecas só arm64, iOS (2) ou simulador (7) | **OK [EXEC]** |
| `verify_ipa.py` no IPA real | CI | Estrutura, `iphoneos`, arm64, plataforma iOS, permissões, modelo, licenças, commit, sem assinatura | **24/24 OK [EXEC]** (CI e local) |
| Abertura no iPhone SE 2020 | você | O app abre; Diagnóstico mostra "Aparelho físico", arm64 e as bibliotecas | **OK [USUÁRIO]**: todos os valores esperados; MediaPipe no aparelho em 64 ms (criação + inferência, CPU) |

---

## 7. Erros encontrados e corrigidos nesta fase
1. **Constante de plataforma Mach-O errada (meu erro).** O `verify_ipa.py` tratava `1` como iOS, mas em `<mach-o/loader.h>` `PLATFORM_IOS = 2` (1 é macOS). Isso aprovaria um binário macOS e reprovaria o IPA correto. Corrigi e acrescentei um teste que reprova binário macOS.
2. **`otool | awk … exit` com `pipefail`** poderia derrubar o `build_native.sh` por SIGPIPE. Troquei por um `awk` sem saída antecipada. O `otool` pode imprimir o número ou o nome da plataforma, e os dois são aceitos.
3. **Erros de compilação do moonlight-common-c ficariam escondidos** no log de avisos. Agora o script mostra as últimas 60 linhas e para.
4. **Licenças de OpenSSL/Opus** eram copiadas de pastas que não existem quando a compilação vem do cache. Agora são extraídas direto dos tarballs verificados.
5. **IDs de funcionalidades** no catálogo do app não batiam com a matriz. Alinhei com `FEATURE_PARITY.md` e com as fases do `ROADMAP.md`.
6. **Licença AGPL-3.0** registrada como GPL-3.0 na Fase 1. Corrigido em 4 documentos.

Os itens 1 a 4 foram corrigidos antes da primeira execução. **Na execução real, o código Swift/C/C++ compilou sem nenhum erro**. O único problema do CI foi de infraestrutura: falta de capacidade do runner `macos-26`, resolvida com a troca para `macos-15` (§11.3).

---

## 8. Pendências e decisões que dependem de você
1. ~~Executar o CI~~: **feito** (§11).
2. **Instalar e abrir no iPhone** (§10) e me dizer o que a tela **Diagnóstico** mostra.
3. **Release v0.4 sem fonte** (V04-01..08, L-19): pedir o fonte ao autor ou autorizar a análise do binário. Enquanto isso, a paridade-alvo é o código publicado.
4. ~~Credenciais de Wi-Fi~~: **resolvido**. Os 3 arquivos ficam só na cópia local (§11.2).
5. **Minutos do GitHub Actions:** em repositório privado, os minutos de macOS são descontados da cota do plano com multiplicador (confira a página de cobrança do GitHub). A primeira execução deve ser a mais longa (OpenSSL compilado duas vezes); as seguintes usam cache. Em repositório público, os runners padrão são gratuitos.

---

## 9. Instruções para executar o workflow de novo

> O repositório já foi criado (§11.1). Para um novo build: `gh workflow run iOS -f runner=macos-15` (ou **Actions → iOS → Run workflow**). Um `push` em `main` que altere `Source/ios/**` ou o workflow também dispara o build. Abaixo, o procedimento original, mantido como referência para recriar o repositório do zero.

### 9.0 Procedimento original (criar o repositório do zero)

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

> **Guia completo para leigos, com os problemas já encontrados:** [`INSTALAR_NO_IPHONE.md`](../INSTALAR_NO_IPHONE.md). O resumo abaixo é só uma referência rápida.

1. Requisitos no PC: Sideloadly e **iTunes e iCloud do site da Apple** (não da Microsoft Store).
2. iPhone com **iOS 15 ou mais novo** (mínimo do app, exigido pelo MediaPipe); cabo USB; **Confiar neste computador**.
3. Arraste o `.ipa` para o Sideloadly, escolha o iPhone, informe seu Apple ID (fica só no seu PC) e clique em **Start**.
4. No iPhone: **Ajustes → Geral → VPN e Gerenciamento de Dispositivo** → confiar no seu Apple ID.
5. iOS 16 ou mais novo: **Ajustes → Privacidade e Segurança → Modo Desenvolvedor** → ativar e reiniciar.
6. Abra o **StormVR** e depois **🩺 Diagnóstico**. Confira: commit igual ao do `BUILD_INFO.txt`, "Aparelho físico", "arm64", `&corever=1`, Opus 1.5.2, OpenSSL 3.5.10, modelo "ok … SHA-256 conferido", e toque em **Testar MediaPipe agora**.
7. Limites do Apple ID gratuito: o app expira em 7 dias; até 3 apps sideloaded; 10 App IDs novos por semana.

Com isso, os critérios restantes da Fase 2 podem ser marcados com evidência real.

---

## 11. Resultados reais do CI (2026-12-03)

### 11.1 Repositório remoto
- Criado com `gh repo create` como **privado**: <https://github.com/uBrone/StormVR-iOS> (branch `main`).
- Commits enviados:
  - `2e2fe95`, commit inicial;
  - `e5b2a5a`, runner selecionável e actions atualizadas;
  - mais o commit desta atualização do relatório.
- Identidade do Git: o nome da conta e o e-mail *noreply* do GitHub, para não expor o e-mail pessoal.

### 11.2 Auditoria de segredos antes do primeiro commit
- **Busca:** padrões de senha, SSID, chaves privadas, tokens (GitHub, AWS, Slack, Google), keystores e URLs com credencial em todos os arquivos a enviar. Depois, busca dos **valores reais** do SSID e da senha do `config.h`, sem exibi-los.
- **Resultado:**
  - a senha de Wi-Fi aparece só em `Source/esp32_firmware/include/config.h`;
  - o nome da rede aparece também em `Source/esp32_firmware/LEIA-ME.txt` e `Source/linux_droiddeck/COMPILAR_NO_DROIDDECK.md`;
  - nenhum token, chave ou keystore foi encontrado.
- **Medida:**
  - os 3 arquivos ficam **só na cópia local**: estão no `.gitignore` e em `Source/ios/Tests/Preservation/excluded_from_remote.txt`, categoria `secret`;
  - o hash deles **não** é publicado (com ele daria para testar senhas por força bruta). Fica em `originals.local.sha256`, também ignorado pelo Git;
  - depois da exclusão, nova busca pelos valores reais nos arquivos a enviar: **nenhuma ocorrência** [EXEC];
  - o histórico remoto nunca conteve esses arquivos: o repositório começou sem commits.
- **Binários Android excluídos do remoto** (categoria `android-binary`, hash publicado):
  - `openssl/*/*.a` e `libopus/*/*.a`, ABIs Android, cerca de 32 MB;
  - os `.jar` proprietários do S Pen (`app/libs`), que o próprio `build.gradle.kts` trata como opcionais.
  - Os `Android.mk` e os cabeçalhos continuam versionados. O build iOS não usa nenhum desses arquivos: ele compila OpenSSL e Opus do fonte oficial.
- **Preservação:**
  - local: `originals_manifest.py verify` → 433 de 433 conferidos;
  - clone limpo e CI: 416 conferidos + 17 ausentes por política [EXEC].
- **Atribuições:** `LICENSE` (AGPL-3.0), README e todos os arquivos de licença de terceiros estão no repositório; a descrição do repositório cita o upstream.

### 11.3 Execuções
| Run | Resultado | Causa / observação |
|---|---|---|
| 47142928771 (tentativas 1 e 2), runner `macos-26` | job macOS **cancelado sem runner** | Anotação do GitHub: "The job was not acquired by Runner of type hosted even after multiple attempts" / "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times". O githubstatus.com não mostrava incidente. O job `checks` passou |
| **47180020325**, runner `macos-15` (imagem 20261130.0572.1), Xcode 26.3 (17C529) | **success** | Correção: runner selecionável (`workflow_dispatch`, padrão `macos-15` arm64) e Xcode fixado por imagem (26.3 no macos-15, 26.6 no macos-26), com as versões conferidas nos READMEs das imagens; actions atualizadas para as versões atuais (checkout v7, setup-python v7, cache v6, upload-artifact v7), porque as v4/v5 usavam Node 20 (aviso de obsolescência) |

Nenhum teste ou verificação foi desativado. A única mudança entre a falha e o sucesso foi o runner.

### 11.4 O que o run 47180020325 comprovou [EXEC]
- **Bibliotecas nativas** (`NATIVE_MANIFEST.txt`):
  - OpenSSL ~30 s por plataforma, Opus ~5 s, moonlight-common-c ~3 s, com **0 avisos de compilador** nos fontes originais;
  - as 4 bibliotecas, nas 2 plataformas, só **arm64**;
  - plataforma Mach-O **2 (iOS)** no `iphoneos` e **7** no simulador.
- **SPM:** `Package.resolved` com o MediaPipe na revisão `1b9800ed7baddd397b888eaaaf0c841fe0358241`.
- **Testes (XCTest, simulador iPhone arm64): 13 executados, 0 falhas**, incluindo:
  - `testMoonlightCommonCIsLinked` (`&corever=1`);
  - `testOpusVersion`, `testOpenSSLVersion`;
  - `testProtocolLayoutMatchesDriver` (tamanhos, magics e portas do `protocol.h` original);
  - `testModelIsBundledWithExpectedHash`;
  - `testHandLandmarkerLoadsModelAndRunsInference` (MediaPipe real, 0,144 s);
  - os testes de preferências e do catálogo.
- **Build Release `-sdk iphoneos`** sem assinatura: `** BUILD SUCCEEDED **`.
- **IPA:**
  - `lipo`: "Non-fat file … is architecture: arm64";
  - `verify_ipa.py`: as 24 verificações OK (estrutura, `iphoneos`, arm64, plataforma iOS, iOS 15.0, 4 permissões, commit no `Info.plist`, modelo com SHA-256, 6 licenças, sem assinatura).
- **Conteúdo do IPA** (analisado localmente):
  - executável `StormVR` de 56,3 MB (MediaPipe, OpenSSL, Opus e moonlight-common-c ligados estaticamente);
  - depende só de frameworks do sistema e do runtime Swift (`/usr/lib/swift`).
- **Avisos do Xcode:**
  - `Limelight.h:573: a function declaration without a prototype is deprecated` vem do código original, que não pode ser alterado. É inofensivo;
  - "Metadata extraction skipped. No AppIntents.framework" é informativo.

### 11.5 Observações para os próximos builds (não bloqueiam)
- O Xcode embute em `Frameworks/` 6 `MediaPipeTasks*.framework` de 33 KB (dylibs arm64 iOS válidas, incluídas pelo pacote SPM). O executável **não** os carrega, porque o código está ligado estaticamente. O Sideloadly os assina junto com o app. Avaliar removê-los quando houver outra mudança no projeto, com teste no aparelho.
- Um `.gitkeep` vazio vai para a raiz do `.app` (inofensivo). Corrigir na próxima alteração do `project.yml`.
- `macos-26` continua configurável (`workflow_dispatch` → `runner: macos-26`) para quando houver capacidade.

### 11.6 Consumo de minutos do GitHub Actions
| Job | Duração | Minutos cobrados (arredondados) |
|---|---|---|
| `checks` (Ubuntu), 2 execuções | 12 s e 7 s | 2 |
| macOS, run 47142928771 (2 tentativas) | **não executou** (nunca pegou runner) | 0 |
| macOS, run 47180020325 | 3 min 45 s | 4 minutos macOS |

No plano gratuito, em repositório privado, o GitHub desconta os minutos de macOS com multiplicador (documentação de cobrança: 10×), o que dá cerca de **40 minutos equivalentes** dos 2.000 mensais. O token do `gh` não tem o escopo `user`, então não consegui ler o saldo real pela API. Confira em *Settings → Billing → Usage*. **Não alterei nenhuma configuração de cobrança nem limite de gastos.** Os próximos builds usam cache das bibliotecas nativas e do SPM.

### 11.7 Artefatos baixados (`gh run download`)
- `C:\Projetos\StormVR-iOS\artifacts\StormVR-e5b2a5a0cc62-unsigned-ipa\StormVR-e5b2a5a0cc62-unsigned.ipa`
- `…\BUILD_INFO.txt`, `…\ipa-verification.json`
- `C:\Projetos\StormVR-iOS\artifacts\logs-2\` (logs do `xcodebuild`, `.xcresult`, manifesto nativo)

A pasta `artifacts/` está no `.gitignore`.
