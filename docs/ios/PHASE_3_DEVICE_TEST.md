# Fase 3 — Roteiro de teste no aparelho (Windows 11 + iPhone SE 2020)

> Este roteiro valida no mundo real o que os testes automatizados não podem provar: que o **driver SteamVR** recebe os
> pacotes do iPhone e que o **Apollo real** pareia e lista os apps. Nada aqui vira `DEVICE_VERIFIED` sem o seu retorno.
> Tempo estimado: 30–45 min. Você precisa do PC com SteamVR + driver StormVR e do Apollo instalado.

## 0. Antes de começar

1. **Instale o IPA novo** pelo Sideloadly, como na Fase 2 (`INSTALAR_NO_IPHONE.md`). O arquivo está em
   `C:\Projetos\StormVR-iOS\artifacts\` (o caminho exato está no `PHASE_3_REPORT.md` §6). Ele substitui o app anterior.
2. **Mesma rede:** o iPhone e o PC precisam estar no **mesmo Wi-Fi** (não use a rede de convidados do roteador).
3. **IP do PC:** no PC, abra o PowerShell e rode:
   ```powershell
   Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -match 'Wi-Fi|Ethernet' } | Select-Object InterfaceAlias, IPAddress
   ```
   Anote o IP (ex.: `192.168.0.10`).
4. **Rede privada no Windows:** Configurações > Rede e Internet > Wi-Fi (ou Ethernet) > sua rede > **Tipo de perfil de rede: Privada**.
   Em rede "Pública" o Windows bloqueia o celular.

---

## Parte A — SteamVR (driver StormVR)

### A.1 Preparar o PC
1. **Firewall (uma vez):** abra o **PowerShell como administrador** e rode:
   ```powershell
   New-NetFirewallRule -DisplayName "StormVR UDP 5555-5558" -Direction Inbound -Protocol UDP -LocalPort 5555-5558 -Action Allow -Profile Private
   ```
   (Para desfazer depois: `Remove-NetFirewallRule -DisplayName "StormVR UDP 5555-5558"`.)
2. Abra o **SteamVR** com o driver StormVR instalado. Anote **qual driver** você usa:
   - **(a)** o pacote da release **v0.4** (`driver.stormvr.para.pc.zip`, tem `stormvr_agent.exe`), ou
   - **(b)** um driver compilado de `Source/pc_driver` (sem o agente).
3. Deixe aberto o log do driver para conferir: `C:\Program Files (x86)\Steam\logs\vrserver.txt`
   (se o Steam estiver em outra pasta, é `<pasta do Steam>\logs\vrserver.txt`). Para acompanhar ao vivo, no PowerShell:
   ```powershell
   Get-Content "C:\Program Files (x86)\Steam\logs\vrserver.txt" -Wait -Tail 0 | Select-String "recebendo de|Controle|STORMVR|recusad"
   ```

### A.2 No iPhone
1. Abra o StormVR > na tela inicial, toque em **📡 Testar conexão com o SteamVR**.
2. Confirme o aviso laranja: **"Pacotes sintéticos de diagnóstico"**. Eles **não são rastreamento**: a cabeça fica parada olhando para a frente, as mãos não aparecem e o controle fica parado.
3. Digite o **IP do PC**. A porta da cabeça é 5556; não mude.
4. Toque em **Abrir conexão (4 sockets UDP)**.
   - **Na primeira vez o iOS pergunta se o StormVR pode acessar a Rede Local: toque em Permitir.** Se você negou: Ajustes > Privacidade e Segurança > Rede Local > StormVR (ligar) e repita.
   - Esperado: em cada canal, **Socket = "socket preparado"** e a escada de evidência com 1 barra verde.

### A.3 Testes (faça na ordem e anote o que aparece)

| # | No iPhone | Esperado no iPhone | Esperado no PC |
|---|---|---|---|
| A1 | **Cabeça** > "Enviar rajada de teste" | Enviados ≈ 180 (≈ 10,8 KB), erros 0. Evidência: **"pacote enviado"** (o driver não responde à cabeça; isso é normal) | `vrserver.txt`: **`Pose da cabeca: recebendo de <IP do iPhone>`**. O headset do SteamVR aparece olhando para a frente por alguns segundos |
| A2 | **Mãos** > rajada | Enviados ≈ 180 (≈ 16,5 KB), erros 0. Evidência: "pacote enviado" | `vrserver.txt`: **`Maos rastreadas: recebendo de <IP>`**. Nenhuma mão aparece (de propósito) |
| A3 | **Controle direito** > rajada | Enviados ≈ 180, erros 0. **Recebidos ≥ 1**, "Última resposta: KbtCommand SET_MODE canal=…" (AUTO, STEAMVR ou ANDROID, conforme o menu do driver). Evidência: **"recebimento confirmado pelo driver (KbtCommand)"** (4 barras) | `vrserver.txt`: `Controle <IP> (celular) ocupa a mao DIREITA`, `Controle ... conectado: <IP>` e `Canal do ESP32 (...)`. **Driver v0.4:** pode abrir a janela **"StormVR - permitir controle?"** (veja A.4) |
| A4 | **Controle esquerdo** > rajada | Enviados ≈ 180, erros 0. A resposta do driver pode aparecer **no canal do controle direito**: o driver identifica o aparelho só pelo IP e responde primeiro pelo socket da porta 5555 (`driver.cpp:1328`). Anote em qual canal chegou | `Controle <IP> (celular) ocupa a mao ESQUERDA` |
| A5 | Toque em **Parar e fechar os sockets**, depois **Abrir conexão** de novo e repita A1 | A **sessão** muda (número novo) e o seq recomeça | O driver aceita de novo (nova sessão) |
| A6 | Com a conexão aberta, **desligue o Wi-Fi** do iPhone por 10 s e ligue | "Rede do celular" muda para "sem rede"; sockets em "aguardando rede" e depois "socket preparado" de novo; rajadas sem Wi-Fi contam **erros** (não "enviados") | — |
| A7 | Com a conexão aberta, vá para a tela inicial do iPhone e volte | O registro mostra "fim: app em segundo plano" (sockets fechados com segurança) | — |
| A8 | Digite um IP errado (ex.: `192.168.0.250`) e rajada na cabeça | Envios podem contar como "enviados" (UDP não confirma); **evidência nunca passa de "pacote enviado"** e o controle não recebe resposta | Nada no log |

Quando conferir no PC, toque em **"Marcar: confirmei no SteamVR / log do driver"** no canal correspondente. Isso marca a 5ª barra (**validado por você**); o app nunca marca sozinho.

### A.4 Driver v0.4: janela de autorização (não é contorno)
A release v0.4 do driver traz `stormvr_agent.exe` e a opção `ctl_require_auth`. As mensagens do próprio agente dizem que um
celular "quer funcionar como CONTROLE deste PC" e pedem **"Permitir?"** ao dono do PC. É o mecanismo normal do driver:
- Se a janela **"StormVR - permitir controle?"** aparecer no PC durante A3/A4, **clique em Sim** — você é o dono do PC e está autorizando o seu próprio iPhone. O agente grava isso no `authorized.txt` dele.
- Anote se a janela apareceu e se o A3 só passou a mostrar "confirmado pelo driver" **depois** de clicar em Sim.
- Anote também se **cabeça e mãos (A1/A2)** funcionaram **sem** janela (as strings do agente só falam de controle; isso precisa da sua confirmação).
- O app iOS **não** imita o agente nem o protocolo de busca da v0.4 (não há código-fonte publicado; ver `LIMITATIONS.md` L-19).

### A.5 Copiar o relatório
No fim, toque em **Copiar relatório e registro** e cole o texto na resposta (ele contém só IP do PC, portas, ids aleatórios do app e os contadores — nada de senha).

---

## Parte B — Apollo (pareamento e lista de apps)

### B.1 Preparar o PC
1. Abra o **Apollo** (ele roda como serviço; o painel fica em **https://localhost:47990** no navegador do PC — aceite o aviso de certificado do próprio Apollo **no PC**, isso é do painel dele).
2. Firewall: o instalador do Apollo costuma criar as regras. Se o iPhone não encontrar o PC, rode no PowerShell (administrador):
   ```powershell
   New-NetFirewallRule -DisplayName "Apollo TCP" -Direction Inbound -Protocol TCP -LocalPort 47984,47989,47990,48010 -Action Allow -Profile Private
   ```
3. Anote a **versão do Apollo** (canto do painel) — e, se tiver, a do Sunshine.

### B.2 Testes no iPhone (tela inicial > quadro **📺 Moonlight**, que agora diz "Parcial")
Confirme no topo o aviso: **"Streaming de vídeo e áudio chega na Fase 6"** e a nota de que a busca automática ainda não existe.

| # | Ação | Esperado |
|---|---|---|
| B1 | Digite o IP do PC e toque em **Adicionar** | O PC aparece com o **nome do PC**, "Apollo/Sunshine 7.x…" e **"não pareado"** (laranja). Se aparecer "offline", anote a mensagem exata |
| B2 | Toque em **Parear** | Abre a tela com um **PIN de 4 dígitos** grande e "Aguardando o PIN no PC…" |
| B3 | **PIN errado de propósito:** no painel do Apollo > **PIN** (Pareamento), digite **outro** número (ex.: troque o último dígito), um nome qualquer, e envie | No iPhone: **"PIN incorreto…"**; o PC continua "não pareado" |
| B4 | **Cancelar:** toque em Parear e depois em **Cancelar** sem digitar nada no PC | "Pareamento cancelado."; continua "não pareado". O app não trava |
| B5 | **Pareamento certo:** Parear > no Apollo > PIN, digite **exatamente** o PIN mostrado e um nome (ex.: `iPhone SE`) | A tela do PIN fecha sozinha; mensagem "Pareado com <PC>"; status **"pareado"** (verde). No painel do Apollo, o aparelho aparece na lista de clientes |
| B6 | Toque em **Apps** | Lista real dos apps do Apollo (ex.: Desktop, Steam Big Picture) **com as capas**. Tocar num app mostra "Abrir e transmitir apps chega na Fase 6. **Nada foi iniciado no PC.**" — confira que nada abriu no PC |
| B7 | **Fechar e reabrir o app:** feche o StormVR pelo seletor de apps e abra de novo > Moonlight | O PC continua na lista e **"pareado"**, sem pedir PIN |
| B8 | **Reiniciar o Apollo** (no PC, reinicie o serviço/app do Apollo ou o PC) > no iPhone, atualizar (↻) | Durante a reinicialização: "offline" com mensagem clara; depois volta para **"pareado"** |
| B9 | **Servidor indisponível:** feche o Apollo > atualizar | "offline" com mensagem do tipo "conexão recusada" ou "tempo esgotado", sem travar. Abra o Apollo de novo |
| B10 | **Desparear:** menu (…) > **Desparear** | "O PC esqueceu este celular."; status "não pareado"; no painel do Apollo o cliente some da lista |
| B11 | **Parear de novo** (repita B5) | Pareia de novo normalmente |
| B12 | **Remover:** menu (…) > **Remover da lista** | Some da lista. Adicione de novo pelo IP: aparece como **"não pareado"** aqui (o certificado foi apagado deste celular), mesmo que o Apollo ainda lembre do iPhone |
| B13 | **(Opcional) Certificado inesperado:** só se aceitar resetar o Apollo — no painel, use a opção de redefinir credenciais/certificado, ou reinstale | Com o PC pareado antes, o app mostra "não pareado" e a nota **"O PC não reconhece mais este celular… Pareie de novo."**; a lista de apps **não** abre (o app recusa o certificado novo). Parear de novo resolve |

### B.3 Anote
- Versão do Apollo e do Windows.
- Para cada B1–B13: **ok** / **falhou** + o texto exato que apareceu.
- Se possível, uma captura da tela de apps (B6) e da lista de clientes no painel do Apollo (B5/B10).

---

## Como responder

Copie e preencha:

```
DRIVER: (a) v0.4  /  (b) compilado do Source/pc_driver
A1 cabeça: ok/falhou — log "Pose da cabeca: recebendo de ..."? sim/não
A2 mãos: ok/falhou — log "Maos rastreadas: recebendo de ..."? sim/não
A3 controle direito: evidência = ... ; janela "permitir controle?" apareceu? sim/não ; cliquei Sim? sim/não
A4 controle esquerdo: ...
A5 nova sessão: ...
A6 Wi-Fi off/on: ...
A7 segundo plano: ...
A8 IP errado: ...
(cole aqui o "Copiar relatório e registro")

APOLLO versão: ...
B1 ... B13: ok/falhou + mensagem
```

Com isso eu atualizo `FEATURE_PARITY.md` e o `PHASE_3_REPORT.md` com o que foi **validado no aparelho** e o que falhou. A Fase 4 só começa com a sua autorização.
