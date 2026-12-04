# Fase 4 — Resultados da validação física (iPhone SE 2020)

Aparelho iPhone12,8 (iPhone SE 2020), iOS 18.6.2. App 0.1.0 (10), commit d99b9ad (CI 47360783650). PC <nome-do-PC>
pelo Acesso Pessoal com cabo (172.20.10.2, rota `bridge100`) e pelo Wi-Fi doméstico. Data: 2026-12-04. Roteiro: `PHASE_4_DEVICE_TEST.md`.
Resultados relatados pelo usuário e relatórios copiados do app (trechos abaixo). Em andamento: a fase só é concluída
com a validação final do usuário.

## Resumo
| Item | Resultado | Estado |
|---|---|---|
| D1–D7 3DoF, topo do celular **à esquerda**: yaw esquerda +/direita −, pitch cima +, roll esquerda +, recentro | "certinho" no app **e** no painel do driver (`http://localhost:8787`) | DEVICE_VERIFIED |
| D8 lado errado (topo à direita escolhido, celular segurado com o topo à esquerda) | cena de cabeça para baixo, como previsto (180° em torno da frente); não é defeito: escolher o lado certo | DEVICE_VERIFIED (comportamento esperado) |
| D10 visualização estéreo de diagnóstico | de pé com o lado certo | DEVICE_VERIFIED |
| Convenção do quaternion do CoreMotion (conferência pela gravidade) | "aparelho → mundo (esperada)", 20/0 votos, erro 0,0° nas 3 sessões | DEVICE_VERIFIED |
| S1–S2 6DoF: inicialização e rastreamento normal | ARKit normal em ~1,5–2 s (1280×720 a 60 qps); volta sozinho de "movimento rápido demais" | DEVICE_VERIFIED |
| S3 posição: direita x+, esquerda x−, frente z−, trás z+, agachar y− | confirmado pelo usuário | DEVICE_VERIFIED |
| S5 câmera tapada | "pouca textura ou pouca luz" → **FALLBACK 3DoF** exibido → normal ao destapar; 0 relocalizações absorvidas | DEVICE_VERIFIED |
| S5 continuidade da posição no SteamVR | **pulo** visto no SteamVR (ver abaixo); decisão do usuário: manter (opção 1) | Comportamento do driver original, documentado (L-25) |
| C1 envio | 100 Hz, 0 erros nas 3 sessões (4 643, 6 417 e 8 098 pacotes); 0 rejeitadas, 0 atrasadas, 0 `timeUs` corrigidos | DEVICE_VERIFIED |
| C1 envio pelo **Wi-Fi doméstico** (PC <IP-do-PC-no-Wi-Fi>, rota "Wi-Fi") | 3DoF, 2 min 19 s: 13 879 pacotes a 100 Hz, 0 erros, CPU 22%, 48 MB, latência local 2,4 ms | DEVICE_VERIFIED |
| Desempenho (números medidos, sem metas) | 3DoF: CPU 16%, 46 MB, latência local 2,7 ms; 6DoF: CPU 55–64%, 114–116 MB, latência local 1,1–1,2 ms, atraso da câmera 36–37 ms; térmico normal (sessões de ~1 min) | medido |
| S6–S9, C2, C3, V1–V2 | não executados ainda | PENDING |
| E1–E3 estabilidade 5/15 min | não executados ainda | PENDING |

## Pulo da posição ao perder o rastreamento (decisão do usuário: opção 1)
Causa, conferida no código original (não alterado): sem posição medida, o app envia o pacote como 3DoF (flags 0), igual
ao Android (`PcLink.kt`). O driver, ao receber pacote sem posição, usa `usePos = false` e coloca a cabeça na origem
(só a altura `user_height`) (`driver.cpp`, cálculo de `fp`); quando a posição volta, a cabeça volta para o lugar real.
O pulo é visível no SteamVR e existe igualmente no Android. O protocolo não tem "posição momentaneamente inválida"
(L-25).

Alternativas apresentadas: (2) segurar a última posição como 6DoF por pouco tempo — viola "não apresentar dado antigo
como 6DoF"; (3) alterar o driver para manter a última posição — exige autorização para modificar componente original.
**O usuário escolheu a opção 1 (manter como está, documentado).**

## Observações
- No relatório copiado depois de "Parar", "formato" e "luz" do ARKit aparecem como "—" (o estado da sessão do ARKit é
  descartado ao parar). Só afeta o relatório; o formato aparece no registro ("ARKit iniciado (1280×720 @ 60 qps)").
- O usuário segura o celular com o topo à esquerda (câmera em cima, à esquerda); o padrão do Android é topo à direita.
  O app guarda a escolha (`orient`), como o Android.

## Decisão do usuário sobre o restante (2026-12-04)
Priorizar o porte das próximas fases; os testes físicos longos e os casos de borda (estabilidade, S6–S9, C2, C3, V1–V2)
ficam como pendências P4-1..P4-5 em `VALIDATION_SUMMARY.md`, para depois do Pull Request, com possível ajuda do autor
original. Não estão validados.
