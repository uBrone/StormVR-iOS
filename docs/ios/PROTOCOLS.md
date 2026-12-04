# StormVR — Protocolos reais de comunicação

> Fase 1 (auditoria). Tudo abaixo foi extraído do código-fonte em `Source/`. Nenhum protocolo foi inventado.
> Caminhos relativos a `Source/`. A fonte de verdade é `pc_driver/common/protocol.h`, idêntico a
> `linux_droiddeck/common/protocol.h`. A cópia em `esp32_firmware/include/protocol.h` só não tem a linha `KBT_HEAD_F_EXTRA`.

## 1. Visão geral

| Canal | Transporte | Direção | Conteúdo | Evidência |
|---|---|---|---|---|
| UDP 5555 (`KBT_PORT_PC`, setting `udp_port`) | UDP | ESP32/celular → PC | Controle (mão direita, ou a mão indicada pelo flag) | `protocol.h:8`; `driver.cpp:1251` |
| UDP 5558 (`KBT_PORT_PC_LEFT`, `udp_port_left`) | UDP | ESP32/celular → PC | Controle; tudo que chega aqui é mão **esquerda** | `protocol.h:9`; `driver.cpp:1250-1252` |
| UDP 5556 (`KBT_PORT_HEAD`, `head_port`) | UDP | celular → PC | Pose da cabeça (60 B) | `protocol.h:12`; `driver.cpp:1253` |
| UDP 5557 (`KBT_PORT_HAND`, `hand_port`) | UDP | celular → PC | Mãos rastreadas (92 B) | `protocol.h:113-114`; `driver.cpp:1254` |
| UDP 4210 (`KBT_PORT_ESP`) | UDP | PC → ESP32 | `KbtCommand` (8 B) | `protocol.h:11`; `esp32_firmware/src/main.cpp:284,319-327` |
| UDP (porta de origem do emissor) | UDP | PC → último emissor | `KbtCommand` (8 B) | `driver.cpp:499-509` (`SendCmdTo` usa `s.from`) |
| BLE GATT `7d0e0001-…` | BLE | ESP32 (periférico) ⇄ celular (central) | notify `KbtBlePacket(Q)`; write `[cmd,arg]` | `protocol.h:47-51`; `main.cpp:182-199`; `BleController.kt:35-38` |
| UDP 5555/5558 | UDP | ESP32 (broadcast) ou outro celular → celular do headset | 42 B ou 46 B | `ControllerUdp.kt:25-80`; `VrRoomActivity.kt:1187` (MulticastLock) |
| TCP 47989/47984 + RTSP 48010 + UDP 47998-48010 | GameStream/Moonlight | celular ⇄ Apollo/Sunshine | Vídeo, áudio, entradas | `MoonlightSession.java:81`; `NvHTTP.java:69-73`; `MoonBridge.java:58-73` |
| TCP 8787 | HTTP/JSON | navegador → painel web do PC | Configuração do driver | `pc_driver/web/stormvr_web.py:173-178`. **O app não usa.** |
| Memória compartilhada `Local\StormVRLive` + `%LOCALAPPDATA%\StormVR\*.ini` | IPC local | driver ⇄ painéis | Telemetria e configuração | `common.h:464-523`; `driver.cpp:153-221,283-294`. Não afeta o iOS. |

No código publicado, **não existe** descoberta automática (sem mDNS, Bonjour ou handshake), checksum, ack nem haptics. *(O binário da release v0.4 acrescenta descoberta por broadcast UDP e um agente de autorização no PC, sem fonte publicado; não documentados aqui para não inventar protocolo. Ver `AUDIT.md` §19.)* O driver cria `/output/haptic` (`driver.cpp:863`), mas `RunFrame` apenas registra o evento em log (`driver.cpp:1303-1312`). Também não há Bluetooth Classic/SPP nem WebSocket.

## 2. Regras comuns dos pacotes UDP StormVR

- **Little-endian** em todos os campos. O driver faz `memcpy` direto (x86). O Kotlin usa `ByteOrder.LITTLE_ENDIAN`.
- `#pragma pack(push,1)`, sem padding (`protocol.h:53,154`).
- `float` = IEEE-754 de 32 bits.
- **Tamanho exato obrigatório:** o datagrama precisa ter exatamente `sizeof(struct)`, senão é descartado em silêncio (`driver.cpp:402-404, 581-603`).
- Quaternions sempre na ordem **w, x, y, z**. O driver renormaliza e rejeita norma fora de 0,5–1,5 (`driver.cpp:584-585, 1803-1805`).
- A versão está no último caractere do magic ("…1"). Não há campo de versão.

### 2.1 Magic numbers

| Constante | Valor | Bytes no fio | ASCII |
|---|---|---|---|
| `KBT_MAGIC` | `0x3154424B` | `4B 42 54 31` | "KBT1" |
| `KBT_MAGIC_Q` | `0x3151424B` | `4B 42 51 31` | "KBQ1" |
| `KBT_HEAD_MAGIC` | `0x31485453` | `53 54 48 31` | "STH1" |
| `KBT_HAND_MAGIC` | `0x3148424B` | `4B 42 48 31` | "KBH1" |

### 2.2 Estruturas (transcrição literal de `pc_driver/common/protocol.h`)

```c
#define KBT_MAGIC        0x3154424Bu   // "KBT1"
#define KBT_PORT_PC      5555
#define KBT_PORT_PC_LEFT 5558
#define KBT_PORT_ESP     4210
#define KBT_PORT_HEAD    5556
#define KBT_HEAD_MAGIC   0x31485453u   // "STH1"

#define KBT_BTN_GRIP     (1u << 0)
#define KBT_BTN_TRIGGER  (1u << 1)
#define KBT_BTN_A        (1u << 2)
#define KBT_BTN_B        (1u << 3)
#define KBT_BTN_X        (1u << 4)
#define KBT_BTN_Y        (1u << 5)
#define KBT_BTN_START    (1u << 6)
#define KBT_BTN_L3       (1u << 7)
#define KBT_BTN_R2       (1u << 8)

#define KBT_FLAG_CALIBRATING (1u << 0)
#define KBT_FLAG_MPU_ERROR   (1u << 1)
#define KBT_FLAG_CALIBRATED  (1u << 2)
#define KBT_FLAG_HAND_LEFT   (1u << 3)
#define KBT_FLAG_GAMEPAD     (1u << 4)
#define KBT_FLAG_QUAT        (1u << 5)
#define KBT_FLAG_POS         (1u << 6)

#define KBT_CMD_CALIBRATE_GYRO 1
#define KBT_CMD_SET_MODE       2   // arg[0]: KBT_CH_*
#define KBT_CMD_SET_HAND       3   // arg[0]: 0 = direita, 1 = esquerda
#define KBT_CH_AUTO    0
#define KBT_CH_STEAMVR 1
#define KBT_CH_ANDROID 2

#define KBT_BLE_NAME         "StormVR-Ctl"   // + "-R" ou "-L"
#define KBT_BLE_SERVICE_UUID "7d0e0001-5354-4f52-4d56-525f43544c30"
#define KBT_BLE_DATA_UUID    "7d0e0002-5354-4f52-4d56-525f43544c30"   // NOTIFY
#define KBT_BLE_CMD_UUID     "7d0e0003-5354-4f52-4d56-525f43544c30"   // WRITE [cmd,arg]

#pragma pack(push, 1)
struct KbtPacket {          // 42 B
    uint32_t magic; uint16_t seq; uint16_t buttons;
    uint16_t joyX, joyY;    // ADC 0..4095
    float    rpy[3];        // graus: roll, pitch, yaw
    float    gyro[3];       // graus/s
    uint32_t uptimeMs; int8_t rssi; uint8_t flags;
};
struct KbtPacketQ {         // 46 B
    uint32_t magic; uint16_t seq; uint16_t buttons;
    uint16_t joyX, joyY;
    float    quat[4];       // w,x,y,z (Madgwick, mundo Z = cima)
    float    gyro[3];
    uint32_t uptimeMs; int8_t rssi; uint8_t flags;
};
struct KbtPacketP {         // 54 B
    KbtPacket base;         // flags com KBT_FLAG_POS
    float     pos[3];       // frente, esquerda, cima (m)
};
struct KbtCommand {         // 8 B
    uint32_t magic; uint8_t cmd; uint8_t arg[3];
};
struct KbtHeadPacket {      // 60 B
    uint32_t magic; uint32_t deviceId; uint32_t session; uint32_t seq;
    uint64_t timeUs;        // relógio monotônico do celular em µs
    uint16_t flags; uint8_t trackingMode; uint8_t reserved;
    float    quat[4];       // w,x,y,z em eixos SteamVR (x direita, y cima, -z frente)
    uint32_t recenterCount;
    float    pos[3];        // m, eixos SteamVR, relativa ao último recentro
};
#define KBT_HEAD_F_POS   (1u << 0)
#define KBT_HEAD_F_EXTRA (1u << 1)   // 3DoF + extras: pos[0] = lean (m), pos[1] = altura relativa (m)
#define KBT_HAND_MAGIC   0x3148424Bu
#define KBT_PORT_HAND    5557
#define KBT_HAND_F_POS   (1u << 0)
#define KBT_HAND_F_PINCH (1u << 1)
#define KBT_HS_TRACKED   (1u << 0)
#define KBT_HS_PINCH     (1u << 1)
struct KbtHandSide {        // 32 B
    uint8_t flags; uint8_t reserved[3];
    float   pos[3];         // centro da palma
    float   aim[3];         // pulso → base do dedo médio (unitário)
    float   ratio;          // abertura da pinça (0 = fechada, ~1 = aberta)
};
struct KbtHandPacket {      // 92 B
    uint32_t magic; uint32_t deviceId; uint32_t session; uint32_t seq;
    uint64_t timeUs; uint16_t flags; uint16_t reserved;
    KbtHandSide side[2];    // [0] = ESQUERDA, [1] = DIREITA
};
struct KbtBlePacket {       // 14 B (legado)
    uint16_t buttons; uint16_t joyX, joyY;
    int16_t  roll100, pitch100, yaw100;
    uint8_t  flags; uint8_t seq;
};
struct KbtBlePacketQ {      // 18 B (firmware atual)
    uint16_t buttons; uint16_t joyX, joyY;
    int16_t  qw, qx, qy, qz;   // quaternion × 32767
    uint8_t  flags; uint8_t seq;
    uint16_t t16;              // millis() mod 65536
};
#pragma pack(pop)
// static_asserts: BleQ 18, Ble 14, Head 60, HandSide 32, Hand 92, Packet 42, Q 46, P 54, Command 8
```

### 2.3 Tabelas de offset

**KbtHeadPacket (60 B)**

| Offset | Tipo | Campo | Valor enviado pelo Android |
|---|---|---|---|
| 0 | u32 | magic | `0x31485453` |
| 4 | u32 | deviceId | `Prefs.deviceId` (aleatório, persistido; `nanoTime xor 0x5354524D`) |
| 8 | u32 | session | `(nanoTime & 0x7fffffff) \| 1`, novo a cada abertura |
| 12 | u32 | seq | incremental |
| 16 | u64 | timeUs | `SystemClock.elapsedRealtimeNanos()/1000` (instante de captura) |
| 24 | u16 | flags | 1 = POS (6DoF), 2 = EXTRA (lean/barômetro em 3DoF), 0 = nenhum |
| 26 | u8 | trackingMode | 1 = 6DoF, 0 = 3DoF |
| 27 | u8 | reserved | 0 |
| 28 | f32×4 | quat w,x,y,z | eixos SteamVR |
| 44 | u32 | recenterCount | incrementado a cada recentro |
| 48 | f32×3 | pos | 6DoF: `(x, z, −y)` da cena em metros. EXTRA: `(lean, drop, 0)` |

Fontes: `PcLink.kt`, `PoseSender.kt:64-124`. O comentário em `PoseSender.kt:12` diz "48 bytes", mas o pacote real tem 60 (`PACKET_SIZE`, linha 116). O comentário está desatualizado.

**KbtHandPacket (92 B)**

| Offset | Campo |
|---|---|
| 0 | magic `0x3148424B` |
| 4 / 8 / 12 | deviceId / session / seq |
| 16 | timeUs (u64) |
| 24 | flags u16: `F_POS = 1` (se `pcSendPos`), `F_PINCH = 2` (se `pcSendPinch`) |
| 26 | reserved u16 |
| 28 | side[0] (esquerda): +0 flags (bit 0 tracked, bit 1 pinch), +1..3 reservado, +4 pos[3], +16 aim[3], +28 ratio |
| 60 | side[1] (direita): mesma estrutura |

Cálculo no Android (`PcLink.kt:126-175`):
- `palm` = média dos landmarks 0, 5, 9, 13 e 17, na cena (X direita, Y frente, Z cima).
- `d = palm − head`.
- `f` = olhar horizontal normalizado (mantém o anterior se o módulo horizontal for menor que 0,25); `right = (f.y, −f.x)`.
- `px = d·right`, `py = d.z`, `pz = −(d·f)`. O resultado é relativo à cabeça e alinhado só pelo yaw (x direita, y cima, z para trás).
- `aim` = normalize(landmark 9 − landmark 0), com a mesma rotação.
- Envio limitado a cerca de 60 Hz (portão de 16 ms).

**KbtPacket (42 B):** 0 magic · 4 seq · 6 buttons · 8 joyX · 10 joyY · 12 rpy[3] · 24 gyro[3] · 36 uptimeMs · 40 rssi · 41 flags.
**KbtPacketQ (46 B):** 0 magic · 4 seq · 6 buttons · 8 joyX · 10 joyY · 12 quat[4] · 28 gyro[3] · 40 uptimeMs · 44 rssi · 45 flags. O leitor está em `ControllerUdp.kt:49-58`.
**KbtPacketP (54 B):** KbtPacket seguido de `pos[3]` no offset 42.
**KbtCommand (8 B):** 0 magic "KBT1" · 4 cmd · 5..7 arg.
**KbtBlePacketQ (18 B):** 0 buttons · 2 joyX · 4 joyY · 6 qw · 8 qx · 10 qy · 12 qz · 14 flags · 15 seq · 16 t16.

### 2.4 Convenções e unidades

- **Joystick:** ADC 0..4095 com centro em 2048 e **Y invertido**. O celular codifica `joyX = 2048 + x·2047` e `joyY = 2048 − y·2047` (`ControllerSender.kt:70-71`). No driver, `stick_inv_y` vem `true` por padrão (`common.h:276`).
- **Sequência:** `KbtPacket` e `KbtPacketQ` usam seq de 16 bits. Um pacote conta como "mais novo" quando a diferença em int16 é positiva ou quando `uptimeMs` diminuiu (reboot do dispositivo) (`driver.cpp:314-316, 527-529`). O driver ressincroniza após 0,7 s de silêncio ou 6 rejeições (`driver.cpp:611-614`). Head e hand usam seq de 32 bits por `session`, e uma sessão nova é sempre aceita (`driver.cpp:317-325`).
- **Celular vs ESP32:** o driver trata como ESP32 se `rssi != 0` ou se algum eixo de `gyro` for diferente de zero (`driver.cpp:1598, 2212`). Por isso o celular **deve** enviar `rssi = 0`, `gyro = 0` e flags com `KBT_FLAG_CALIBRATED` (bit 2), mais o bit 3 se for a mão esquerda (`ControllerSender.kt:65,74-77`).
- **`timeUs`** alimenta o jitter buffer e a estimativa de velocidade angular do driver (`driver.cpp:1841-1842`). Precisa ser monotônico. No iOS, o equivalente é `mach_continuous_time` convertido para µs, ou o `timestamp` de CoreMotion/ARKit, que usa a mesma base.

### 2.5 Quem envia o quê (Android)

| Emissor | Pacote | Taxa | Destino |
|---|---|---|---|
| `PoseService`/`PoseSender` (3DoF, segundo plano) | Head 60 B | `Prefs.rate` (padrão 120, limitado a 20..500); só com amostra nova, mais heartbeat de 25 ms | `host:port` (padrão 5556) |
| `PcLink` (Sala VR, "Modo PC") | Head 60 B na taxa `headHz`, Hand 92 B até cerca de 60 Hz | thread `StormVR-PoseSender`, `MAX_PRIORITY`, `trafficClass 0x10` | `host:5556` e `host:5557` |
| `ControllerSender` (Modo controle) | `KbtPacket` 42 B ou `KbtPacketP` 54 B (com ARCore 6DoF) | 100 Hz (limitado a 20..200) | até 2 IPs; o pacote de 54 B só vai para o primeiro (PC) |
| `BtForward` (relay ESP32-BLE → PC) | `KbtPacketQ` 46 B (uptime = t16 desdobrado) ou 42 B (BLE legado) | por pacote BLE | `host`, porta 5555 ou 5558 |
| `SPenBridge` | `KbtPacket` 42 B | cerca de 90 Hz | 5555/5558 (somente Android) |
| ESP32 Wi-Fi | **apenas** `KbtPacketQ` 46 B | `SEND_HZ` 100 | `PC_IP` ou broadcast da sub-rede; 5558 se esquerda, senão 5555 (`main.cpp:401-415`) |
| ESP32 BLE | `KbtBlePacketQ` 18 B | cerca de 50 Hz (`BLE_DECIM` 2) | notify GATT |

## 3. Semântica no driver SteamVR (`pc_driver/driver/driver.cpp`)

### 3.1 Cabeça (`driver.cpp:1797-1887`)
1. O quaternion é normalizado. 6DoF exige `trackingMode == 1 && (flags & F_POS)`. EXTRA: lean limitado a ±1 m, drop a −1,2..0,6 m.
2. **Recentro:** uma `session` nova ou uma mudança de `recenterCount` define `yaw0 = YawOf(q)`, apenas em 3DoF; em 6DoF o próprio celular já recentrou. O recentro também vem do menu, da combinação L3 + Start ou de ações de botão.
3. Jitter buffer `QBuf` com slerp pelo tempo de captura e atraso adaptativo de 6–80 ms (`orient.h:156-200`). One-Euro com `head_smooth` de 35% (`orient.h:204-225`). Predição `head_predict_ms` de 20 ms (máximo 80).
4. Saída: `Ry(worldYaw)·Ry(−yaw0)·q`, mais roll, flip e ajustes do usuário.
5. Posição: Y final = `user_height` (1,65) + `pos.y`. **O celular envia a altura relativa ao recentro, não ao chão.** Há um "anti-idle" de 0,3 mm. A pose continua válida por `head_hold` = 5 s.
6. Display: modo estendido num monitor (de preferência virtual), padrão 1920×1080, FOV 90°/90°, IPD 0,063, frequências 60/72/90/120. **Distorção radial calculada no driver**: `sc = 1 + k1·r² + k2·r⁴` com k1 0,34 e k2 0,55 (`driver.cpp:1087-1100`). O compositor do SteamVR já entrega a imagem pré-distorcida.

### 3.2 Mãos (`driver.cpp:1923-1958, 2098-2124, 2156`)
- Viva se `age < hand_timeout` (0,4 s, `common.h:145`). Usa `side[h==RIGHT?1:0]`.
- Posição: precisa de TRACKED, `F_POS` e `hands_pos_*`. Passa por um filtro passa-baixa adaptativo (`hands_smooth`) e é colocada na origem do HMD + o vetor no frame do corpo, girado por `headYaw` (tirado de `GetRawTrackedDevicePoses`).
- `aim` vira orientação **somente** se não houver controle real naquela mão: `yaw = −atan2(aim.x, −aim.z)`, `pitch = asin(aim.y)`, sem roll.
- **Pinça = trigger:** `if (handPinchOk[h]) eTrig = true;`, com rampa e retenção mínima de 110 ms.
- Ignorados para mãos: `ratio`, `deviceId`, `timeUs`.
- **Não há esqueleto de dedos vindo do celular.** O esqueleto Index (`index_skeleton.h`, perfil `ctl_profile = 2`) é **sintetizado** a partir de curls de botões (trigger = indicador, grip = médio/anelar/mínimo), com slerp entre `kOpen` e `kClosed` em 31 ossos.

### 3.3 Controles
- `KbtPacketP`: `pos[0]` = frente, `pos[1]` = esquerda, `pos[2]` = cima. Mapeamento padrão: x ← −esquerda, y ← cima, z ← −frente (`common.h:337-345`).
- `KbtPacketQ`: quaternion no frame do corpo do MPU com Z para cima. Mapeamento padrão para SteamVR: X ← Y do corpo, Y ← Z, Z ← X (`orient.h:102-121`).
- Timeouts: `esp_timeout` 0,5 s; slots de fonte reciclados após 5 s, até 6 fontes por porta. Os receptores de head e hand travam numa origem e trocam após 0,5 s de silêncio (`driver.cpp:406-422`).

### 3.4 Retorno PC → dispositivo
Existe só o `KbtCommand`: `SET_MODE` ao conectar, `CALIBRATE_GYRO` e `SET_HAND`. **Os emissores Android nunca leem o socket**, então comandos enviados a um celular se perdem. O app iOS pode, opcionalmente, escutar a porta de origem para ter paridade com o ESP32, mas isso seria uma melhoria e não paridade.

**Detalhes conferidos na Fase 3 (`driver.cpp:499-509, 1328, 1676-1681`):**
- `SendCmdTo(ip)` procura a fonte **só pelo IP** e responde para o `sockaddr` de origem dessa fonte (IP + porta de origem). `SendCtl` tenta primeiro o socket da porta 5555 e depois o da 5558: se o mesmo celular mandou para as duas portas, a resposta pode sair pelo socket da 5555.
- `SET_MODE` é enviado **uma vez** quando o controle é ligado (e de novo quando o canal muda no menu), com `arg[0] = esp_channel` (padrão `KBT_CH_AUTO` = 0). A cabeça (5556) e as mãos (5557) **não recebem resposta**.

### 3.5 Implementação iOS (Fase 3)
- Serialização campo a campo em little-endian (`StormCore/Protocol`); nenhum `memcpy`/reinterpretação de structs Swift.
- `PCLink`: um `NWConnection` UDP **unicast** por canal (cabeça → `host:port` configurável, padrão 5556; mãos → 5557; controle → 5555/5558). Cada socket **escuta** a resposta: um `KbtCommand` válido é a única confirmação de recebimento que o protocolo oferece ("confirmado pelo driver"). Sem broadcast/multicast.
- `deviceId` persistido em `stormvr`/`deviceId` (`(nanoTime xor 0x5354524D)`, 0 vira 1); `session = (nanoTime & 0x7fffffff) | 1` a cada abertura; `seq` 32 bits por canal (cabeça, mãos) e 16 bits por controle; `timeUs` = `CLOCK_UPTIME_RAW` em µs (mesma base de `ProcessInfo.systemUptime`, CoreMotion e ARKit).
- **Vetores dourados** (`Source/ios/Tests/Golden`): 18 casos (inclui extremos: NaN, ±∞, −0, subnormal, `FLT_MAX`, inteiros máximos) gerados por `gen_vectors.py`. No CI (Linux) são conferidos contra o `protocol.h` **original** compilado com g++ (`protocol_harness.cpp`: bytes via `memcpy`, `offsetof` de cada campo, `sizeof`, constantes); no simulador, contra o código Swift (`ProtocolVectorTests`).
- **Diagnóstico** (tela "Teste de conexão com o SteamVR"): pacotes **sintéticos** rotulados — cabeça identidade/origem/3DoF; mãos sem `KBT_HS_TRACKED`; controle parado com `KBT_FLAG_CALIBRATED` (e `HAND_LEFT` na 5558), `rssi = 0` e `gyro = 0` para não ser confundido com ESP32. Níveis de evidência separados: socket preparado → pacote enviado → resposta recebida → confirmado pelo driver → validado pelo usuário.

## 4. BLE GATT do ESP32 (`esp32_firmware/src/main.cpp`, `BleController.kt`)

| Item | Valor |
|---|---|
| Nome anunciado | `StormVR-Ctl-R` ou `StormVR-Ctl-L` (`main.cpp:183`) |
| Serviço | `7d0e0001-5354-4f52-4d56-525f43544c30` (UUID no anúncio) |
| Dados | `7d0e0002-…`: NOTIFY \| READ, CCCD `0x2902` |
| Comando | `7d0e0003-…`: WRITE \| WRITE_NR, payload `[cmd, arg]` (1 = calibrar, 2 = canal, 3 = mão) |
| Android | `BluetoothLeScanner` com `ScanFilter` no serviço, `connectGatt(TRANSPORT_LE)`, `requestMtu(64)`, notificação habilitada via CCCD, escrita `WRITE_TYPE_NO_RESPONSE` (`BleController.kt:123-186`) |
| Parsing por tamanho | 14 B = Euler × 100 (legado); 16 B ou mais = quaternion int16/32767; 18 B = + `t16`, desdobrado para ms de 32 bits (`BleController.kt:204-238`) |
| Regra do firmware | `useBle = bleLinked && chMode != STEAMVR`; `useWifi = connected && !useBle` (`main.cpp:382-383`). **Com o celular conectado por BLE, o Wi-Fi UDP do ESP32 para**, e por isso existe o `BtForward`. |

**iOS:** tudo isso é BLE GATT padrão e é suportado pelo CoreBluetooth (central) sem MFi. Diferenças: não existe `requestMtu` (o iOS negocia o MTU sozinho; `maximumWriteValueLength` informa o valor) e o UUID do periférico é opaco (não há endereço MAC).

## 5. Moonlight / GameStream / Apollo

### 5.1 Origem do código
`android/moonlightcore` é uma cópia reduzida do **Artemis** (cliente Android do Apollo), com o `moonlight-common-c` **do fork do Apollo**. Evidências:
- `ControlStream.c:234-236` define os tipos 0x3000 (Execute Server Command), 0x3001 (Set Clipboard) e 0x3002 (File transfer nonce), marcados como "Apollo protocol extension".
- `Input.h:198` define `AP_SERVER_CMD_MAGIC 0x80000000`.
- `NvHTTP.java` lê `Permission`, `VirtualDisplayCapable`, `VirtualDisplayDriverReady` e `ServerCommand`.

Não há `.git` nem commit registrado; a versão exata é **desconhecida**.

### 5.2 Portas
- HTTP 47989 e HTTPS 47984 (o real vem de `HttpsPort` em `serverinfo`, `NvHTTP.java:194-202, 652-662`).
- RTSP TCP 48010 (`Connection.c:274`); vídeo, áudio e controle em UDP 47998/47999/48000/48010.
- Página de PIN do Apollo/Sunshine: `https://IP:47990/pin`.
- Timeouts: conexão de 3000/5000 ms e leitura de 7000 ms.

### 5.3 Pareamento (`PairingManager.java:187-316`; `MoonlightActivity.pair():160-187`)
1. `GET serverinfo` por HTTP para obter `hostname`.
2. PIN de 4 dígitos gerado no celular (`SecureRandom`); o usuário digita no painel web do servidor.
3. Hash: SHA-256 se o `appversion` major for 7 ou mais, senão SHA-1. Chave AES-128-ECB = 16 primeiros bytes de `hash(salt16 ‖ PIN)`.
4. Sequência via `GET /pair?updateState=1&…`:
   - `phrase=getservercert&salt&clientcert` (sem timeout de leitura) → `plaincert`;
   - `clientchallenge` → `challengeresponse`;
   - `serverchallengeresp` → `pairingsecret` (assinatura SHA256withRSA verificada);
   - `clientpairingsecret`;
   - `phrase=pairchallenge` por **HTTPS**.
   - Em caso de falha, chama `/unpair`.
5. Certificado do cliente: RSA-2048 autoassinado, `CN=NVIDIA GameStream Client`, validade de 20 anos (`AndroidCryptoProvider.java:114-160`).
6. Certificado do servidor fixado (pinning) por IP, guardado em `stormvr_moonlight/cert_<ip>`. `uniqueid` = 16 hex.
7. **OTP do Apollo:** suportado no core (`PairingManager.java:212-227`, `otpauth=SHA256(pin+salt+passphrase)`), mas **nunca chamado** pelo StormVR.
8. **iOS (Fase 3):** mesmo algoritmo em `StormStreaming/Sources/Moonlight/PairingManager.swift`, com as primitivas da OpenSSL (`StormCrypto.c`). Vetores dourados em `Tests/Golden/pairing_vectors.json` (chaves só de teste), conferidos no CI pelo `PairingHarness.java` (as funções do `PairingManager.java` com o JCE) e no simulador pelo Swift, para SHA-256 e SHA-1. `clientcert` vai como hex MAIÚSCULO do PEM com quebras `
`. Em falha, cancelamento ou erro de rede: o certificado fixado anterior é restaurado e `/unpair` é chamado (melhor esforço), como o original faz em falha.
9. **Detalhes do `NvHTTP` reproduzidos:** query com `devicename` (modelo sem espaços; no iOS o identificador de hardware, ex. `iPhone12,8`), `uniqueid` e `uuid` aleatório em minúsculas; `status_code` lido como `Long` e truncado para `int` (−1 com "Invalid" vira 418); `serverinfo` com certificado fixado vai por HTTPS e cai para HTTP em certificado divergente ou 401; `currentgame` só conta com `state` terminando em `_SERVER_BUSY`; app sem `ID` numérico é descartado; `cancel` com jogo ainda ativo vira 599.

### 5.4 Endpoints HTTP usados

| Endpoint | Uso no StormVR |
|---|---|
| `serverinfo` | sim |
| `pair` / `unpair` | sim / só em falha |
| `applist` | sim |
| `appasset?appid=&AssetType=2&AssetIdx=0` | sim (capas no seletor VR, `TvApps.kt:187`) |
| `launch` / `resume` | sim; parâmetros abaixo |
| `cancel` | sim (encerrar sessão) |
| `actions/clipboard?type=text` | **não** (existe, nunca chamado) |

Query de `launch`/`resume` (`NvHTTP.java:878-893`):
```
appid, appuuid, mode=WxHxFPS, scaleFactor, additionalStates=1, sops,
rikey=<hex AES-128>, rikeyid=<int>, [hdrMode=1&clientHdrCapVersion=0&...],
virtualDisplay=0|1, localAudioPlayMode, surroundAudioInfo,
remoteControllersBitmap, gcmap, gcpersist, &corever=1
```
O StormVR envia sempre `virtualDisplay=0` e `scaleFactor=100` (`MoonlightSession.java:63-64`). `REMOTE_INPUT_UUID = 8CB5C136-DA67-4F99-B4A1-F9CD35005CF4` (`NvApp.java:6`).

### 5.5 Configuração do stream (`MoonlightSession.java:44-98`, `MoonlightStore.java`)
- Codecs: H.264 sempre; HEVC se `isHevcSupported()`; AV1 Main8 se `isAv1Supported()`. **Sem HDR e sem 10 bits** (`enableHdr=false`).
- Resolução 1280×720, 1920×1080 (padrão), 2560×1440 ou nativa; FPS 30/60 (padrão)/90/120; bitrate 10/20 (padrão)/40/80 Mbps.
- Pacote máximo de 1392 bytes (1024 se remoto); `STREAM_CFG_AUTO`; SOPS ligado; áudio **estéreo** Opus; `localAudioPlayMode` (padrão true).
- Criptografia: `ENCFLG_AUDIO`, ou `ENCFLG_ALL` se houver AES rápido (`callbacks.c:482,498`).
- Keep-alive: `requestIdrFrame()` a cada 1200 ms (`MoonlightSession.java:89-98`), exportado em `simplejni.c:274-278` → `LiRequestIdrFrame()`.

### 5.6 Entradas enviadas ao PC
- **Mouse** (`MoonMouse.kt`, chave `mousemode`):
  - 0 = absoluto (`sendMousePosition`);
  - 1 = touchpad relativo (sensibilidade 1,8; toque de até 280 ms = clique; dois dedos = clique direito; segurar 450 ms = arrastar; scroll `HighRes dy·4`);
  - 2 = toque nativo (`sendTouchEvent`), com fallback para absoluto se vier `LI_ERR_UNSUPPORTED = -5501`.
- **Gamepad** (`MoonPad.kt`): `sendControllerInput(0, mask=1, buttons, LT, RT, LX, −LY, RX, −RY)`.
  - Bits: A 0x1000, B 0x2000, X 0x4000, Y 0x8000, LB 0x0100, RB 0x0200, Start 0x0010, Back 0x0020, LS 0x0040, RS 0x0080, D-pad 0x01/0x02/0x04/0x08.
  - Eixos ×32766; gatilhos 0–255. Start duplo (menos de 450 ms) alterna o envio.
- **Teclado** (`TvApps.kt:199-206`): `sendUtf8Text`; `sendKeyboardInput(0x8000|VK, 0x03 down / 0x04 up, mod 0x01 = shift)`.
- **Laser/pinça na sala VR** (`TvApps.kt:244-351`): suavização a 120 Hz com `tau = 0.05/(1 + dist/10)`. Modo MOUSE ou TOUCH por controle; GRIP = botão direito; scroll `AXIS_VSCROLL·120`.

### 5.7 Extensões do Apollo: estado no original

| Extensão | No core | Usada pelo StormVR |
|---|---|---|
| Virtual display (`virtualDisplay=1`) | sim | **não** (sempre 0) |
| Permissões (`Permission`) | parseadas | não |
| Server commands (0x3000) | sim (`LiSendExecServerCmd`) | não |
| Clipboard (HTTP + 0x3001) | sim | não |
| OTP pairing | sim | não |
| File transfer (0x3002) | só o id | não |
| mDNS / Wake-on-LAN | **não** | não |

Paridade iOS: implementar tudo o que o original **usa**. As extensões não usadas podem ser expostas como melhoria opcional, sem bloquear a paridade. Segundo o README do Apollo (consultado em 2026-12-03), o Artemis só existe para Android e o Apollo pretende ficar incompatível com o Moonlight "OG" no futuro. Isso reforça a decisão de reaproveitar o `moonlight-common-c` **deste repositório** (fork Apollo) em vez do submódulo do moonlight-ios oficial.

## 6. Comunicação entre celulares (Sala VR)
O celular do headset escuta 5555/5558 (`ControllerUdp`) para receber outro celular em "Modo controle" (unicast para o IP do headset) ou o ESP32 por broadcast. No Android isso exige `MulticastLock` (`VrRoomActivity.kt:1187`). **No iOS**, receber broadcast exige o entitlement `com.apple.developer.networking.multicast`, que não está disponível para Apple ID gratuito (ver `LIMITATIONS.md`). Unicast direto para o IP do iPhone funciona com a permissão de Rede Local.

## 7. Divergências encontradas na documentação original
- `PoseSender.kt:12` diz 48 bytes; o pacote real tem 60.
- Os comentários de `protocol.h` dão 100 Hz e 50 Hz; o firmware envia `SEND_HZ = 100` para `KbtPacketQ`.
- `esp32_firmware/LEIA-ME.txt` diz 42 B por Wi-Fi e 14 B por BLE; o firmware atual envia 46 B e 18 B. Também cita NimBLE, mas usa a BLE do core Arduino.
- `pc_driver/LEIA-ME.txt` só libera 5555 e 5556 no firewall; também são necessárias 5557 e 5558.
