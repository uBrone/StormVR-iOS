// StormStream — ponte C entre o moonlight-common-c (fork Apollo, pasta original do Android, sem alterações) e o Swift.
// Equivalente ao glue JNI do Android (moonlight-core/callbacks.c + simplejni.c): mesmos parâmetros de
// LiStartConnection, Opus multistream decodificado aqui (como BridgeArDecodeAndPlaySample) e vídeo entregue ao Swift
// num buffer contínuo Annex B (o VideoToolbox fica no Swift, no lugar do MediaCodec).
#include "StormNative.h"

#include <Limelight.h>
#include <opus/opus_multistream.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static StormStreamCallbacks CB;                 // callbacks do Swift (válidos durante a conexão)
static OpusMSDecoder *Decoder;
static OPUS_MULTISTREAM_CONFIGURATION OpusConfig;
static int16_t *Pcm;
static uint8_t *Frame;
static size_t FrameCap;

// ---------------------------------------------------------------- vídeo
static int DrSetup(int videoFormat, int width, int height, int redrawRate, void *context, int drFlags) {
    (void)context; (void)drFlags;
    return CB.videoSetup ? CB.videoSetup(CB.ctx, videoFormat, width, height, redrawRate) : 0;
}

static void DrCleanup(void) {
    free(Frame); Frame = NULL; FrameCap = 0;
}

static int DrSubmit(PDECODE_UNIT du) {
    if (!CB.videoFrame) return DR_OK;
    size_t need = (size_t)du->fullLength;
    if (need > FrameCap) {
        uint8_t *n = realloc(Frame, need);
        if (!n) return DR_NEED_IDR;
        Frame = n; FrameCap = need;
    }
    size_t off = 0;
    for (PLENTRY e = du->bufferList; e != NULL; e = e->next) {
        if (off + (size_t)e->length > FrameCap) return DR_NEED_IDR;
        memcpy(Frame + off, e->data, (size_t)e->length);
        off += (size_t)e->length;
    }
    return CB.videoFrame(CB.ctx, Frame, (int)off, du->frameType, du->frameNumber, du->receiveTimeMs,
                         du->frameHostProcessingLatency);
}

// ---------------------------------------------------------------- áudio (BridgeArInit / BridgeArDecodeAndPlaySample)
static int ArInit(int audioConfiguration, const POPUS_MULTISTREAM_CONFIGURATION opusConfig, void *context, int flags) {
    (void)audioConfiguration; (void)context; (void)flags;
    int err = 0;
    OpusConfig = *opusConfig;
    Decoder = opus_multistream_decoder_create(opusConfig->sampleRate, opusConfig->channelCount, opusConfig->streams,
                                              opusConfig->coupledStreams, opusConfig->mapping, &err);
    if (!Decoder) return -1;
    Pcm = malloc(sizeof(int16_t) * (size_t)opusConfig->channelCount * (size_t)opusConfig->samplesPerFrame);
    if (!Pcm) { opus_multistream_decoder_destroy(Decoder); Decoder = NULL; return -1; }
    if (CB.audioInit) return CB.audioInit(CB.ctx, opusConfig->sampleRate, opusConfig->channelCount, opusConfig->samplesPerFrame);
    return 0;
}

static void ArCleanup(void) {
    if (Decoder) { opus_multistream_decoder_destroy(Decoder); Decoder = NULL; }
    free(Pcm); Pcm = NULL;
    if (CB.audioCleanup) CB.audioCleanup(CB.ctx);
}

static void ArDecodeAndPlay(char *data, int length) {
    if (!Decoder || !Pcm) return;
    // data == NULL: pacote perdido (o Opus faz a ocultação), como no Android.
    int n = opus_multistream_decode(Decoder, (const unsigned char *)data, length, Pcm, OpusConfig.samplesPerFrame, 0);
    if (n > 0 && CB.audioPcm) CB.audioPcm(CB.ctx, Pcm, n, OpusConfig.channelCount);
}

// ---------------------------------------------------------------- conexão
static void ClStageStarting(int stage) { if (CB.stage) CB.stage(CB.ctx, LiGetStageName(stage), 0, 0); }
static void ClStageComplete(int stage) { (void)stage; }
static void ClStageFailed(int stage, int errorCode) { if (CB.stage) CB.stage(CB.ctx, LiGetStageName(stage), 1, errorCode); }
static void ClStarted(void) { if (CB.started) CB.started(CB.ctx); }
static void ClTerminated(int errorCode) { if (CB.terminated) CB.terminated(CB.ctx, errorCode); }
static void ClStatus(int status) { if (CB.status) CB.status(CB.ctx, status); }
static void ClRumble(unsigned short c, unsigned short l, unsigned short h) { (void)c; (void)l; (void)h; }

static void ClLog(const char *format, ...) {
    if (!CB.log) return;
    char buf[512];
    va_list ap;
    va_start(ap, format);
    vsnprintf(buf, sizeof buf, format, ap);
    va_end(ap);
    size_t n = strlen(buf);
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r')) buf[--n] = 0;
    CB.log(CB.ctx, buf);
}

int storm_stream_start(const StormStreamParams *p, const StormStreamCallbacks *cb) {
    CB = *cb;

    SERVER_INFORMATION si;
    LiInitializeServerInformation(&si);
    si.address = p->address;
    si.serverInfoAppVersion = p->appVersion;
    si.serverInfoGfeVersion = p->gfeVersion;
    si.rtspSessionUrl = p->rtspSessionUrl;
    si.serverCodecModeSupport = p->serverCodecModeSupport;

    STREAM_CONFIGURATION sc;
    LiInitializeStreamConfiguration(&sc);
    sc.width = p->width;
    sc.height = p->height;
    sc.fps = p->fps;
    sc.bitrate = p->bitrateKbps;
    sc.packetSize = p->packetSize;
    sc.streamingRemotely = p->streamingRemotely;
    sc.audioConfiguration = AUDIO_CONFIGURATION_STEREO;
    sc.supportedVideoFormats = p->supportedVideoFormats;
    sc.clientRefreshRateX100 = p->clientRefreshRateX100;
    sc.colorSpace = p->colorSpace;
    sc.colorRange = p->colorRange;
    sc.encryptionFlags = ENCFLG_ALL;            // arm64 tem AES por hardware (hasFastAes() do Android)
    memcpy(sc.remoteInputAesKey, p->riKey, 16);
    memset(sc.remoteInputAesIv, 0, 16);
    // ByteBuffer.allocate(16).putInt(riKeyId): big-endian nos 4 primeiros bytes, resto zero (NvConnection.java)
    sc.remoteInputAesIv[0] = (char)((p->riKeyId >> 24) & 0xFF);
    sc.remoteInputAesIv[1] = (char)((p->riKeyId >> 16) & 0xFF);
    sc.remoteInputAesIv[2] = (char)((p->riKeyId >> 8) & 0xFF);
    sc.remoteInputAesIv[3] = (char)(p->riKeyId & 0xFF);

    static DECODER_RENDERER_CALLBACKS dr;
    LiInitializeVideoCallbacks(&dr);
    dr.setup = DrSetup;
    dr.cleanup = DrCleanup;
    dr.submitDecodeUnit = DrSubmit;
    dr.capabilities = 0;

    static AUDIO_RENDERER_CALLBACKS ar;
    LiInitializeAudioCallbacks(&ar);
    ar.init = ArInit;
    ar.cleanup = ArCleanup;
    ar.decodeAndPlaySample = ArDecodeAndPlay;
    ar.capabilities = CAPABILITY_SUPPORTS_ARBITRARY_AUDIO_DURATION;

    static CONNECTION_LISTENER_CALLBACKS cl;
    LiInitializeConnectionCallbacks(&cl);
    cl.stageStarting = ClStageStarting;
    cl.stageComplete = ClStageComplete;
    cl.stageFailed = ClStageFailed;
    cl.connectionStarted = ClStarted;
    cl.connectionTerminated = ClTerminated;
    cl.logMessage = ClLog;
    cl.rumble = ClRumble;
    cl.connectionStatusUpdate = ClStatus;

    return LiStartConnection(&si, &sc, &cl, &dr, &ar, NULL, 0, NULL, 0);
}

void storm_stream_stop(void) { LiStopConnection(); }
void storm_stream_interrupt(void) { LiInterruptConnection(); }
void storm_stream_request_idr(void) { LiRequestIdrFrame(); }

int storm_input_mouse_move(short dx, short dy) { return LiSendMouseMoveEvent(dx, dy); }
int storm_input_mouse_position(short x, short y, short w, short h) { return LiSendMousePositionEvent(x, y, w, h); }
int storm_input_mouse_button(int down, int button) {
    return LiSendMouseButtonEvent(down ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, button);
}
int storm_input_scroll(short amount) { return LiSendHighResScrollEvent(amount); }
int storm_input_key(short keyCode, int down, int modifiers) {
    return LiSendKeyboardEvent(keyCode, down ? KEY_ACTION_DOWN : KEY_ACTION_UP, (char)modifiers);
}
int storm_input_text(const char *utf8, unsigned int length) { return LiSendUtf8TextEvent(utf8, length); }
int storm_input_touch(int type, unsigned int pointerId, float x, float y, float pressure) {
    return LiSendTouchEvent((uint8_t)type, pointerId, x, y, pressure, 0.0f, 0.0f, 0);
}
int storm_input_controller(short number, short mask, int buttons, unsigned char lt, unsigned char rt,
                           short lx, short ly, short rx, short ry) {
    return LiSendMultiControllerEvent(number, mask, buttons, lt, rt, lx, ly, rx, ry);
}

int storm_stream_rtt(unsigned int *rtt, unsigned int *variance) {
    uint32_t a = 0, b = 0;
    if (!LiGetEstimatedRttInfo(&a, &b)) return 0;
    *rtt = a; *variance = b;
    return 1;
}
