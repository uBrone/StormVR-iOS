#!/usr/bin/env python3
"""Vetores dourados do StormVR iOS (protocolo binário e pareamento GameStream).

Três implementações independentes precisam concordar byte a byte:
  1. este script (Python `struct` / `cryptography`), que GERA os arquivos commitados;
  2. os harnesses dos ORIGINAIS, executados no CI (Linux):
       - protocol_harness.cpp: compila o `Source/pc_driver/common/protocol.h` original, preenche as structs campo a campo,
         faz memcpy e imprime os bytes e os `offsetof` de cada campo;
       - PairingHarness.java: reproduz, linha a linha, as funções de `PairingManager.java` com o JCE do JDK;
  3. o código Swift do app (`ProtocolVectorTests`, `PairingVectorTests`, no simulador iOS).

Uso:
  gen_vectors.py generate              grava protocol_vectors.json e pairing_vectors.json (determinísticos)
  gen_vectors.py c-input               entrada plana para o protocol_harness (stdout)
  gen_vectors.py check-c SAIDA.txt     compara a saída do harness C com protocol_vectors.json
  gen_vectors.py java-input            entrada plana para o PairingHarness (stdout)
  gen_vectors.py check-java SAIDA.txt  compara a saída do harness Java com pairing_vectors.json

As chaves em testkeys/ são SÓ DE TESTE (geradas para estes vetores, sem uso real).
"""
import hashlib
import json
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROTO = os.path.join(HERE, "protocol_vectors.json")
PAIR = os.path.join(HERE, "pairing_vectors.json")
KEYS = os.path.join(HERE, "testkeys")


def f(bits):
    """Float como padrão de bits IEEE-754 (string hex), para não perder -0, NaN, infinitos e subnormais."""
    return "0x%08x" % bits


def fb(x):
    return f(struct.unpack("<I", struct.pack("<f", x))[0])


F_INF, F_NINF, F_NAN, F_NEGZ = "0x7f800000", "0xff800000", "0x7fc00001", "0x80000000"
F_MAX, F_SUB = "0x7f7fffff", "0x00000001"

# ---------------------------------------------------------------------------------------------------------------
# Estrutura de cada tipo: (nome do campo, formato struct, tipo lógico). Ordem = declaração no protocol.h.
# ---------------------------------------------------------------------------------------------------------------
LAYOUT = {
    "KbtPacket": [("magic", "I"), ("seq", "H"), ("buttons", "H"), ("joyX", "H"), ("joyY", "H"), ("rpy", "3f"),
                  ("gyro", "3f"), ("uptimeMs", "I"), ("rssi", "b"), ("flags", "B")],
    "KbtPacketQ": [("magic", "I"), ("seq", "H"), ("buttons", "H"), ("joyX", "H"), ("joyY", "H"), ("quat", "4f"),
                   ("gyro", "3f"), ("uptimeMs", "I"), ("rssi", "b"), ("flags", "B")],
    "KbtPacketP": [("base.magic", "I"), ("base.seq", "H"), ("base.buttons", "H"), ("base.joyX", "H"), ("base.joyY", "H"),
                   ("base.rpy", "3f"), ("base.gyro", "3f"), ("base.uptimeMs", "I"), ("base.rssi", "b"),
                   ("base.flags", "B"), ("pos", "3f")],
    "KbtCommand": [("magic", "I"), ("cmd", "B"), ("arg", "3B")],
    "KbtHeadPacket": [("magic", "I"), ("deviceId", "I"), ("session", "I"), ("seq", "I"), ("timeUs", "Q"), ("flags", "H"),
                      ("trackingMode", "B"), ("reserved", "B"), ("quat", "4f"), ("recenterCount", "I"), ("pos", "3f")],
    "KbtHandSide": [("flags", "B"), ("reserved", "3B"), ("pos", "3f"), ("aim", "3f"), ("ratio", "f")],
    "KbtHandPacket": [("magic", "I"), ("deviceId", "I"), ("session", "I"), ("seq", "I"), ("timeUs", "Q"), ("flags", "H"),
                      ("reserved", "H"), ("side", "2S")],
    "KbtBlePacket": [("buttons", "H"), ("joyX", "H"), ("joyY", "H"), ("roll100", "h"), ("pitch100", "h"), ("yaw100", "h"),
                     ("flags", "B"), ("seq", "B")],
    "KbtBlePacketQ": [("buttons", "H"), ("joyX", "H"), ("joyY", "H"), ("qw", "h"), ("qx", "h"), ("qy", "h"), ("qz", "h"),
                      ("flags", "B"), ("seq", "B"), ("t16", "H")],
}
SIZES = {"KbtPacket": 42, "KbtPacketQ": 46, "KbtPacketP": 54, "KbtCommand": 8, "KbtHeadPacket": 60, "KbtHandSide": 32,
         "KbtHandPacket": 92, "KbtBlePacket": 14, "KbtBlePacketQ": 18}
CONSTANTS = {"KBT_MAGIC": 0x3154424B, "KBT_MAGIC_Q": 0x3151424B, "KBT_HEAD_MAGIC": 0x31485453, "KBT_HAND_MAGIC": 0x3148424B,
             "KBT_PORT_PC": 5555, "KBT_PORT_PC_LEFT": 5558, "KBT_PORT_ESP": 4210, "KBT_PORT_HEAD": 5556, "KBT_PORT_HAND": 5557,
             "KBT_BTN_GRIP": 1, "KBT_BTN_TRIGGER": 2, "KBT_BTN_A": 4, "KBT_BTN_B": 8, "KBT_BTN_X": 16, "KBT_BTN_Y": 32,
             "KBT_BTN_START": 64, "KBT_BTN_L3": 128, "KBT_BTN_R2": 256,
             "KBT_FLAG_CALIBRATING": 1, "KBT_FLAG_MPU_ERROR": 2, "KBT_FLAG_CALIBRATED": 4, "KBT_FLAG_HAND_LEFT": 8,
             "KBT_FLAG_GAMEPAD": 16, "KBT_FLAG_QUAT": 32, "KBT_FLAG_POS": 64,
             "KBT_CMD_CALIBRATE_GYRO": 1, "KBT_CMD_SET_MODE": 2, "KBT_CMD_SET_HAND": 3,
             "KBT_CH_AUTO": 0, "KBT_CH_STEAMVR": 1, "KBT_CH_ANDROID": 2,
             "KBT_HEAD_F_POS": 1, "KBT_HEAD_F_EXTRA": 2, "KBT_HAND_F_POS": 1, "KBT_HAND_F_PINCH": 2,
             "KBT_HS_TRACKED": 1, "KBT_HS_PINCH": 2}

M, MQ, MH, MK = 0x3154424B, 0x3151424B, 0x31485453, 0x3148424B


def side(flags=0, reserved=(0, 0, 0), pos=(0, 0, 0), aim=(0, 0, 0), ratio=0.0, raw=None):
    r = raw or {}
    return {"flags": flags, "reserved": list(reserved),
            "pos": r.get("pos", [fb(v) for v in pos]), "aim": r.get("aim", [fb(v) for v in aim]),
            "ratio": r.get("ratio", fb(ratio))}


CASES = [
    ("KbtPacket", "celular_padrao", {"magic": M, "seq": 0, "buttons": 0, "joyX": 2048, "joyY": 2048, "rpy": [fb(0)] * 3,
                                     "gyro": [fb(0)] * 3, "uptimeMs": 0, "rssi": 0, "flags": 4}),
    ("KbtPacket", "celular_esquerdo", {"magic": M, "seq": 1234, "buttons": 7, "joyX": 4095, "joyY": 0,
                                       "rpy": [fb(12.5), fb(-45.25), fb(179.75)], "gyro": [fb(0)] * 3,
                                       "uptimeMs": 123456789, "rssi": 0, "flags": 12}),
    ("KbtPacket", "extremos", {"magic": M, "seq": 65535, "buttons": 0x01FF, "joyX": 65535, "joyY": 0,
                               "rpy": [F_NEGZ, F_INF, F_NINF], "gyro": [F_MAX, F_SUB, F_NAN],
                               "uptimeMs": 0xFFFFFFFF, "rssi": -128, "flags": 255}),
    ("KbtPacketQ", "identidade_esp32", {"magic": MQ, "seq": 7, "buttons": 2, "joyX": 2047, "joyY": 2049,
                                        "quat": [fb(1), fb(0), fb(0), fb(0)], "gyro": [fb(-1.5), fb(0.25), fb(3)],
                                        "uptimeMs": 1000, "rssi": -60, "flags": 4}),
    ("KbtPacketQ", "quaternion_negativo", {"magic": MQ, "seq": 40000, "buttons": 0x0140, "joyX": 0, "joyY": 4095,
                                           "quat": [fb(-0.5), fb(0.5), fb(-0.5), fb(0.5)], "gyro": [F_NEGZ, fb(-1e-7), fb(1e7)],
                                           "uptimeMs": 4294967295, "rssi": 127, "flags": 0x2C}),
    ("KbtPacketP", "seis_dof", {"base.magic": M, "base.seq": 9, "base.buttons": 3, "base.joyX": 2048, "base.joyY": 2048,
                                "base.rpy": [fb(1), fb(2), fb(3)], "base.gyro": [fb(0)] * 3, "base.uptimeMs": 42,
                                "base.rssi": 0, "base.flags": 0x44, "pos": [fb(0.75), fb(-1.5), fb(2.25)]}),
    ("KbtCommand", "set_mode_steamvr", {"magic": M, "cmd": 2, "arg": [1, 0, 0]}),
    ("KbtCommand", "calibrar", {"magic": M, "cmd": 1, "arg": [0, 0, 0]}),
    ("KbtCommand", "set_hand_bytes_altos", {"magic": M, "cmd": 3, "arg": [1, 0xBB, 0xCC]}),
    ("KbtHeadPacket", "tres_dof_identidade", {"magic": MH, "deviceId": 0x12345678, "session": 0x0BADBEEF | 1, "seq": 0,
                                              "timeUs": 1000000, "flags": 0, "trackingMode": 0, "reserved": 0,
                                              "quat": [fb(1), fb(0), fb(0), fb(0)], "recenterCount": 0, "pos": [fb(0)] * 3}),
    ("KbtHeadPacket", "seis_dof", {"magic": MH, "deviceId": 0xCAFEBABE, "session": 0x7FFFFFFF, "seq": 123456,
                                   "timeUs": 9876543210123, "flags": 1, "trackingMode": 1, "reserved": 0,
                                   "quat": [fb(0.70710678), fb(0), fb(0.70710678), fb(0)], "recenterCount": 3,
                                   "pos": [fb(0.1), fb(-0.25), fb(1.5)]}),
    ("KbtHeadPacket", "extras_3dof", {"magic": MH, "deviceId": 1, "session": 3, "seq": 77, "timeUs": 5, "flags": 2,
                                      "trackingMode": 0, "reserved": 0, "quat": [fb(0.9), fb(0.1), fb(-0.3), fb(0.2)],
                                      "recenterCount": 1, "pos": [fb(-0.2), fb(-0.35), fb(0)]}),
    ("KbtHeadPacket", "extremos", {"magic": MH, "deviceId": 0x80000000, "session": 0xFFFFFFFF, "seq": 0xFFFFFFFF,
                                   "timeUs": 0xFFFFFFFFFFFFFFFF, "flags": 0xFFFF, "trackingMode": 255, "reserved": 0xAB,
                                   "quat": [F_NAN, F_INF, F_NEGZ, F_SUB], "recenterCount": 0xFFFFFFFF,
                                   "pos": [F_MAX, F_NINF, fb(-1)]}),
    ("KbtHandPacket", "sem_maos_diagnostico", {"magic": MK, "deviceId": 0x12345678, "session": 0x0BADBEEF | 1, "seq": 0,
                                               "timeUs": 2000000, "flags": 0, "reserved": 0, "side": [side(), side()]}),
    ("KbtHandPacket", "duas_maos_pinca", {"magic": MK, "deviceId": 42, "session": 99, "seq": 1000, "timeUs": 123456789012,
                                          "flags": 3, "reserved": 0,
                                          "side": [side(1, pos=(-0.2, -0.3, -0.4), aim=(0, 0.6, -0.8), ratio=0.85),
                                                   side(3, pos=(0.25, -0.1, -0.35), aim=(0.6, 0, -0.8), ratio=0.05)]}),
    ("KbtHandPacket", "extremos", {"magic": MK, "deviceId": 0xFFFFFFFF, "session": 0x80000001, "seq": 0xFFFFFFFE,
                                   "timeUs": 0x8000000000000000, "flags": 0xFFFF, "reserved": 0xA5A5,
                                   "side": [side(0xFF, (1, 2, 3), raw={"pos": [F_NAN, F_INF, F_NINF], "aim": [F_NEGZ, F_SUB, F_MAX], "ratio": F_NAN}),
                                            side(0x80, (0xFE, 0xFD, 0xFC), pos=(-1e-3, 1e3, -7.5), aim=(1, -1, 0), ratio=-1)]}),
    ("KbtBlePacket", "legado", {"buttons": 0x0101, "joyX": 100, "joyY": 4000, "roll100": -18000, "pitch100": 9000,
                                "yaw100": 32767, "flags": 0x0C, "seq": 255}),
    ("KbtBlePacketQ", "quaternion", {"buttons": 0x0042, "joyX": 2048, "joyY": 1, "qw": 32767, "qx": -32767, "qy": 0,
                                     "qz": -1, "flags": 0x24, "seq": 200, "t16": 65535}),
]


def flat_values(t, fields):
    """Valores na ordem de LAYOUT, como inteiros sem sinal (floats pelos bits)."""
    out = []
    for name, fmt in LAYOUT[t]:
        v = fields[name]
        if fmt.endswith("f"):
            out += [int(x, 16) for x in (v if isinstance(v, list) else [v])]
        elif fmt == "2S":
            for s in v:
                out.append(s["flags"]); out += s["reserved"]
                out += [int(x, 16) for x in s["pos"] + s["aim"] + [s["ratio"]]]
        elif fmt[0].isdigit():
            out += v
        else:
            out.append(int(v) & {"b": 0xFF, "h": 0xFFFF}.get(fmt, 0xFFFFFFFFFFFFFFFF))
    return out


def pack(t, fields):
    b = b""
    for name, fmt in LAYOUT[t]:
        v = fields[name]
        if fmt.endswith("f"):
            for x in (v if isinstance(v, list) else [v]):
                b += struct.pack("<I", int(x, 16))
        elif fmt == "2S":
            for s in v:
                b += pack("KbtHandSide", s)
        elif fmt[0].isdigit():
            b += struct.pack("<" + fmt, *v)
        else:
            b += struct.pack("<" + fmt, int(v))
    return b


def offsets(t):
    out, o = {}, 0
    for name, fmt in LAYOUT[t]:
        out[name] = o
        if fmt == "2S":
            o += 2 * SIZES["KbtHandSide"]
        elif fmt.endswith("f"):
            o += 4 * (int(fmt[:-1]) if len(fmt) > 1 else 1)
        else:
            o += struct.calcsize("<" + fmt)
    return out


def protocol_doc():
    vectors = []
    for t, name, fields in CASES:
        b = pack(t, fields)
        assert len(b) == SIZES[t], (t, name, len(b))
        # u64 vai como TEXTO decimal: o JSONSerialization do iOS pode ler inteiros > 2^53 como double.
        json_fields = {k: (str(v) if dict(LAYOUT[t]).get(k) == "Q" else v) for k, v in fields.items()}
        vectors.append({"type": t, "name": name, "fields": json_fields, "hex": b.hex()})
    return {"_comment": "Gerado por gen_vectors.py a partir do layout de Source/pc_driver/common/protocol.h. "
                        "Conferido no CI contra o protocol.h ORIGINAL (protocol_harness.cpp). Não editar à mão.",
            "sizes": SIZES, "constants": CONSTANTS, "offsets": {t: offsets(t) for t in LAYOUT}, "vectors": vectors}


# ---------------------------------------------------------------------------------------------------------------
# Pareamento (PairingManager.java)
# ---------------------------------------------------------------------------------------------------------------
PAIR_INPUTS = {
    "salt": "00112233445566778899aabbccddeeff",
    "pin": "4821",
    "passphrase": "storm-otp",
    "randomChallenge": "a0a1a2a3a4a5a6a7a8a9aaabacadaeaf",
    "serverChallenge": "b0b1b2b3b4b5b6b7b8b9babbbcbdbebf",
    "clientSecret": "c0c1c2c3c4c5c6c7c8c9cacbcccdcecf",
    "serverSecret": "d0d1d2d3d4d5d6d7d8d9dadbdcdddedf",
}


def pairing_doc():
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

    cpem = open(os.path.join(KEYS, "client.crt.pem"), "rb").read()
    spem = open(os.path.join(KEYS, "server.crt.pem"), "rb").read()
    ckey = serialization.load_der_private_key(open(os.path.join(KEYS, "client.key.der"), "rb").read(), None)
    skey = serialization.load_der_private_key(open(os.path.join(KEYS, "server.key.der"), "rb").read(), None)
    ccert, scert = x509.load_pem_x509_certificate(cpem), x509.load_pem_x509_certificate(spem)
    I = {k: (bytes.fromhex(v) if k not in ("pin", "passphrase") else v) for k, v in PAIR_INPUTS.items()}

    def aes(key, data, enc):
        n = (len(data) + 15) & ~15
        data = data + b"\0" * (n - len(data))
        c = Cipher(algorithms.AES(key), modes.ECB())
        x = c.encryptor() if enc else c.decryptor()
        return x.update(data) + x.finalize()

    def sign(k, d):
        return k.sign(d, padding.PKCS1v15(), hashes.SHA256())

    out = {"inputs": PAIR_INPUTS,
           "clientCertSignature": ccert.signature.hex().upper(),
           "serverCertSignature": scert.signature.hex().upper(),
           "getServerCertArgs": "phrase=getservercert&salt=" + I["salt"].hex().upper() + "&clientcert=" + cpem.hex().upper(),
           "otpauth": hashlib.sha256((I["pin"] + I["salt"].hex().upper() + I["passphrase"]).encode()).hexdigest().upper(),
           "clientPairingSecret": (I["clientSecret"] + sign(ckey, I["clientSecret"])).hex().upper(),
           "pairingSecret": (I["serverSecret"] + sign(skey, I["serverSecret"])).hex().upper(),
           "hashes": {}}
    for name, h, hl in (("sha256", hashlib.sha256, 32), ("sha1", hashlib.sha1, 20)):
        key = h(I["salt"] + I["pin"].encode()).digest()[:16]
        server_resp = h(I["randomChallenge"] + scert.signature + I["serverSecret"]).digest()
        crh = h(I["serverChallenge"] + ccert.signature + I["clientSecret"]).digest()
        out["hashes"][name] = {
            "hashLength": hl,
            "aesKey": key.hex().upper(),
            "encryptedChallenge": aes(key, I["randomChallenge"], True).hex().upper(),
            "expectedServerResponse": server_resp.hex().upper(),
            "challengeResponse": aes(key, server_resp + I["serverChallenge"], True).hex().upper(),
            "challengeResponseHash": crh.hex().upper(),
            "encryptedChallengeResponseHash": aes(key, crh, True).hex().upper(),
        }
    out["_comment"] = ("Gerado por gen_vectors.py (Python cryptography). Conferido no CI pelo PairingHarness.java (JCE, "
                       "mesmas funções de PairingManager.java). Chaves em testkeys/ são só de teste.")
    return out


def dump(path, doc):
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(doc, fh, indent=1, sort_keys=True, ensure_ascii=False)
        fh.write("\n")


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "generate"
    if cmd == "generate":
        dump(PROTO, protocol_doc()); dump(PAIR, pairing_doc())
        print("gravados:", PROTO, PAIR)
        return 0
    if cmd == "c-input":
        doc = json.load(open(PROTO, encoding="utf-8"))
        for v in doc["vectors"]:
            print(v["type"], v["name"], *flat_values(v["type"], v["fields"]))
        return 0
    if cmd == "check-c":
        doc = json.load(open(PROTO, encoding="utf-8"))
        want = {v["name"] + "/" + v["type"]: v["hex"] for v in doc["vectors"]}
        got, offs, sizes, consts = {}, {}, {}, {}
        for line in open(argv[2], encoding="utf-8"):
            p = line.split()
            if not p:
                continue
            if p[0] == "VEC":
                got[p[2] + "/" + p[1]] = p[3]
            elif p[0] == "OFF":
                offs.setdefault(p[1], {})[p[2]] = int(p[3])
            elif p[0] == "SIZE":
                sizes[p[1]] = int(p[2])
            elif p[0] == "CONST":
                consts[p[1]] = int(p[2])
        bad = 0
        for k, h in want.items():
            if got.get(k) != h:
                print("DIVERGE", k, "\n  json:", h, "\n  orig:", got.get(k)); bad += 1
        if sizes != doc["sizes"]:
            print("DIVERGE sizes", sizes, doc["sizes"]); bad += 1
        if offs != doc["offsets"]:
            print("DIVERGE offsets", offs, doc["offsets"]); bad += 1
        if consts != doc["constants"]:
            print("DIVERGE constants", consts, doc["constants"]); bad += 1
        print("protocolo: %d vetores, %d tipos -> %s" % (len(want), len(sizes), "OK" if not bad else "FALHA (%d)" % bad))
        return 1 if bad else 0
    if cmd == "java-input":
        for k, v in PAIR_INPUTS.items():
            print("%s=%s" % (k, v))
        for n in ("client.crt.pem", "server.crt.pem", "client.key.der", "server.key.der"):
            print("file.%s=%s" % (n, os.path.join(KEYS, n)))
        return 0
    if cmd == "check-java":
        doc = json.load(open(PAIR, encoding="utf-8"))
        got = dict(l.strip().split("=", 1) for l in open(argv[2], encoding="utf-8") if "=" in l)
        want = {k: v for k, v in doc.items() if isinstance(v, str) and not k.startswith("_")}
        for hn, d in doc["hashes"].items():
            for k, v in d.items():
                want["%s.%s" % (hn, k)] = str(v)
        bad = 0
        for k, v in want.items():
            if got.get(k) != v:
                print("DIVERGE", k, "\n  json:", v[:96], "\n  java:", (got.get(k) or "")[:96]); bad += 1
        print("pareamento: %d valores -> %s" % (len(want), "OK" if not bad else "FALHA (%d)" % bad))
        return 1 if bad else 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
