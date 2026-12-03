// StormNative — consultas reais às bibliotecas nativas (ver include/StormNative.h).
#include "StormNative.h"

#include <Limelight.h>          // moonlight-common-c (fork Apollo), pasta original do app Android
#include <opus/opus.h>          // libopus 1.5.2 (ThirdParty/build/<plataforma>/include)
#include <openssl/crypto.h>     // OpenSSL 3.5.10

const char *storm_native_moonlight_launch_query(void) {
    return LiGetLaunchUrlQueryParameters();
}

const char *storm_native_opus_version(void) {
    return opus_get_version_string();
}

const char *storm_native_openssl_version(void) {
    return OpenSSL_version(OPENSSL_VERSION);
}
