# Como instalar o StormVR no iPhone (Windows + Sideloadly)

Este guia é para quem **não é programador**. Ele explica, passo a passo, como pegar o arquivo do app (`.ipa`) e instalar no iPhone usando um PC com Windows e um **Apple ID gratuito**, sem jailbreak.

Os problemas citados aqui aconteceram de verdade na primeira instalação. Cada um tem a sua solução logo abaixo dele.

> **Estado deste guia (2026-12-03):** todos os passos foram feitos de verdade, num PC com Windows 11 e num iPhone com Apple ID gratuito. O app instalou, abriu, e o Diagnóstico mostrou os valores esperados.

---

## O que você precisa
- Um **PC com Windows** 10 ou 11 (64 bits).
- Um **iPhone com iOS 15 ou mais novo**. O StormVR não roda em versões anteriores.
- Um **cabo USB** que transmita dados (alguns cabos só carregam).
- Um **Apple ID**, a mesma conta da App Store. Pode ser a conta gratuita.
- Internet.

---

## Passo 1: baixar o arquivo do app (`.ipa`)

O app é gerado automaticamente pelo GitHub (GitHub Actions). Para baixar:

1. Abra o repositório no GitHub e clique na aba **Actions**.
2. Clique em **iOS** na lista à esquerda.
3. Clique na execução mais recente com o **✅ verde**.
4. Role até **Artifacts** e clique em **`StormVR-<código>-unsigned-ipa`**. Baixa um `.zip`.
5. Extraia o `.zip`. Dentro está o arquivo **`StormVR-<código>-unsigned.ipa`**: é ele que vai para o iPhone.

> **"Unsigned" (sem assinatura) é normal.** O Sideloadly assina o app com o seu Apple ID na hora de instalar.

**Se você fez um fork do projeto:**
- Num fork, o GitHub Actions vem **desligado**. Vá em **Actions** e clique em **"I understand my workflows, go ahead and enable them"**.
- Depois clique em **iOS → Run workflow → Run workflow** e espere terminar (cerca de 4 a 15 minutos).
- O GitHub só guarda os arquivos (artifacts) por **30 dias**. Depois disso, rode o workflow de novo.
- Em repositório **privado**, cada minuto de Mac conta como **10 minutos** da cota gratuita mensal (2.000 minutos). Um build custa cerca de 4 minutos de Mac, ou seja, cerca de 40 minutos da cota. Em repositório **público**, é grátis.

---

## Passo 2: instalar o Sideloadly

1. Abra **https://sideloadly.io** e clique em **Windows** para baixar o instalador (`SideloadlySetup64.exe`).
2. Instale normalmente (Avançar → Instalar).

---

## Passo 3: instalar o iTunes e o iCloud **do site da Apple** (não da Microsoft Store)

O Sideloadly precisa deles para conversar com o iPhone pelo cabo. **Têm de ser as versões "web", baixadas do site da Apple.** As versões da Microsoft Store **não funcionam**.

### Problema que aconteceu: o Sideloadly mostra `<no devices detected>`
O Sideloadly abriu, mas o campo **iDevice** mostrava `<no devices detected>` mesmo com o iPhone conectado.
**Causa:** o iTunes e o iCloud (versões web) não estavam instalados.
**Solução:** os passos 3.1 a 3.4 abaixo.

### 3.1: desinstalar as versões da Microsoft Store (se existirem)
1. **Iniciar → Configurações → Aplicativos → Aplicativos instalados**.
2. Procure **iTunes**, **iCloud** e **Apple Devices**.
3. Se algum deles tiver vindo da Microsoft Store, clique em **⋯ → Desinstalar**.

### 3.2: instalar o iTunes (web)
1. Abra: **https://www.apple.com/itunes/download/win64**
2. Abra o arquivo baixado e instale (Avançar → Instalar).

### 3.3: instalar o iCloud (web)

#### Problema que aconteceu: não achei o link do iCloud
O link fica **no final da página do Sideloadly**, depois das perguntas frequentes (FAQ), na seção **"Before you install"**. Lá aparecem três links: *Web iTunes 64-bit*, *Web iTunes 32-bit* e **Web iCloud**.

**Atalho:** este é o link direto da Apple, o mesmo que a página do Sideloadly usa:
```
https://updates.cdn-apple.com/2020/windows/001-39935-20200911-1A70AA56-F448-11EA-8CC0-99D41950005E/iCloudSetup.exe
```
1. Abra o `iCloudSetup.exe` baixado e instale.
2. Se no fim pedir login no iCloud, pode fechar. **O login não é necessário.**

### 3.4: reiniciar o PC
**Reinicie o Windows** depois de instalar os dois. Sem reiniciar, o iPhone pode continuar sem ser detectado.

---

## Passo 4: conectar o iPhone
1. Conecte o iPhone ao PC pelo cabo e **desbloqueie a tela**.
2. Se o iPhone perguntar **"Confiar neste computador?"**, toque em **Confiar** e digite o código do iPhone.
3. Abra o Sideloadly. Em **iDevice** deve aparecer o nome do seu iPhone.

**Ainda aparece `<no devices detected>`?**
- Troque o cabo: alguns só carregam e não transmitem dados.
- Use outra porta USB do PC, de preferência uma direto na placa-mãe (atrás do gabinete).
- Abra o **iTunes** uma vez com o iPhone conectado e veja se ele aparece lá. Se nem o iTunes vê o iPhone, o problema é de cabo, driver ou confiança, não do Sideloadly.
- Confira se não sobrou versão da Microsoft Store (Passo 3.1).

---

## Passo 5: instalar o StormVR
1. Arraste o arquivo **`.ipa`** para o quadrado **IPA** do Sideloadly, no canto superior esquerdo.
2. Em **Apple ID**, digite o e-mail da sua conta Apple.
3. **Não mexa em "Advanced Options"**: o padrão já funciona ("Use automatic bundle ID" marcado).
4. Clique em **Start**.
5. Digite a senha do Apple ID. Se pedir, digite também o **código de verificação** que aparece nos seus aparelhos Apple.
   - A senha vai **direto para a Apple**. O StormVR e este projeto nunca recebem a sua senha.
6. Espere aparecer **Done** na parte de baixo do Sideloadly.

---

## Passo 6: liberar o app no iPhone
Na primeira vez, o iPhone bloqueia apps instalados assim. Para liberar:

1. **Ajustes → Geral → VPN e Gerenciamento de Dispositivo**. Em **App de Desenvolvedor**, toque no seu Apple ID, depois em **Confiar**. Em algumas versões do iOS o item se chama **Gerenciamento de Dispositivo** ou **Perfis e Gerenciamento de Dispositivo**; fica perto do fim da tela **Geral**.
2. **iOS 16 ou mais novo:** **Ajustes → Privacidade e Segurança → Modo Desenvolvedor** (bem no final da tela) → ativar → **Reiniciar**. Depois de ligar e desbloquear, toque em **Ativar** e digite o código do iPhone.
   - Se a opção "Modo Desenvolvedor" não aparecer, instale o app pelo Sideloadly pelo menos uma vez (Passo 5) e olhe de novo.

---

## Passo 7: abrir e conferir
1. Abra o **StormVR**.
2. Toque em **🩺 Diagnóstico**. O esperado é:
   - Ambiente: **Aparelho físico**
   - Arquitetura: **arm64**
   - moonlight-common-c: `&corever=1`
   - Opus: **libopus 1.5.2**, OpenSSL: **3.5.10**
   - Modelo `hand_landmarker.task`: **ok … SHA-256 conferido**
3. Toque em **Testar MediaPipe agora**: ele testa o rastreamento de mãos.

---

## Limites do Apple ID gratuito (não são bugs)
| Limite | O que acontece | O que fazer |
|---|---|---|
| **7 dias** | O app para de abrir ("não está mais disponível") | Repita o Passo 5 com o PC e o iPhone. Os dados do app são mantidos |
| **3 apps** ao mesmo tempo | O Sideloadly dá erro de limite de apps | Apague outro app instalado pelo Sideloadly |
| **10 App IDs por semana** | Erro ao instalar muitos apps diferentes | Espere alguns dias |

---

## Problemas já encontrados (resumo)
| Sintoma | Causa | Solução |
|---|---|---|
| Sideloadly mostra `<no devices detected>` | iTunes/iCloud ausentes ou da Microsoft Store | Passo 3 (versões web) e reiniciar |
| Não achei o link do iCloud | O link fica no fim da página do Sideloadly | Usar o link direto do Passo 3.3 |
| No fork, a aba Actions não roda nada | O Actions vem desligado em forks | Ativar em Actions (Passo 1) |
| O app não abre: "Desenvolvedor Corporativo Não Confiável" | O iPhone ainda não confia no seu Apple ID | Passo 6, item 1 |
| Depois de confiar, o app pede o Modo Desenvolvedor | Exigência do iOS 16+ para apps instalados assim | Passo 6, item 2 |
| iPhone sem espaço ("Dados do Sistema" enorme) | Cache acumulado do iOS; não dá para limpar pelo PC | Liberar 1 a 2 GB no próprio iPhone antes de instalar; nos casos graves, só restaurando o iPhone |

*Encontrou outro problema? Anote a mensagem exata e acrescente uma linha nesta tabela.*
