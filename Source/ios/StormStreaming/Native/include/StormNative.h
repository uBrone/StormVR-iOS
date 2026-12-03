// StormNative — ponte C mínima entre o Swift e as bibliotecas nativas do StormVR iOS.
// Fase 2: só expõe consultas reais usadas pelos testes de integração e pela tela de
// diagnóstico. A ponte completa do Moonlight (callbacks de vídeo/áudio) é da Fase 6.
#ifndef STORM_NATIVE_H
#define STORM_NATIVE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// LiGetLaunchUrlQueryParameters() do moonlight-common-c (fork Apollo do StormVR).
const char *storm_native_moonlight_launch_query(void);

/// opus_get_version_string() da libopus compilada.
const char *storm_native_opus_version(void);

/// OpenSSL_version(OPENSSL_VERSION) da libcrypto compilada.
const char *storm_native_openssl_version(void);

/// Tamanhos (sizeof) das structs de pc_driver/common/protocol.h, compiladas a partir
/// do arquivo ORIGINAL (o mesmo usado pelo driver SteamVR e pelo firmware).
typedef struct {
    uint32_t controller;     // KbtPacket      (42)
    uint32_t controllerQ;    // KbtPacketQ     (46)
    uint32_t controllerP;    // KbtPacketP     (54)
    uint32_t command;        // KbtCommand     (8)
    uint32_t head;           // KbtHeadPacket  (60)
    uint32_t handSide;       // KbtHandSide    (32)
    uint32_t hand;           // KbtHandPacket  (92)
    uint32_t ble;            // KbtBlePacket   (14)
    uint32_t bleQ;           // KbtBlePacketQ  (18)
    uint32_t headMagic;      // KBT_HEAD_MAGIC
    uint32_t handMagic;      // KBT_HAND_MAGIC
    uint32_t headPort;       // KBT_HEAD_PORT
    uint32_t handPort;       // KBT_HAND_PORT
} StormProtocolInfo;

StormProtocolInfo storm_native_protocol_info(void);

#ifdef __cplusplus
}
#endif
#endif
