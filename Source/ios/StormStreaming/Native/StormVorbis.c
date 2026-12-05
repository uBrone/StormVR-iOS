// Decodificação de Ogg Vorbis (.ogg/.egg das músicas do BeatSaver) para o StormSaber: o AVFoundation do iOS 15
// não abre Vorbis. stb_vorbis v1.25 (domínio público / MIT, Sean Barrett), incluído aqui como uma unidade só.
#include "StormNative.h"
#include <stdlib.h>
#include <alloca.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#define STB_VORBIS_NO_PUSHDATA_API
#include "third_party/stb_vorbis.c"
#pragma clang diagnostic pop

int storm_vorbis_decode_file(const char *path, int *channels, int *sampleRate, short **pcm) {
    if (!path || !channels || !sampleRate || !pcm) return -1;
    *pcm = NULL;
    return stb_vorbis_decode_filename(path, channels, sampleRate, pcm);
}

int storm_vorbis_decode_memory(const unsigned char *data, int length, int *channels, int *sampleRate, short **pcm) {
    if (!data || length <= 0 || !channels || !sampleRate || !pcm) return -1;
    *pcm = NULL;
    return stb_vorbis_decode_memory(data, length, channels, sampleRate, pcm);
}

void storm_vorbis_free(short *pcm) { free(pcm); }
