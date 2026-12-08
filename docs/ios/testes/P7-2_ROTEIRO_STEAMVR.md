# P7-2 — Roteiro curto: Modo PC (SteamVR) com os dois olhos

**Objetivo:** confirmar no aparelho que o Modo PC mostra a imagem estéreo do SteamVR e que a cena responde à cabeça.
**Não aprova nada sozinho:** o item só muda de estado com evidência física (fotos/vídeo da tela e a linha de informações do menu).
**Não altera o driver** instalado nem o firewall; usa o que já está no PC.

Nomes genéricos: `<nome-do-PC>` e `<IP-do-PC-no-Wi-Fi>`.

## Antes de começar
- PC com o driver StormVR já instalado (o mesmo da Fase 7) e o Apollo pareado com o iPhone.
- iPhone e PC na mesma rede Wi-Fi.
- O VR Box **não é necessário** para este teste: dá para olhar a tela do iPhone na mão.

## Passos
1. **Iniciar o SteamVR** no PC. Esperar o status ficar verde para o headset StormVR (o ícone do headset aceso).
   - Se a janela do compositor aparecer **vermelha/congelada**, é a janela do SteamVR travada pelo Windows 11 (já tratada pelo KeepAlive do driver). Mova o mouse sobre ela uma vez.
2. **Identificar o monitor do headset:**
   - Configurações do Windows › Sistema › Tela. O driver cria uma saída do tamanho configurado no painel do driver (largura × altura do HMD).
   - Anote o número da tela (ex.: "Tela 2").
3. **Configurar o Apollo para capturar esse monitor:**
   - Painel web do Apollo › Configuration › Audio/Video › *Display/Output name*: escolha a saída do headset (anotada no passo 2).
   - Salvar e reiniciar o Apollo, se ele pedir.
4. **No iPhone** (como no Android): PC pareado no Moonlight e o app escolhido em "App para a TV da Sala 3D" (ex.: *Desktop*). Na tela inicial: IP do PC, **6DoF** e **Abrir rastreamento 6DoF**. A Sala abre em tela cheia com o Moonlight na telona e o Modo PC ligado.
5. **Confirmar os dois olhos:** a imagem deve ter **duas vistas lado a lado** (olho esquerdo e direito, com a deformação da lente do driver). Uma imagem só = o Apollo está capturando o monitor errado (volte ao passo 3).
6. **Confirmar a cabeça:** gire o iPhone. A cena do SteamVR (o "home" ou a grade) deve girar junto. O ícone do headset no SteamVR deve continuar verde.
7. Anote o que der: se a imagem fica fluida e se a cabeça acompanha sem atraso. O botão no canto (Voltar) fecha.

## Caso: PC com um monitor só
- O driver ainda cria a saída do headset; o Windows passa a ter dois monitores (o real + o do headset).
- Se o Apollo só oferece o monitor principal, escolha a saída do headset pelo nome no passo 3. Se ela não aparecer, o Apollo está capturando a tela principal e o teste vai mostrar uma imagem só (resultado "não validado", sem mexer no driver).

## Caso: monitor virtual (sem monitor físico extra)
- Com um monitor virtual (por exemplo o do próprio Apollo/um driver de tela virtual), o Windows pode recusar a resolução do HMD ou limitar a taxa de quadros a 60 Hz.
- Limitações esperadas: imagem estéreo pode chegar com resolução menor; a taxa pode ficar abaixo da do SteamVR. Registre a resolução e o FPS mostrados no menu do app.

## Evidências para registrar
| Item | Resultado (sim/não) | Evidência |
|---|---|---|
| SteamVR verde com o headset StormVR | | foto da janela |
| Apollo capturando a saída do headset | | nome da saída |
| Duas vistas no iPhone (Modo PC) | | foto da tela do iPhone |
| Cena gira com a cabeça | | vídeo curto |
| Linha de informações do menu | | texto |

Enquanto essas linhas não estiverem preenchidas com evidência, **P7-2 continua pendente** e o SteamVR estéreo segue **não validado**.
