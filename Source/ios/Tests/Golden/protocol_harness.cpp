// protocol_harness.cpp — harness independente que usa o protocol.h ORIGINAL do driver SteamVR.
//   g++ -std=c++17 -Wall -Wextra -I Source/pc_driver/common -o protocol_harness protocol_harness.cpp
//   python gen_vectors.py c-input | ./protocol_harness > saida.txt && python gen_vectors.py check-c saida.txt
// Lê "TIPO NOME v1 v2 ..." (valores na ordem de declaração das structs; floats pelos bits IEEE-754), preenche cada
// campo PELO NOME do protocol.h, faz memcpy da struct e imprime os bytes. Também imprime sizeof, offsetof de cada
// campo e as constantes. Roda numa máquina little-endian (x86-64/arm64), como o driver.
#include "protocol.h"

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

namespace {

// Campos de structs com #pragma pack(1) não podem ser ligados a referências (GCC: "cannot bind packed field"):
// todo acesso é por índice, atribuindo elemento a elemento.
#define N(a) (sizeof(a) / sizeof((a)[0]))

struct Vals {
    std::vector<unsigned long long> v;
    size_t i = 0;
    unsigned long long next() {
        if (i >= v.size()) { std::fprintf(stderr, "faltam valores\n"); std::exit(2); }
        return v[i++];
    }
    float f() { uint32_t b = (uint32_t)next(); float x; std::memcpy(&x, &b, 4); return x; }
};

template <class T> void hexout(const char* type, const std::string& name, const T& s) {
    unsigned char b[sizeof(T)];
    std::memcpy(b, &s, sizeof(T));
    std::printf("VEC %s %s ", type, name.c_str());
    for (size_t i = 0; i < sizeof(T); ++i) std::printf("%02x", b[i]);
    std::printf("\n");
}

void fillPacket(KbtPacket& p, Vals& v) {
    p.magic = (uint32_t)v.next(); p.seq = (uint16_t)v.next(); p.buttons = (uint16_t)v.next();
    p.joyX = (uint16_t)v.next(); p.joyY = (uint16_t)v.next();
    for (size_t k_ = 0; k_ < N(p.rpy); ++k_) p.rpy[k_] = v.f();
    for (size_t k_ = 0; k_ < N(p.gyro); ++k_) p.gyro[k_] = v.f();
    p.uptimeMs = (uint32_t)v.next(); p.rssi = (int8_t)(uint8_t)v.next(); p.flags = (uint8_t)v.next();
}

void fillSide(KbtHandSide& s, Vals& v) {
    s.flags = (uint8_t)v.next();
    for (size_t k_ = 0; k_ < N(s.reserved); ++k_) s.reserved[k_] = (uint8_t)v.next();
    for (size_t k_ = 0; k_ < N(s.pos); ++k_) s.pos[k_] = v.f();
    for (size_t k_ = 0; k_ < N(s.aim); ++k_) s.aim[k_] = v.f();
    s.ratio = v.f();
}

#define OFF(T, F) std::printf("OFF %s %s %zu\n", #T, #F, offsetof(T, F))
#define SIZE(T) std::printf("SIZE %s %zu\n", #T, sizeof(T))
#define CONST(C) std::printf("CONST %s %llu\n", #C, (unsigned long long)(C))

}  // namespace

int main() {
    SIZE(KbtPacket); SIZE(KbtPacketQ); SIZE(KbtPacketP); SIZE(KbtCommand); SIZE(KbtHeadPacket);
    SIZE(KbtHandSide); SIZE(KbtHandPacket); SIZE(KbtBlePacket); SIZE(KbtBlePacketQ);

    OFF(KbtPacket, magic); OFF(KbtPacket, seq); OFF(KbtPacket, buttons); OFF(KbtPacket, joyX); OFF(KbtPacket, joyY);
    OFF(KbtPacket, rpy); OFF(KbtPacket, gyro); OFF(KbtPacket, uptimeMs); OFF(KbtPacket, rssi); OFF(KbtPacket, flags);
    OFF(KbtPacketQ, magic); OFF(KbtPacketQ, seq); OFF(KbtPacketQ, buttons); OFF(KbtPacketQ, joyX); OFF(KbtPacketQ, joyY);
    OFF(KbtPacketQ, quat); OFF(KbtPacketQ, gyro); OFF(KbtPacketQ, uptimeMs); OFF(KbtPacketQ, rssi); OFF(KbtPacketQ, flags);
    OFF(KbtPacketP, base.magic); OFF(KbtPacketP, base.seq); OFF(KbtPacketP, base.buttons); OFF(KbtPacketP, base.joyX);
    OFF(KbtPacketP, base.joyY); OFF(KbtPacketP, base.rpy); OFF(KbtPacketP, base.gyro); OFF(KbtPacketP, base.uptimeMs);
    OFF(KbtPacketP, base.rssi); OFF(KbtPacketP, base.flags); OFF(KbtPacketP, pos);
    OFF(KbtCommand, magic); OFF(KbtCommand, cmd); OFF(KbtCommand, arg);
    OFF(KbtHeadPacket, magic); OFF(KbtHeadPacket, deviceId); OFF(KbtHeadPacket, session); OFF(KbtHeadPacket, seq);
    OFF(KbtHeadPacket, timeUs); OFF(KbtHeadPacket, flags); OFF(KbtHeadPacket, trackingMode); OFF(KbtHeadPacket, reserved);
    OFF(KbtHeadPacket, quat); OFF(KbtHeadPacket, recenterCount); OFF(KbtHeadPacket, pos);
    OFF(KbtHandSide, flags); OFF(KbtHandSide, reserved); OFF(KbtHandSide, pos); OFF(KbtHandSide, aim); OFF(KbtHandSide, ratio);
    OFF(KbtHandPacket, magic); OFF(KbtHandPacket, deviceId); OFF(KbtHandPacket, session); OFF(KbtHandPacket, seq);
    OFF(KbtHandPacket, timeUs); OFF(KbtHandPacket, flags); OFF(KbtHandPacket, reserved); OFF(KbtHandPacket, side);
    OFF(KbtBlePacket, buttons); OFF(KbtBlePacket, joyX); OFF(KbtBlePacket, joyY); OFF(KbtBlePacket, roll100);
    OFF(KbtBlePacket, pitch100); OFF(KbtBlePacket, yaw100); OFF(KbtBlePacket, flags); OFF(KbtBlePacket, seq);
    OFF(KbtBlePacketQ, buttons); OFF(KbtBlePacketQ, joyX); OFF(KbtBlePacketQ, joyY); OFF(KbtBlePacketQ, qw);
    OFF(KbtBlePacketQ, qx); OFF(KbtBlePacketQ, qy); OFF(KbtBlePacketQ, qz); OFF(KbtBlePacketQ, flags);
    OFF(KbtBlePacketQ, seq); OFF(KbtBlePacketQ, t16);

    CONST(KBT_MAGIC); CONST(KBT_MAGIC_Q); CONST(KBT_HEAD_MAGIC); CONST(KBT_HAND_MAGIC);
    CONST(KBT_PORT_PC); CONST(KBT_PORT_PC_LEFT); CONST(KBT_PORT_ESP); CONST(KBT_PORT_HEAD); CONST(KBT_PORT_HAND);
    CONST(KBT_BTN_GRIP); CONST(KBT_BTN_TRIGGER); CONST(KBT_BTN_A); CONST(KBT_BTN_B); CONST(KBT_BTN_X); CONST(KBT_BTN_Y);
    CONST(KBT_BTN_START); CONST(KBT_BTN_L3); CONST(KBT_BTN_R2);
    CONST(KBT_FLAG_CALIBRATING); CONST(KBT_FLAG_MPU_ERROR); CONST(KBT_FLAG_CALIBRATED); CONST(KBT_FLAG_HAND_LEFT);
    CONST(KBT_FLAG_GAMEPAD); CONST(KBT_FLAG_QUAT); CONST(KBT_FLAG_POS);
    CONST(KBT_CMD_CALIBRATE_GYRO); CONST(KBT_CMD_SET_MODE); CONST(KBT_CMD_SET_HAND);
    CONST(KBT_CH_AUTO); CONST(KBT_CH_STEAMVR); CONST(KBT_CH_ANDROID);
    CONST(KBT_HEAD_F_POS); CONST(KBT_HEAD_F_EXTRA); CONST(KBT_HAND_F_POS); CONST(KBT_HAND_F_PINCH);
    CONST(KBT_HS_TRACKED); CONST(KBT_HS_PINCH);

    std::string line;
    while (std::getline(std::cin, line)) {
        std::istringstream in(line);
        std::string type, name;
        if (!(in >> type >> name)) continue;
        Vals v;
        unsigned long long x;
        while (in >> x) v.v.push_back(x);
        if (type == "KbtPacket") { KbtPacket p{}; fillPacket(p, v); hexout(type.c_str(), name, p); }
        else if (type == "KbtPacketQ") {
            KbtPacketQ p{};
            p.magic = (uint32_t)v.next(); p.seq = (uint16_t)v.next(); p.buttons = (uint16_t)v.next();
            p.joyX = (uint16_t)v.next(); p.joyY = (uint16_t)v.next();
            for (size_t k_ = 0; k_ < N(p.quat); ++k_) p.quat[k_] = v.f();
            for (size_t k_ = 0; k_ < N(p.gyro); ++k_) p.gyro[k_] = v.f();
            p.uptimeMs = (uint32_t)v.next(); p.rssi = (int8_t)(uint8_t)v.next(); p.flags = (uint8_t)v.next();
            hexout(type.c_str(), name, p);
        } else if (type == "KbtPacketP") {
            KbtPacketP p{}; fillPacket(p.base, v);
            for (size_t k_ = 0; k_ < N(p.pos); ++k_) p.pos[k_] = v.f();
            hexout(type.c_str(), name, p);
        } else if (type == "KbtCommand") {
            KbtCommand c{}; c.magic = (uint32_t)v.next(); c.cmd = (uint8_t)v.next();
            for (size_t k_ = 0; k_ < N(c.arg); ++k_) c.arg[k_] = (uint8_t)v.next();
            hexout(type.c_str(), name, c);
        } else if (type == "KbtHeadPacket") {
            KbtHeadPacket h{};
            h.magic = (uint32_t)v.next(); h.deviceId = (uint32_t)v.next(); h.session = (uint32_t)v.next();
            h.seq = (uint32_t)v.next(); h.timeUs = (uint64_t)v.next(); h.flags = (uint16_t)v.next();
            h.trackingMode = (uint8_t)v.next(); h.reserved = (uint8_t)v.next();
            for (size_t k_ = 0; k_ < N(h.quat); ++k_) h.quat[k_] = v.f();
            h.recenterCount = (uint32_t)v.next();
            for (size_t k_ = 0; k_ < N(h.pos); ++k_) h.pos[k_] = v.f();
            hexout(type.c_str(), name, h);
        } else if (type == "KbtHandPacket") {
            KbtHandPacket h{};
            h.magic = (uint32_t)v.next(); h.deviceId = (uint32_t)v.next(); h.session = (uint32_t)v.next();
            h.seq = (uint32_t)v.next(); h.timeUs = (uint64_t)v.next(); h.flags = (uint16_t)v.next();
            h.reserved = (uint16_t)v.next();
            fillSide(h.side[0], v); fillSide(h.side[1], v);
            hexout(type.c_str(), name, h);
        } else if (type == "KbtBlePacket") {
            KbtBlePacket b{};
            b.buttons = (uint16_t)v.next(); b.joyX = (uint16_t)v.next(); b.joyY = (uint16_t)v.next();
            b.roll100 = (int16_t)(uint16_t)v.next(); b.pitch100 = (int16_t)(uint16_t)v.next(); b.yaw100 = (int16_t)(uint16_t)v.next();
            b.flags = (uint8_t)v.next(); b.seq = (uint8_t)v.next();
            hexout(type.c_str(), name, b);
        } else if (type == "KbtBlePacketQ") {
            KbtBlePacketQ b{};
            b.buttons = (uint16_t)v.next(); b.joyX = (uint16_t)v.next(); b.joyY = (uint16_t)v.next();
            b.qw = (int16_t)(uint16_t)v.next(); b.qx = (int16_t)(uint16_t)v.next();
            b.qy = (int16_t)(uint16_t)v.next(); b.qz = (int16_t)(uint16_t)v.next();
            b.flags = (uint8_t)v.next(); b.seq = (uint8_t)v.next(); b.t16 = (uint16_t)v.next();
            hexout(type.c_str(), name, b);
        } else {
            std::fprintf(stderr, "tipo desconhecido: %s\n", type.c_str());
            return 2;
        }
        if (v.i != v.v.size()) { std::fprintf(stderr, "%s %s: sobraram %zu valores\n", type.c_str(), name.c_str(), v.v.size() - v.i); return 2; }
    }
    return 0;
}
