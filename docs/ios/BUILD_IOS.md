# StormVR iOS — Compilação, IPA, assinatura e instalação

> Atualizado na Fase 2 (2026-12-03). O workflow **rodou com sucesso** no repositório privado `uBrone/StormVR-iOS` (run 47180020325, runner `macos-15`, Xcode 26.3) e gerou o IPA arm64. Os resultados estão em `PHASE_2_REPORT.md` §11.
> Restrições: desenvolvimento em Windows, sem Mac físico; build no GitHub Actions (runner macOS); instalação sem jailbreak pelo Sideloadly ou SideStore; nenhum segredo no CI.

## 1. Simulador ≠ dispositivo
| | Simulador | Dispositivo (iPhone SE 2020) |
|---|---|---|
| SDK | `iphonesimulator` | `iphoneos` |
| Arquitetura | arm64 do Mac (Apple Silicon) | **arm64** |
| Plataforma no Mach-O (`LC_BUILD_VERSION`) | 7 (`PLATFORM_IOSSIMULATOR`) | **2 (`PLATFORM_IOS`)** |
| ARKit, câmera, Core Motion, BLE, VideoToolbox HW | indisponíveis ou simulados | reais |
| Instalável no iPhone | **não** | sim, após assinatura |
| Uso no projeto | **só** para rodar os testes automatizados | **o artefato entregue (IPA)** |

O IPA é sempre o build `-sdk iphoneos`. O verificador `Source/ios/Scripts/verify_ipa.py` **reprova** o IPA se o executável não for arm64, se a plataforma Mach-O for simulador ou se `DTPlatformName` não for `iphoneos`.

## 2. Ferramentas e versões fixadas
Todas as versões e hashes ficam em `Source/ios/ThirdParty/versions.env`.

| Item | Versão | Como é obtido / verificado |
|---|---|---|
| Runner | **`macos-15` (arm64), padrão**; `macos-26` opcional | Em 2026-12-03, o `macos-26` arm64 não aceitou o job por falta de capacidade do GitHub (2 tentativas). O `macos-15` funcionou. Escolha em `workflow_dispatch` → `runner` |
| Xcode | 26.3 (`macos-15`) / 26.6 (`macos-26`) | Fixado por imagem no passo "Selecionar Xcode" (`DEVELOPER_DIR`); versões conferidas nos READMEs das imagens. SDK usado no build: iphoneos 26.2 |
| XcodeGen | 2.46.0 | Zip da release oficial, SHA-256 `4d9e34b6…6806` conferido |
| MediaPipe Tasks Vision | v1.2.3, commit `1b9800ed7baddd397b888eaaaf0c841fe0358241` | **Swift Package Manager**, repositório oficial `google-ai-edge/mediapipe` (ver §2.1) |
| Modelo `hand_landmarker.task` | float16/1 (o mesmo do Android) | Download no build, SHA-256 `fbc2a300…cde1` e tamanho 7.819.105 B conferidos; embutido no app |
| OpenSSL | 3.5.10 (LTS) | Tarball oficial, SHA-256 `809c7302…ca03`; compilado para `ios64-xcrun` e `iossimulator-arm64-xcrun` |
| Opus | 1.5.2 | Tarball oficial (downloads.xiph.org), SHA-256 `65c1d2f7…7ce1`; compilado com CMake para iOS |
| moonlight-common-c + enet + reedsolomon | fork Apollo do próprio repositório | Compilado **direto** de `Source/android/moonlightcore/src/main/jni/moonlight-core/moonlight-common-c`, sem cópia e sem alterações |

### 2.1 Por que SPM (e não CocoaPods) para o MediaPipe
Verificação de 2026-12-03:
- A documentação oficial de setup iOS do MediaPipe descreve a instalação pelo **Swift Package Manager**, com o repositório `https://github.com/google-ai-edge/mediapipe`. O `Package.swift` oficial declara `binaryTarget`s (xcframeworks em `dl.google.com`) com **checksums SHA-256**, que o próprio SPM confere.
- O CocoaPods também é oficial, mas o pod `MediaPipeTasksVision` mais recente publicado é o 1.0.1. Ele está atrás do SPM (v1.2.3) e exigiria Ruby/CocoaPods no runner.
- O pacote usa `unsafeFlags(["-Xlinker", "-all_load"])`. Por isso o SPM só aceita a dependência por **revisão, branch ou caminho local**, e não por versão. Fixamos o **commit exato** da tag v1.2.3.
- Não encontrei, na documentação oficial, outro método de instalação (como frameworks pré-compilados avulsos) além do SPM e do CocoaPods.

### 2.2 Por que bibliotecas estáticas por plataforma (e não XCFrameworks)
O ROADMAP da Fase 1 previa XCFrameworks. Na implementação, optei por bibliotecas estáticas (`.a`) separadas por plataforma (`ThirdParty/build/iphoneos|iphonesimulator/{lib,include}`), selecionadas pelo Xcode via `$(PLATFORM_NAME)`. Os motivos:
- XCFrameworks estáticas com cabeçalhos são copiadas para um `include/` comum do build; várias delas com `module.modulemap` próprio podem colidir ali. É um problema conhecido do Xcode, mas não testado aqui;
- o resultado é o mesmo: binário arm64 para o aparelho e arm64 para o simulador dos testes;
- os caminhos ficam explícitos e verificáveis (`lipo -archs` e plataforma Mach-O conferidos pelo script).

### 2.3 moonlight-common-c sem modificação
`ThirdParty/build_native.sh` compila exatamente os fontes listados no `Android.mk` original, menos a ponte JNI (`simplejni.c`, `callbacks.c`, `minisdl.c`), que será substituída pela camada Swift na Fase 6. Detalhes:
- macros: `HAS_SOCKLEN_T` (como no Android) mais as `HAS_*` que o `CMakeLists.txt` do enet detectaria no Darwin. `LC_DARWIN` vem do próprio `Platform.h` (`__APPLE__`);
- `-Werror` do `CMakeLists.txt` **não** é usado, porque um aviso novo do compilador quebraria o build num código que não podemos alterar. Os avisos ficam em `moonlight-common-c.warnings.log`, publicado nos logs do CI.

## 3. Estrutura do projeto iOS
```
Source/ios/
├── project.yml                 XcodeGen → StormVR.xcodeproj (gerado, não versionado)
├── App/                        app StormVR (UIKit + SwiftUI): início, ajustes, apoio, diagnóstico, sobre
├── StormCore/                  framework estático: AppInfo, preferências (chaves do Android), catálogo de funções
├── StormTracking/              framework estático: modelo de mãos, sonda do MediaPipe, capacidades do aparelho
├── StormStreaming/
│   ├── Sources/                framework estático: NativeLibraries (Swift)
│   └── Native/                 StormNative (C/C++): ponte com moonlight-common-c, Opus, OpenSSL e protocol.h originais
├── StormRender/ StormInput/ StormSaber/   frameworks estáticos (só estrutura nesta fase)
├── Resources/                  modelo e licenças (gerados no build, com SHA-256)
├── ThirdParty/                 versions.env, build_native.sh, fetch_resources.sh
├── Scripts/                    originals_manifest.py, check_project.py, verify_ipa.py
└── Tests/
    ├── Unit/                   XCTest (simulador): StormCore, integração nativa, MediaPipe
    ├── Scripts/                testes do verificador de IPA (Python)
    └── Preservation/           originals.sha256 (433 arquivos originais)
```

Os módulos são frameworks **estáticos** gerados pelo XcodeGen, e não pacotes SPM locais: o MediaPipe só tem binários iOS, então `swift test` no macOS não conseguiria ligá-lo. Os testes rodam com `xcodebuild test` no simulador iOS.

## 4. Workflow (`.github/workflows/ios.yml`)
Dois jobs:
1. **checks** (Ubuntu): preservação dos 433 arquivos originais (SHA-256), verificações estáticas do projeto (`check_project.py`) e testes do verificador de IPA.
2. **build** (`macos-15` por padrão, Xcode 26.3; ou `macos-26`, Xcode 26.6):
   - mostra o ambiente;
   - instala o XcodeGen com SHA-256 conferido;
   - compila as bibliotecas nativas (com cache) e confere `arm64`;
   - baixa o modelo e as licenças (SHA-256);
   - gera o projeto e resolve o SPM (MediaPipe na revisão fixa);
   - roda os testes XCTest num simulador de iPhone;
   - compila em **Release `-sdk iphoneos`** com `CODE_SIGNING_ALLOWED=NO`;
   - empacota `Payload/StormVR.app` → `StormVR-<commit>-unsigned.ipa`;
   - roda `verify_ipa.py` e gera o `BUILD_INFO.txt`;
   - publica o IPA e os logs como artefatos.

Disparo: `push` em `main` (caminhos do iOS, do moonlight-common-c e do `protocol.h`), `pull_request` e manual (`workflow_dispatch`).

O commit, a data, o número do build e a URL do código-fonte são gravados no `Info.plist` (`StormVRGitCommit`, `StormVRBuildDate`, `StormVRBuildKind`, `StormVRSourceURL`, `CFBundleVersion`) e aparecem nas telas Diagnóstico e Sobre.

## 5. Info.plist e capacidades (sem entitlements especiais)

| Chave | Estado | Motivo |
|---|---|---|
| `NSCameraUsageDescription` | **Fase 2** | ARKit, mãos, passthrough |
| `NSMotionUsageDescription` | **Fase 2** | Core Motion e altímetro |
| `NSLocalNetworkUsageDescription` | **Fase 2** | UDP para o driver, Moonlight/Apollo |
| `NSBluetoothAlwaysUsageDescription` | **Fase 2** | Controles ESP32 e gamepads |
| `UISupportedInterfaceOrientations` = retrato + paisagem esq./dir. | **Fase 2** | Telas comuns em retrato (como no Android); VR em paisagem. A trava por tela fica em `AppDelegate`/`OrientationLock` |
| `UIRequiresFullScreen = true`, `UIRequiredDeviceCapabilities = [arm64]` | **Fase 2** | Sem `arkit` obrigatório, para o 3DoF funcionar sem ARKit |
| `MinimumOSVersion` = 15.0 | **Fase 2** | Exigência do MediaPipe Tasks |
| `NSAppTransportSecurity` → `NSAllowsLocalNetworking` | Fase 3 | HTTP 47989 do Apollo, quando o cliente HTTP existir |
| `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace` | Fase 8 | Músicas do StormSaber |
| `GCSupportsControllerUserInteraction` | Fase 8 | Gamepads |
| `NSBonjourServices` | só se a descoberta (F-ML-03) for implementada | mDNS |

**Não usar:** `com.apple.developer.networking.multicast`, `increased-memory-limit` e outros entitlements que exigem aprovação ou conta paga (ver L-06 e L-09).

## 6. Como compilar

### 6.1 No GitHub Actions (caminho principal, a partir do Windows)
1. Criar um repositório no GitHub (de preferência **privado** no início; ver §8) e enviar esta pasta (instruções exatas em `PHASE_2_REPORT.md` §9).
2. Em **Actions → iOS → Run workflow** (ou num `push` em `main`).
3. Ao terminar, baixar o artefato `StormVR-<commit>-unsigned-ipa`. Ele contém o `.ipa`, o `BUILD_INFO.txt` e o `ipa-verification.json`.

### 6.2 Num Mac (opcional)
```bash
cd Source/ios
bash ThirdParty/build_native.sh            # ~10–20 min na primeira vez
bash ThirdParty/fetch_resources.sh
xcodegen generate --spec project.yml
open StormVR.xcodeproj                       # ou xcodebuild como no workflow
```

## 7. Assinatura e instalação (no Windows do usuário)

### 7.1 Sideloadly (Apple ID gratuito)
1. Instalar o Sideloadly e as versões do **iTunes e iCloud baixadas do site da Apple** (não as da Microsoft Store), como pede o Sideloadly no Windows.
2. Conectar o iPhone por cabo, desbloquear e tocar em **Confiar neste computador**.
3. Arrastar o `StormVR-…-unsigned.ipa` para o Sideloadly, escolher o iPhone e informar o Apple ID. As credenciais ficam só no computador do usuário; nunca no repositório ou no CI.
4. No iPhone: **Ajustes → Geral → VPN e Gerenciamento de Dispositivo** → confiar no perfil do desenvolvedor (o seu Apple ID).
5. iOS 16 ou mais novo: ativar o **Modo Desenvolvedor** (Ajustes → Privacidade e Segurança → Modo Desenvolvedor) e reiniciar.
6. Limites do Apple ID gratuito: o app expira em **7 dias** (reinstalar ou renovar); no máximo **3 apps** sideloaded ativos; **10 App IDs** novos por semana. O Sideloadly pode trocar o bundle ID automaticamente na assinatura, sem afetar o app.

### 7.2 SideStore
1. Instalar e parear o SideStore conforme a documentação vigente (arquivo de pareamento e VPN local).
2. Abrir o `.ipa` no SideStore. A renovação de 7 dias é feita pelo próprio SideStore.

### 7.3 Primeira abertura (o que conferir)
- A tela inicial abre em retrato com o visual do Android.
- **Diagnóstico** mostra o commit do build, "Aparelho físico", "arm64", as versões de moonlight-common-c (`&corever=1`), Opus e OpenSSL, o modelo com SHA-256 conferido e o teste do MediaPipe.
- As funções ainda não portadas aparecem como **Indisponível — Fase N**.

## 8. Segurança do CI e do repositório
- Sem segredos no workflow (`check_project.py` reprova qualquer `secrets.`). Permissões mínimas do token (`contents: read`).
- Nenhum certificado, perfil ou Apple ID entra no CI.
- **Atenção:** `Source/esp32_firmware/include/config.h` (arquivo original, não pode ser alterado) contém credenciais de Wi-Fi reais do autor original. Elas já são públicas no upstream, mas um repositório novo as replicaria. Recomendação: repositório **privado**. O arquivo não entra no app iOS.
- Licença: o StormVR é **AGPL-3.0** (`LICENSE` da raiz). O código-fonte correspondente é oferecido pela tela **Sobre** (link para o commit exato do build) e pelo próprio repositório. Se o IPA for entregue a outras pessoas, o código precisa estar acessível a elas (repositório público ou cópia do fonte junto do IPA).
