# StormVR iOS — Roteiro físico da revisão da Fase 3 (R1–R8)

**IPA:** `C:\Projetos\StormVR-iOS\artifacts\StormVR-c6fd26c2e51c-unsigned.ipa`
- Commit c6fd26c, CI 47323308764.
- SHA-256 `80f24a0e8ba34c360af967e84e9a4c34eb9a6fcdf9de8d4452de6b7a3bcf01ae`.

Os commits posteriores (cbe5c16 e seguintes) só mudam documentação: este IPA corresponde ao código atual.

**Resultados (2026-12-04): `PHASE_3_REVIEW_DEVICE_RESULTS.md`.** Build atual depois do roteiro: 3440e0b (CI 47335455197), IPA `C:\Projetos\StormVR-iOS\artifacts\StormVR-3440e0b-unsigned.ipa`. Use-o para o R5a.

**Nota do R8:** o zip da v0.4 não traz `driver.vrdrivermanifest` nem `resources/`. Ao instalar, copie esses dois do backup para a pasta nova (ver resultados).

**A Fase 4 não está autorizada.** Este roteiro valida só a revisão da Fase 3.

Ordem sugerida: R7 → R1 → R2 → R3 → R5 → R4 → R6 → R8. O R8 fica por último porque troca o driver e depois o restaura.

Em cada teste, copie o relatório do app ("Copiar relatório e registro"), quando houver, e anote o que viu. Nenhum resultado é presumido: o que não for observado fica PENDING.

---

## Preparação (uma vez)

**iPhone:**
1. Instale o IPA pelo Sideloadly com o seu Apple ID gratuito, como nas vezes anteriores. Ele substitui o app atual. Normalmente os dados ficam, mas se o PC aparecer "não pareado" depois da instalação, pareie de novo antes de começar.
2. Abra o StormVR. Se o iOS pedir acesso à **Rede Local**, toque em **Permitir**.
3. Em **Sobre**, confira que o commit é **c6fd26c**.

**Windows:**
1. Apollo aberto (serviço ApolloService rodando).
2. Descubra o IP do PC em cada rede. No PowerShell:
   ```
   Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike "127.*" -and $_.IPAddress -notlike "169.254.*" } | Select-Object InterfaceAlias, IPAddress
   ```
   - **Wi-Fi de casa:** o endereço da interface "Wi-Fi".
   - **Acesso Pessoal por cabo USB:** o endereço 172.20.10.x da interface Ethernet do iPhone (antes foi 172.20.10.2).

Neste roteiro, `<IP-WIFI>` e `<IP-USB>` significam esses endereços.

---

## R7 — Regressão rápida (faça primeiro)

**Windows:** SteamVR aberto com o driver atual. Apollo aberto.

**iPhone:**
1. Wi-Fi de casa. Abra **Teste de conexão SteamVR**, IP `<IP-WIFI>`, porta da cabeça 5556, toque em **Abrir conexão**.
2. Mande uma **rajada** em cada canal: cabeça, mãos, controle direito, controle esquerdo.
3. **Esperado:**
   - Cabeça e mãos chegam a "pacote enviado".
   - Os dois controles chegam a "recebimento confirmado pelo driver (KbtCommand)".
   - No PC, o `vrserver.txt` mostra as linhas de recebimento (comando abaixo).
4. Toque em **Parar e fechar os sockets**.
5. Na tela **Moonlight**:
   - o PC continua **pareado**;
   - **Apps** abre a lista com capas;
   - "Remover da lista" num PC **pareado** pede confirmação. Toque em **Cancelar**.

**Windows — linhas do driver:**
```
Select-String -Path "C:\Program Files (x86)\Steam\logs\vrserver.txt" -Pattern "Pose da cabeca|Maos rastreadas|ocupa a mao" | Select-Object -Last 8
```

---

## R1 — Rede pelo cabo USB (item 1)

**Windows:**
1. Desligue o Wi-Fi do PC.
2. Ligue o cabo USB no iPhone.
3. Confira o `<IP-USB>` (172.20.10.x).

**iPhone:**
1. Desligue o Wi-Fi do iPhone. Ligue **Ajustes > Acesso Pessoal > Permitir que Outros se Conectem**.
2. Teste de conexão SteamVR, IP `<IP-USB>`, **Abrir conexão**.
3. **Esperado:**
   - "Rede do celular" diz **"Acesso Pessoal com cliente (PC pelo cabo USB ou pelo Wi-Fi do celular)"**, com "+ dados móveis" se houver chip. **Não** pode dizer "só dados móveis".
   - Em cada canal, a linha **"Rota até o PC"** diz "Acesso Pessoal (bridge…)".
   - O registro tem a linha "o IP do PC está na faixa do Acesso Pessoal (172.20.10.x)…".
4. Mande uma rajada no controle direito e confira "confirmado pelo driver".
5. Copie o relatório.

Se a rota aparecer com outro nome (por exemplo, "interface en2"), anote o nome exato: o iOS usou outro nome de interface, e isso precisa ser registrado.

---

## R2 — Queda e volta (itens 2, 3, 4 e rearme da recepção)

**Parte A — queda de rede:**
1. Mesma situação do R1 (cabo) ou do R7 (Wi-Fi). Conexão aberta.
2. Toque em **rajada** na **cabeça**. Logo em seguida, **desligue o Acesso Pessoal** (ou o Wi-Fi do iPhone), espere cerca de 5 s e religue.
3. Durante a queda, **esperado** no canal da cabeça:
   - **Socket:** "socket aberto, mas os envios estão falhando (N seguidos): …", ou um estado de "aguardando rede"/"falhou". **Não** pode ficar "socket preparado"/"pronto" sem aviso.
   - **Erro** em vermelho.
4. Quando a rede voltar, toque em **rajada** de novo. **Esperado:**
   - O erro vermelho some.
   - Aparece **"Último erro (resolvido às HH:MM:SS…)"** em cinza.
   - O contador de erros continua com o total.
5. No **Registro**, os erros repetidos aparecem em **uma** linha `HH:MM:SS.mmm–HH:MM:SS.mmm cabeça :5556 ERRO de envio: … (×N)`, não dezenas de linhas iguais.
6. Copie o relatório.

**Parte B — SteamVR fechado e reaberto (rearme da recepção):**
1. **Windows:** feche o SteamVR.
2. **iPhone:** com a conexão aberta, mande uma **rajada no controle direito**. Esperado: nenhuma confirmação, porque não há driver.
3. **Windows:** abra o SteamVR e espere o ícone do StormVR aparecer.
4. **iPhone:** **sem** tocar em Parar/Abrir, mande outra **rajada no controle direito**. **Esperado:** o canal chega a "recebimento confirmado pelo driver" e "comandos válidos" aumenta.
5. Copie o relatório.

---

## R3 — Histórico de sessões (item 5)

1. Faça uma sessão curta: **Abrir conexão**, uma rajada na cabeça, **Parar**.
2. Faça uma segunda sessão igual.
3. Abra a terceira e toque em **Copiar relatório e registro**. **Esperado:** no fim, "Sessões anteriores (até 5, mais recente primeiro)", com as 2 sessões e seus contadores.
4. Feche o app de vez: deslize para cima no seletor de apps. Abra de novo, entre no teste, abra e copie de novo. **Esperado:** as sessões anteriores continuam lá.
5. Mande o relatório.

---

## R5 — Busca automática (Bonjour): Wi-Fi de casa **e** Acesso Pessoal USB

O app procura o serviço `_nvstream._tcp`, que o Apollo anuncia na rede. A busca não precisa de nenhum entitlement especial (ver o fim deste documento). A confirmação final é este teste.

**R5a — Wi-Fi de casa:**
1. **Windows:** Wi-Fi do PC ligado, Apollo aberto, cabo USB desconectado.
2. **iPhone:** Wi-Fi de casa, Acesso Pessoal desligado. Abra **Moonlight**.
3. **Esperado:** em **"PCs encontrados na rede"**, aparece o nome do PC (o mesmo do Apollo) com `<IP-WIFI>` em alguns segundos. Se o PC já estiver na lista, aparece "na lista".
4. Remova temporariamente o PC da lista, para testar o botão:
   - Remover pede confirmação e apaga o pareamento deste celular.
   - Toque em **Adicionar** no PC encontrado.
   - Confira o IP e pareie de novo com PIN.
   - Ou pule este passo se não quiser parear de novo.

**R5b — Acesso Pessoal USB:**
1. **Windows:** desligue o Wi-Fi do PC. Ligue o cabo.
2. **iPhone:** Wi-Fi desligado, Acesso Pessoal ligado. Abra **Moonlight** (saia e entre na tela para reiniciar a busca).
3. Anote **exatamente** uma destas situações:
   - **(a)** o PC aparece com `<IP-USB>`;
   - **(b)** aparece com outro IP;
   - **(c)** não aparece em 30 s.
4. Em qualquer caso, adicione `<IP-USB>` pelo campo **"Adicionar PC pelo IP"** e confira que o PC fica online. A conexão manual deve sempre funcionar.

Se der (c), a limitação será registrada como "busca automática indisponível pelo Acesso Pessoal USB; use o IP manual". Não muda nada no app: a conexão manual já é o caminho.

**R5c — permissão negada:**
1. iPhone: **Ajustes > Privacidade e Segurança > Rede Local > StormVR**: desligue.
2. Abra Moonlight. **Esperado:** aviso laranja pedindo para ativar a Rede Local, ou nenhum PC encontrado.
3. **Religue** a permissão.

---

## R4 — Despareamento (item 7)

Use o PC pareado pelo Wi-Fi de casa (`<IP-WIFI>`).

1. **iPhone:** Moonlight > (…) no PC > **Desparear no PC**. **Esperado:**
   - Mensagem: "Este PC não aceita despareamento pelo celular… O celular continua pareado. Para revogar o acesso, no PC abra o painel do Apollo… Pareamento por PIN > Gerenciamento de Dispositivos…", com o modelo do iPhone (ex.: `iPhone12,8`).
   - O PC continua **pareado** e **Apps** continua abrindo.
2. **Windows:** abra `https://localhost:47990`, entre com o seu login do painel, vá em **Pareamento por PIN > Gerenciamento de Dispositivos** e apague o aparelho do iPhone (ícone de lixeira).
3. **iPhone:** puxe a lista para atualizar. **Esperado:** "não pareado" e o aviso **"O PC não reconhece mais este celular (aparelho apagado no painel do Apollo ou estado do Apollo perdido)"**.
4. **iPhone:** (…) > **Desparear no PC**. **Esperado:** "O PC já não reconhecia este celular (nada a revogar no PC). O pareamento também foi apagado deste celular." Depois, o item "Desparear no PC" some do menu.
5. **iPhone:** **Parear** de novo (PIN no painel). **Esperado:** pareado.
6. **iPhone:** (…) > **Apagar pareamento só neste celular**. **Esperado:**
   - Confirmação dizendo que **não** revoga no PC e que os outros PCs não são afetados.
   - Toque em **Apagar**: o app mostra "não pareado".
7. **Windows:** no painel, o aparelho **continua listado**. Apague-o.
8. **iPhone:** pareie de novo para os próximos testes.

---

## R6 — B13: certificado do servidor trocado, em ambiente isolado

**Como fica isolado:**
- Uma **segunda instância** do Apollo roda com um arquivo de configuração próprio, guardado em `%USERPROFILE%\StormVR-B13\b13.conf`, que já existe.
- Ela tem certificado, estado, credenciais, apps e log próprios, todos nessa pasta.
- Usa as portas **48989** (HTTP), **48984** (HTTPS) e **48990** (painel), ao lado do seu Apollo, que continua nas portas 47989, 47984 e 47990.
- Nada na pasta `C:\Program Files\Apollo\config` é lido para escrita nem alterado. O serviço ApolloService não é parado.
- Já ensaiei isso no seu PC: a instância subiu, trocou o certificado e foi encerrada, e o seu Apollo continuou com o iPhone pareado.

**Comandos (PowerShell comum, não precisa ser administrador):**
- **Iniciar a instância de teste:**
  ```
  $d = "$env:USERPROFILE\StormVR-B13"
  (Start-Process "C:\Program Files\Apollo\sunshine.exe" -ArgumentList "`"$d\b13.conf`"" -WorkingDirectory "C:\Program Files\Apollo" -WindowStyle Hidden -PassThru).Id | Set-Content "$d\pid.txt"
  ```
- **Parar só a instância de teste** (usa o PID salvo; não toca no ApolloService):
  ```
  Stop-Process -Id (Get-Content "$env:USERPROFILE\StormVR-B13\pid.txt")
  ```
- **Trocar o certificado da instância de teste** (com ela parada):
  ```
  Remove-Item "$env:USERPROFILE\StormVR-B13\credentials\cacert.pem","$env:USERPROFILE\StormVR-B13\credentials\cakey.pem"
  ```
- **Conferir o seu Apollo principal** (deve responder 200 em qualquer momento):
  ```
  (Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:47989/serverinfo").StatusCode
  ```

**Passos:**
1. **Windows:** inicie a instância de teste. Abra `https://localhost:48990` (aceite o aviso de certificado do navegador). É o painel **da instância de teste**: na primeira vez ele pede para criar usuário e senha **só dela**. O login do seu Apollo não muda.
2. **iPhone (Wi-Fi de casa):** Moonlight > **Adicionar PC pelo IP** > `<IP-WIFI>:48989`. **Esperado:** aparece um PC **"StormVR-B13"**, "não pareado". Ele também pode aparecer em "PCs encontrados na rede" como `<IP-WIFI>:48989`.
3. **iPhone:** **Parear** na B13. **Windows:** digite o PIN no painel **da porta 48990**. **Esperado:** B13 pareado e **Apps** abre.
4. Confira que o PC normal (`<IP-WIFI>`, sem porta) continua **pareado**.
5. **Windows:** pare a instância de teste, troque o certificado e inicie de novo.
6. **iPhone:** atualize a lista. **Esperado:**
   - B13: "não pareado", com o aviso **"O certificado deste PC mudou (Apollo reinstalado, configuração apagada ou outro PC neste IP). O celular não aceitou o certificado novo…"**.
   - **Apps** não aparece.
   - O PC normal continua **pareado** e abre **Apps**.
7. **iPhone:** B13 > (…) > **Desparear no PC**. **Esperado:** "O certificado deste PC mudou… Nada foi alterado".
8. **iPhone:** **Parear** a B13 de novo (PIN no painel 48990). **Esperado:** pareia e Apps abre.
9. **Limpeza:**
   - **iPhone:** B13 > Remover da lista > Remover.
   - **Windows:** pare a instância e apague a pasta:
     ```
     Stop-Process -Id (Get-Content "$env:USERPROFILE\StormVR-B13\pid.txt")
     Remove-Item "$env:USERPROFILE\StormVR-B13" -Recurse
     ```
   - Confira o seu Apollo principal (200) e que o PC normal continua pareado no iPhone.

Se o iPhone não alcançar a porta 48989 (B13 offline), **não** mexa no firewall: me mande a mensagem. As regras do Apollo são por programa e devem cobrir o mesmo `sunshine.exe` [I].

---

## R8 — Driver oficial v0.4 (backup, instalação, validação, restauração)

**Nada é substituído automaticamente:** você executa cada comando.

**Estado atual do seu PC (lido em 2026-12-04, sem alterar nada):**
- Driver instalado em `C:\Program Files (x86)\Steam\steamapps\common\SteamVR\drivers\stormvr`. É o compilado do fonte publicado: o SHA-256 da `driver_stormvr.dll` começa com `0703C6FDBAAC266B`.
- Configuração do driver em `%LOCALAPPDATA%\StormVR` (`keys.ini` e `state.ini`). A v0.4 lê os mesmos arquivos e pode gravar chaves novas, por isso entra no backup.
- `%APPDATA%\StormVR` **não existe**. A v0.4 grava lá o `authorized.txt`.
- O agente da v0.4 não está registrado na inicialização do Windows (`HKCU\...\Run\StormVRAgent` não existe).

**R8.0 — Preparação.** Use o **Terminal (Administrador)**: a pasta do SteamVR fica em Program Files.
```
Get-Process vrserver, vrmonitor, vrcompositor -ErrorAction SilentlyContinue
```
Se aparecer algo, feche o SteamVR e repita até não aparecer nada.

**R8.1 — Backup:**
```
$sv = "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\drivers"
$bk = "$env:USERPROFILE\StormVR-R8-backup"
New-Item -ItemType Directory $bk
Copy-Item "$sv\stormvr" "$bk\stormvr" -Recurse
Copy-Item "$env:LOCALAPPDATA\StormVR" "$bk\LocalAppData-StormVR" -Recurse
(Get-FileHash "$bk\stormvr\bin\win64\driver_stormvr.dll").Hash
(Get-ChildItem "$bk\stormvr" -Recurse -File).Count
```
**Esperado:** o hash começa com `0703C6FDBAAC266B` e a contagem é 18. Se não bater, pare e me mande a saída.

**R8.2 — Baixar e conferir a v0.4 oficial:**
1. Baixe `driver.stormvr.para.pc.zip` em https://github.com/oluke0f-art/StormVR/releases/tag/v0.4 para a pasta Downloads.
2. Confira a integridade:
   ```
   (Get-FileHash "$env:USERPROFILE\Downloads\driver.stormvr.para.pc.zip").Hash
   ```
   **Esperado:** `C937F191F2D8DD999800BCC3CA162525BC0F089F1AC3659524869BD6EBE584A0` (o mesmo SHA-256 que o GitHub publica para o arquivo).
3. Extraia:
   ```
   Expand-Archive "$env:USERPROFILE\Downloads\driver.stormvr.para.pc.zip" "$env:USERPROFILE\StormVR-v04"
   ```

**R8.3 — Instalar a v0.4 (manual):**
```
Remove-Item "$sv\stormvr" -Recurse
Copy-Item "$env:USERPROFILE\StormVR-v04\stormvr" "$sv\stormvr" -Recurse
(Get-FileHash "$sv\stormvr\bin\win64\driver_stormvr.dll").Hash
```
**Esperado:** o hash começa com `C3B2F6B091DBD50E` (a DLL da v0.4).

**R8.4 — Validar:**
1. **Windows:** abra o SteamVR. Anote se abriu algum painel web, alguma janela do agente ou alguma pergunta.
2. **iPhone (Wi-Fi de casa):** Teste de conexão SteamVR, `<IP-WIFI>`, **Abrir conexão**.
3. Rajada no **controle direito**.
   - **Se aparecer no PC a caixa "StormVR - permitir controle?"**, leia o texto e clique **Sim**. Essa é a autorização legítima do próprio driver. O app não contorna nem imita nada.
   - Depois, mande outra rajada no controle direito.
4. Rajada no **controle esquerdo**, na **cabeça** e nas **mãos**.
5. **Windows:**
   ```
   Select-String -Path "C:\Program Files (x86)\Steam\logs\vrserver.txt" -Pattern "stormvr|Pose da cabeca|Maos rastreadas|ocupa a mao|BLOCKED|autoriz" | Select-Object -Last 30
   Get-Process stormvr_agent -ErrorAction SilentlyContinue
   reg query HKCU\Software\Microsoft\Windows\CurrentVersion\Run /v StormVRAgent
   Get-Content "$env:APPDATA\StormVR\authorized.txt" -ErrorAction SilentlyContinue
   ```
6. **Anote e me mande:**
   - se a pergunta apareceu e o texto exato;
   - a evidência de cada canal no app ("pacote enviado" ou "confirmado pelo driver");
   - se cabeça e mãos foram registradas no `vrserver.txt` **antes** ou só **depois** do "Sim";
   - se os controles aparecem como "celular" ("Controle … (celular) ocupa a mao …");
   - o relatório copiado do app;
   - a saída do passo 5. O `authorized.txt` deve conter só o IP do iPhone ou um identificador; não mande se houver outra coisa.

**R8.5 — Restaurar o driver atual.** Faça sempre, mesmo se algo falhar. Use o Terminal (Administrador), com o SteamVR **fechado** (confira com o comando do R8.0):
```
$sv = "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\drivers"
$bk = "$env:USERPROFILE\StormVR-R8-backup"
Get-Process stormvr_agent -ErrorAction SilentlyContinue | Stop-Process
if (Test-Path "$sv\stormvr\bin\win64\stormvr_agent.exe") { & "$sv\stormvr\bin\win64\stormvr_agent.exe" --uninstall }
reg delete HKCU\Software\Microsoft\Windows\CurrentVersion\Run /v StormVRAgent /f
Remove-Item "$sv\stormvr" -Recurse
Copy-Item "$bk\stormvr" "$sv\stormvr" -Recurse
Remove-Item "$env:LOCALAPPDATA\StormVR" -Recurse
Copy-Item "$bk\LocalAppData-StormVR" "$env:LOCALAPPDATA\StormVR" -Recurse
Remove-Item "$env:APPDATA\StormVR" -Recurse -ErrorAction SilentlyContinue
```
O `reg delete` pode dizer que o valor não existe; isso é normal.

**Conferir a restauração:**
```
(Get-FileHash "$sv\stormvr\bin\win64\driver_stormvr.dll").Hash
(Get-ChildItem "$sv\stormvr" -Recurse -File).Count
reg query HKCU\Software\Microsoft\Windows\CurrentVersion\Run /v StormVRAgent
Test-Path "$env:APPDATA\StormVR"
Get-Process stormvr_agent -ErrorAction SilentlyContinue
```
**Esperado:**
- hash começando com `0703C6FDBAAC266B`;
- 18 arquivos;
- a consulta do registro diz que o valor não existe;
- `False`;
- nenhum processo.

Depois, abra o SteamVR e repita o **R7 passo 1–3**, para confirmar que o driver atual voltou a funcionar.

**Limpeza** (só depois de confirmar a restauração):
```
Remove-Item "$env:USERPROFILE\StormVR-v04" -Recurse
Remove-Item "$env:USERPROFILE\StormVR-R8-backup" -Recurse
```

---

## Notas de verificação (pontos 1, 5 e 6 da revisão)

**Rearme da recepção UDP após erro (`PCLink.receive`) — revisado, sem alteração de código:**
- **Sem loops simultâneos:** cada conexão tem **uma** cadeia de recepção. `receive` é chamado só ao abrir a conexão e de dentro do próprio retorno. Cada retorno agenda **no máximo um** sucessor: imediato sem erro, ou após 200 ms com erro, nunca os dois.
- **Sem tarefas órfãs ativas:** o rearme atrasado guarda só referências fracas (`weak self`, `weak conn`). Antes de rearmar, ele confere, na mesma fila serial do link, que o link está rodando (`running`) e que aquela conexão ainda é a atual (`connections[c] === conn`). Um rearme pendente vira no máximo um bloco vazio que termina em até 200 ms.
- **Encerramento e segundo plano:**
  - `stop()` roda na mesma fila serial, põe `running = false`, cancela as conexões e esvazia `connections`.
  - O app chama `stop()` ao sair da tela e ao entrar em segundo plano (`didEnterBackgroundNotification`).
  - Depois disso nenhum rearme passa da verificação.
  - Na reconexão após `.failed`, a conexão antiga deixa de ser a atual e a cadeia dela para.
  - Parar e abrir de novo em menos de 200 ms também é seguro: a conexão nova é outra.
- **Memória:** no máximo um bloco pendente por canal (4 canais), sem acúmulo.
- **Limite conhecido:** se o iOS devolver erro de recepção continuamente numa conexão que segue "pronta", o rearme repete a cada 200 ms (5/s) até a conexão falhar, ser reaberta ou o link parar. O custo é fixo e não há crescimento de memória.
- **Teste:** `testReceptionAndErrorStateRecoverAfterThePeerComesBack` (CI 47323308764). Validação física: R2 parte B.

**Busca automática com Apple ID gratuito:**
- O IPA não pede nenhum entitlement. Ele é entregue sem assinatura, e o Sideloadly assina com o perfil gratuito.
- A busca usa duas chaves do **Info.plist**, que não são entitlements e não dependem do tipo de conta:
  - `NSBonjourServices` (`_nvstream._tcp`), conferida pelo `verify_ipa.py` no CI e localmente;
  - `NSLocalNetworkUsageDescription`.
- `NWBrowser` com Bonjour usa o serviço de mDNS do próprio iOS e não abre socket multicast. O entitlement `com.apple.developer.networking.multicast`, que a conta gratuita não tem, só é exigido para enviar ou receber multicast/broadcast diretamente.
- A base é a documentação da Apple sobre privacidade da rede local **[I]**. O app já funciona na rede local com a assinatura gratuita (Parte A), mas a busca em si só fica confirmada pelo **R5a**.

**Sunshine:** compatível pela leitura do código (`PHASE_3_REVIEW.md` §12). Continua **PENDING** e **não** está marcado como validado fisicamente em nenhum documento.
