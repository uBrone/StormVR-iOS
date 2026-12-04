#!/usr/bin/env python3
"""Verifica um IPA do StormVR sem depender de ferramentas da Apple.

Confere:
  * estrutura Payload/StormVR.app;
  * Info.plist: identificador, executável, iOS mínimo, permissões, plataforma iphoneos
    (prova de que é build para APARELHO, não para simulador);
  * executável principal: Mach-O arm64 (thin ou fat só com arm64) e LC_BUILD_VERSION
    com plataforma iOS (PLATFORM_IOS = 2), não iOS Simulator (7) nem macOS (1);
  * modelo hand_landmarker.task presente com o SHA-256 fixado;
  * textos de licença presentes;
  * ausência de assinatura (o IPA do CI é sem assinatura; o Sideloadly assina na instalação).

Uso: verify_ipa.py <arquivo.ipa> [--json relatorio.json]
Sai com código 1 se alguma verificação falhar.
"""
import hashlib
import json
import plistlib
import struct
import sys
import zipfile

APP = "Payload/StormVR.app/"
MODEL_SHA256 = "fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1"
REQUIRED_USAGE_KEYS = (
    "NSCameraUsageDescription",
    "NSMotionUsageDescription",
    "NSLocalNetworkUsageDescription",
    "NSBluetoothAlwaysUsageDescription",
)
REQUIRED_LICENSES = (
    "StormVR-LICENSE.txt",
    "moonlight-common-c-LICENSE.txt",
    "enet-LICENSE.txt",
    "OpenSSL-LICENSE.txt",
    "Opus-COPYING.txt",
    "MediaPipe-LICENSE.txt",
)

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
CPU_TYPE_ARM64 = 0x0100000C
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
# <mach-o/loader.h>: PLATFORM_MACOS 1, PLATFORM_IOS 2, PLATFORM_MACCATALYST 6, PLATFORM_IOSSIMULATOR 7
PLATFORM_IOS = 2
PLATFORMS = {1: "macOS", 2: "iOS", 6: "MacCatalyst", 7: "iOS Simulator"}


def macho_slices(data):
    """Devolve [(cputype, offset)] de um Mach-O thin ou fat."""
    magic_be = struct.unpack_from(">I", data, 0)[0]
    if magic_be == FAT_MAGIC:
        n = struct.unpack_from(">I", data, 4)[0]
        out = []
        for i in range(n):
            cputype, _sub, offset, _size, _align = struct.unpack_from(">iiIII", data, 8 + i * 20)
            out.append((cputype & 0xFFFFFFFF, offset))
        return out
    magic_le = struct.unpack_from("<I", data, 0)[0]
    if magic_le == MH_MAGIC_64:
        return [(struct.unpack_from("<I", data, 4)[0], 0)]
    raise ValueError("não é um Mach-O (magic 0x%08x)" % magic_be)


def macho_platform(data, offset):
    """Plataforma do LC_BUILD_VERSION (ou 'iOS' via LC_VERSION_MIN_IPHONEOS)."""
    magic, _cpu, _sub, _ftype, ncmds, _size, _flags, _res = struct.unpack_from("<IiiIIIII", data, offset)
    if magic != MH_MAGIC_64:
        raise ValueError("fatia não é Mach-O 64 bits")
    p = offset + 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, p)
        if cmd == LC_BUILD_VERSION:
            return struct.unpack_from("<I", data, p + 8)[0]
        if cmd == LC_VERSION_MIN_IPHONEOS:
            return PLATFORM_IOS
        p += cmdsize
    return None


def verify(ipa_path):
    checks = []

    def check(name, ok, detail=""):
        checks.append({"check": name, "ok": bool(ok), "detail": detail})

    z = zipfile.ZipFile(ipa_path)
    names = set(z.namelist())
    check("Payload/StormVR.app presente", any(n.startswith(APP) for n in names))

    info = {}
    if APP + "Info.plist" in names:
        info = plistlib.loads(z.read(APP + "Info.plist"))
    check("Info.plist legível", bool(info))
    exe = info.get("CFBundleExecutable", "")
    check("CFBundleExecutable", exe == "StormVR", exe)
    check("CFBundleIdentifier definido", bool(info.get("CFBundleIdentifier")), info.get("CFBundleIdentifier", ""))
    check("MinimumOSVersion 15.0", info.get("MinimumOSVersion") == "15.0", str(info.get("MinimumOSVersion")))
    check("DTPlatformName = iphoneos (build de aparelho)", info.get("DTPlatformName") == "iphoneos",
          str(info.get("DTPlatformName")))
    check("CFBundleSupportedPlatforms = [iPhoneOS]", info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"],
          str(info.get("CFBundleSupportedPlatforms")))
    check("UIRequiredDeviceCapabilities contém arm64", "arm64" in (info.get("UIRequiredDeviceCapabilities") or []))
    for key in REQUIRED_USAGE_KEYS:
        check("permissão " + key, bool(str(info.get(key, "")).strip()), str(info.get(key, ""))[:60])
    check("NSBonjourServices contém _nvstream._tcp", "_nvstream._tcp" in (info.get("NSBonjourServices") or []),
          str(info.get("NSBonjourServices")))
    commit = str(info.get("StormVRGitCommit", ""))
    check("commit gravado no Info.plist", len(commit) >= 7 and commit != "local", commit)

    arch_detail = ""
    if exe and APP + exe in names:
        data = z.read(APP + exe)
        try:
            slices = macho_slices(data)
            cpus = sorted({c for c, _ in slices})
            arch_detail = ",".join("arm64" if c == CPU_TYPE_ARM64 else hex(c) for c in cpus)
            check("executável só arm64", cpus == [CPU_TYPE_ARM64], arch_detail)
            plats = {macho_platform(data, off) for _, off in slices}
            pnames = ",".join(PLATFORMS.get(p, str(p)) for p in plats)
            check("plataforma Mach-O = iOS (não simulador)", plats == {PLATFORM_IOS}, pnames)
        except (ValueError, struct.error) as e:
            check("executável Mach-O válido", False, str(e))
    else:
        check("executável presente", False, exe)

    model = APP + "hand_landmarker.task"
    if model in names:
        digest = hashlib.sha256(z.read(model)).hexdigest()
        check("modelo hand_landmarker.task (SHA-256)", digest == MODEL_SHA256, digest)
    else:
        check("modelo hand_landmarker.task presente", False)

    for lic in REQUIRED_LICENSES:
        check("licença " + lic, APP + lic in names)

    check("IPA sem assinatura (sem _CodeSignature/embedded.mobileprovision)",
          not any(n.startswith(APP + "_CodeSignature/") or n == APP + "embedded.mobileprovision" for n in names))

    size = sum(i.file_size for i in z.infolist())
    return {"ipa": ipa_path, "uncompressed_bytes": size, "arch": arch_detail,
            "ok": all(c["ok"] for c in checks), "checks": checks}


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    report = verify(argv[1])
    for c in report["checks"]:
        print("%s %s%s" % ("OK  " if c["ok"] else "FALHA", c["check"], (" — " + c["detail"]) if c["detail"] else ""))
    if len(argv) >= 4 and argv[2] == "--json":
        with open(argv[3], "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=2)
    print("RESULTADO:", "OK" if report["ok"] else "FALHA")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
