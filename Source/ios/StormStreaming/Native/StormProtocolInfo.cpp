// Compila o protocol.h ORIGINAL (Source/pc_driver/common/protocol.h). O arquivo usa
// static_assert e `sizeof(KbtPacket)` sem `struct`, ou seja, é C++; por isso este
// arquivo é .cpp. Os próprios static_assert do original já falham a compilação se o
// layout mudar; os valores devolvidos aqui são conferidos de novo pelos testes.
#include "StormNative.h"
#include "protocol.h"

extern "C" StormProtocolInfo storm_native_protocol_info(void) {
    StormProtocolInfo info;
    info.controller  = (uint32_t)sizeof(KbtPacket);
    info.controllerQ = (uint32_t)sizeof(KbtPacketQ);
    info.controllerP = (uint32_t)sizeof(KbtPacketP);
    info.command     = (uint32_t)sizeof(KbtCommand);
    info.head        = (uint32_t)sizeof(KbtHeadPacket);
    info.handSide    = (uint32_t)sizeof(KbtHandSide);
    info.hand        = (uint32_t)sizeof(KbtHandPacket);
    info.ble         = (uint32_t)sizeof(KbtBlePacket);
    info.bleQ        = (uint32_t)sizeof(KbtBlePacketQ);
    info.headMagic   = KBT_HEAD_MAGIC;
    info.handMagic   = KBT_HAND_MAGIC;
    info.headPort    = KBT_PORT_HEAD;
    info.handPort    = KBT_PORT_HAND;
    return info;
}
