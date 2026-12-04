"""Testes do verificador de IPA (verify_ipa.py) com IPAs sintéticos.

Não substituem a verificação do IPA real feita no CI: só garantem que o verificador
reprova o que deve reprovar (simulador, x86_64, modelo errado, assinatura...).
"""
import hashlib
import io
import os
import plistlib
import struct
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "Scripts"))
import verify_ipa  # noqa: E402

MODEL = b"modelo-falso"


def macho(cputype=verify_ipa.CPU_TYPE_ARM64, platform=verify_ipa.PLATFORM_IOS):
    build_version = struct.pack("<IIIIII", verify_ipa.LC_BUILD_VERSION, 24, platform, 0x000F0000, 0, 0)
    header = struct.pack("<IiiIIIII", verify_ipa.MH_MAGIC_64, cputype, 0, 2, 1, len(build_version), 0, 0)
    return header + build_version


def make_ipa(path, *, exe=None, plat="iphoneos", model=MODEL, signed=False, drop_license=None, commit="abcdef1234567",
             bonjour=("_nvstream._tcp",)):
    info = {
        "CFBundleExecutable": "StormVR", "CFBundleIdentifier": "io.github.stormvr.ios",
        "MinimumOSVersion": "15.0", "DTPlatformName": plat,
        "CFBundleSupportedPlatforms": ["iPhoneOS" if plat == "iphoneos" else "iPhoneSimulator"],
        "UIRequiredDeviceCapabilities": ["arm64"], "StormVRGitCommit": commit,
    }
    if bonjour is not None:
        info["NSBonjourServices"] = list(bonjour)
    for k in verify_ipa.REQUIRED_USAGE_KEYS:
        info[k] = "uso"
    with zipfile.ZipFile(path, "w") as z:
        app = verify_ipa.APP
        z.writestr(app + "Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
        z.writestr(app + "StormVR", exe if exe is not None else macho())
        z.writestr(app + "hand_landmarker.task", model)
        for lic in verify_ipa.REQUIRED_LICENSES:
            if lic != drop_license:
                z.writestr(app + lic, "licença")
        if signed:
            z.writestr(app + "_CodeSignature/CodeResources", "x")


class VerifyIpaTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.path = os.path.join(self.tmp, "t.ipa")
        self._orig = verify_ipa.MODEL_SHA256
        verify_ipa.MODEL_SHA256 = hashlib.sha256(MODEL).hexdigest()

    def tearDown(self):
        verify_ipa.MODEL_SHA256 = self._orig

    def failed(self, **kw):
        make_ipa(self.path, **kw)
        r = verify_ipa.verify(self.path)
        return {c["check"] for c in r["checks"] if not c["ok"]}

    def test_valid_ipa_passes(self):
        self.assertEqual(self.failed(), set())

    def test_simulator_build_is_rejected(self):
        f = self.failed(plat="iphonesimulator", exe=macho(platform=7))
        self.assertIn("DTPlatformName = iphoneos (build de aparelho)", f)
        self.assertIn("plataforma Mach-O = iOS (não simulador)", f)

    def test_x86_64_is_rejected(self):
        self.assertIn("executável só arm64", self.failed(exe=macho(cputype=0x01000007)))

    def test_fat_binary_with_only_arm64_passes(self):
        thin = macho()
        fat = struct.pack(">II", verify_ipa.FAT_MAGIC, 1) + struct.pack(">iiIII", verify_ipa.CPU_TYPE_ARM64, 0, 4096, len(thin), 12)
        fat = fat.ljust(4096, b"\0") + thin
        self.assertEqual(self.failed(exe=fat), set())

    def test_missing_bonjour_service_is_rejected(self):
        self.assertIn("NSBonjourServices contém _nvstream._tcp", self.failed(bonjour=None))
        self.assertIn("NSBonjourServices contém _nvstream._tcp", self.failed(bonjour=("_http._tcp",)))

    def test_wrong_model_is_rejected(self):
        self.assertIn("modelo hand_landmarker.task (SHA-256)", self.failed(model=b"outro"))

    def test_signed_ipa_is_flagged(self):
        self.assertIn("IPA sem assinatura (sem _CodeSignature/embedded.mobileprovision)", self.failed(signed=True))

    def test_missing_license_is_rejected(self):
        self.assertIn("licença OpenSSL-LICENSE.txt", self.failed(drop_license="OpenSSL-LICENSE.txt"))

    def test_local_commit_is_rejected(self):
        self.assertIn("commit gravado no Info.plist", self.failed(commit="local"))

    def test_macos_binary_is_rejected(self):
        self.assertIn("plataforma Mach-O = iOS (não simulador)", self.failed(exe=macho(platform=1)))

    def test_not_macho_is_rejected(self):
        self.assertIn("executável Mach-O válido", self.failed(exe=b"\0" * 64))


if __name__ == "__main__":
    unittest.main()
