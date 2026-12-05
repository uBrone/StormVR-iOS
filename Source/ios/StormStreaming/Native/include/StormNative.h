// StormNative — ponte C mínima entre o Swift e as bibliotecas nativas do StormVR iOS.
// Fase 2: só expõe consultas reais usadas pelos testes de integração e pela tela de
// diagnóstico. A ponte completa do Moonlight (callbacks de vídeo/áudio) é da Fase 6.
#ifndef STORM_NATIVE_H
#define STORM_NATIVE_H

#include <stddef.h>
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

// ---------------------------------------------------------------------------------------------------------------
// StormCrypto (Fase 3): primitivas do pareamento com Apollo/Sunshine sobre o OpenSSL 3.5.10 (StormCrypto.c).
// Todas devolvem 1 em caso de sucesso e 0 em falha (verify: 1 válida, 0 inválida, -1 erro). Saídas em buffers do
// chamador (cap = capacidade, *out_len = bytes escritos).
// ---------------------------------------------------------------------------------------------------------------

/// Identidade do cliente como o AndroidCryptoProvider: RSA-2048, X.509 v3, CN=NVIDIA GameStream Client, 20 anos.
int storm_crypto_generate_client_identity(uint8_t *cert_pem, size_t cert_cap, size_t *cert_len,
                                          uint8_t *key_der, size_t key_cap, size_t *key_len);
/// PKCS#12 em memória (PBE SHA1+3DES, MAC SHA-1) para SecPKCS12Import. `cert` em PEM ou DER; chave PKCS#8 DER.
int storm_crypto_make_pkcs12(const uint8_t *cert, size_t cert_len, const uint8_t *key_der, size_t key_len,
                             const char *password, uint8_t *out, size_t cap, size_t *out_len);
int storm_crypto_cert_to_der(const uint8_t *cert, size_t len, uint8_t *out, size_t cap, size_t *out_len);
/// Bytes da assinatura do certificado (X509Certificate.getSignature()).
int storm_crypto_cert_signature(const uint8_t *cert, size_t len, uint8_t *out, size_t cap, size_t *out_len);
/// AES-128-ECB sem padding (len múltiplo de 16).
int storm_crypto_aes128_ecb(int encrypt, const uint8_t key[16], const uint8_t *in, size_t len, uint8_t *out);
/// algo 1 = SHA-1, 256 = SHA-256.
int storm_crypto_digest(int algo, const uint8_t *in, size_t len, uint8_t *out, size_t cap, size_t *out_len);
int storm_crypto_sign_sha256(const uint8_t *key_der, size_t key_len, const uint8_t *data, size_t len,
                             uint8_t *out, size_t cap, size_t *out_len);
int storm_crypto_verify_sha256(const uint8_t *cert, size_t cert_len, const uint8_t *data, size_t len,
                               const uint8_t *sig, size_t sig_len);
int storm_crypto_random(uint8_t *out, size_t len);

// ---------------------------------------------------------------- streaming (StormStream.c, Fase 6)
/// Parâmetros de LiStartConnection, como MoonBridge.startConnection do Android (NvConnection.java).
typedef struct {
    const char *address;
    const char *appVersion;
    const char *gfeVersion;            // pode ser NULL
    const char *rtspSessionUrl;        // pode ser NULL
    int serverCodecModeSupport;
    int width, height, fps;
    int bitrateKbps;
    int packetSize;
    int streamingRemotely;             // 0 local, 1 remoto, 2 automático
    int supportedVideoFormats;
    int clientRefreshRateX100;
    int colorSpace, colorRange;
    uint8_t riKey[16];
    int32_t riKeyId;
} StormStreamParams;

/// Callbacks para o Swift. Rodam nas threads do moonlight-common-c. `ctx` volta em todas.
typedef struct {
    void *ctx;
    void (*stage)(void *ctx, const char *name, int failed, int errorCode);
    void (*started)(void *ctx);
    void (*terminated)(void *ctx, int errorCode);
    void (*status)(void *ctx, int connectionStatus);
    void (*log)(void *ctx, const char *message);
    int (*videoSetup)(void *ctx, int videoFormat, int width, int height, int fps);
    /// Quadro inteiro em Annex B (parâmetros + imagem). Devolve 0 (DR_OK) ou -1 (DR_NEED_IDR).
    int (*videoFrame)(void *ctx, const uint8_t *data, int length, int frameType, int frameNumber,
                      uint64_t receiveTimeMs, uint16_t hostLatencyTenthsMs);
    int (*audioInit)(void *ctx, int sampleRate, int channels, int samplesPerFrame);
    void (*audioCleanup)(void *ctx);
    /// PCM 16 bits intercalado, `frames` amostras por canal.
    void (*audioPcm)(void *ctx, const int16_t *pcm, int frames, int channels);
} StormStreamCallbacks;

/// Bloqueia até a conexão subir ou falhar (0 = conectado). Uma conexão por vez.
int storm_stream_start(const StormStreamParams *params, const StormStreamCallbacks *callbacks);
void storm_stream_stop(void);
void storm_stream_interrupt(void);
void storm_stream_request_idr(void);
int storm_stream_rtt(unsigned int *rtt, unsigned int *variance);

int storm_input_mouse_move(short dx, short dy);
int storm_input_mouse_position(short x, short y, short referenceWidth, short referenceHeight);
int storm_input_mouse_button(int down, int button);      // 1 esquerdo, 2 meio, 3 direito
int storm_input_scroll(short highResAmount);
int storm_input_key(short keyCode, int down, int modifiers);
int storm_input_text(const char *utf8, unsigned int length);
int storm_input_touch(int type, unsigned int pointerId, float x, float y, float pressure);
int storm_input_controller(short number, short mask, int buttons, unsigned char leftTrigger, unsigned char rightTrigger,
                           short lx, short ly, short rx, short ry);


// Ogg Vorbis (StormSaber): devolve o número de amostras por canal (< 0 = erro); PCM 16 bits intercalado,
// liberado com storm_vorbis_free.
int storm_vorbis_decode_file(const char *path, int *channels, int *sampleRate, short **pcm);
int storm_vorbis_decode_memory(const unsigned char *data, int length, int *channels, int *sampleRate, short **pcm);
void storm_vorbis_free(short *pcm);

#ifdef __cplusplus
}
#endif
#endif
