#!/usr/bin/env python3
"""Verificações estáticas do projeto iOS (rodam em qualquer sistema, inclusive Windows).

  * project.yml: alvos esperados, permissões, iOS mínimo, MediaPipe por revisão fixa;
  * versions.env: hashes SHA-256 bem formados e coerentes com o código;
  * estrutura de pastas exigida (StormCore ... Tests);
  * ponte nativa aponta para o moonlight-common-c e o protocol.h ORIGINAIS;
  * workflow não contém segredos nem build de simulador como produto.

Uso: check_project.py   (código de saída 1 se algo falhar)
"""
import os
import re
import sys

import yaml

IOS = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ROOT = os.path.abspath(os.path.join(IOS, "..", ".."))
failures = []


def check(name, ok, detail=""):
    print("%s %s%s" % ("OK  " if ok else "FALHA", name, (" — " + detail) if detail else ""))
    if not ok:
        failures.append(name)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def env():
    out = {}
    for line in read(os.path.join(IOS, "ThirdParty", "versions.env")).splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            out[k] = v
    return out


def main():
    for d in ("StormCore", "StormTracking", "StormStreaming", "StormRender", "StormInput",
              "StormSaber", "ThirdParty", "Resources", "Tests"):
        check("pasta Source/ios/" + d, os.path.isdir(os.path.join(IOS, d)))

    spec = yaml.safe_load(read(os.path.join(IOS, "project.yml")))
    targets = spec.get("targets", {})
    for t in ("StormVR", "StormCore", "StormTracking", "StormStreaming", "StormNative",
              "StormRender", "StormInput", "StormSaber", "StormVRTests"):
        check("alvo " + t, t in targets)
    app = targets.get("StormVR", {})
    props = app.get("info", {}).get("properties", {})
    for key in ("NSCameraUsageDescription", "NSMotionUsageDescription",
                "NSLocalNetworkUsageDescription", "NSBluetoothAlwaysUsageDescription"):
        check("permissão " + key, bool(str(props.get(key, "")).strip()))
    check("NSBonjourServices com _nvstream._tcp (busca automática de PCs)",
          "_nvstream._tcp" in (props.get("NSBonjourServices") or []))
    check("orientações retrato + paisagem", set(props.get("UISupportedInterfaceOrientations", [])) == {
        "UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"})
    check("iOS mínimo 15.0", spec["options"]["deploymentTarget"]["iOS"] == "15.0")
    check("bundle ID próprio (não com.stormvr.app do Android)",
          spec["settings"]["base"]["STORMVR_BUNDLE_ID"] not in ("", "com.stormvr.app"),
          spec["settings"]["base"]["STORMVR_BUNDLE_ID"])

    e = env()
    for k in ("OPENSSL_SHA256", "OPUS_SHA256", "HAND_MODEL_SHA256", "XCODEGEN_SHA256", "MEDIAPIPE_LICENSE_SHA256"):
        check("versions.env " + k + " é SHA-256", bool(re.fullmatch(r"[0-9a-f]{64}", e.get(k, ""))))
    mp = spec.get("packages", {}).get("MediaPipe", {})
    check("MediaPipe fixado por revisão", mp.get("revision") == e.get("MEDIAPIPE_REVISION"), str(mp.get("revision")))
    check("MediaPipe pelo repositório oficial", mp.get("url") == "https://github.com/google-ai-edge/mediapipe")
    hm = read(os.path.join(IOS, "StormTracking", "HandModel.swift"))
    check("HandModel.swift usa o mesmo SHA-256 do versions.env", e.get("HAND_MODEL_SHA256", "x") in hm)
    vi = read(os.path.join(IOS, "Scripts", "verify_ipa.py"))
    check("verify_ipa.py usa o mesmo SHA-256 do versions.env", e.get("HAND_MODEL_SHA256", "x") in vi)

    mlc = os.path.join(ROOT, e.get("MOONLIGHT_COMMON_C_DIR", "?"))
    check("moonlight-common-c original existe", os.path.isfile(os.path.join(mlc, "src", "Limelight.h")), mlc)
    check("fork Apollo (pacotes 0x3000-0x3002 em ControlStream.c)",
          "0x3000" in read(os.path.join(mlc, "src", "ControlStream.c")))
    base = spec["settings"]["base"]
    check("ponte usa o moonlight-common-c original",
          base["STORMVR_MLC_SRC"].endswith("android/moonlightcore/src/main/jni/moonlight-core/moonlight-common-c/src"))
    check("ponte usa o protocol.h original", base["STORMVR_PROTOCOL_DIR"].endswith("pc_driver/common"))

    # --- Fase 3: protocolo, PCLink, Apollo ---
    golden = os.path.join(IOS, "Tests", "Golden")
    for n in ("protocol_vectors.json", "pairing_vectors.json", "gen_vectors.py", "protocol_harness.cpp",
              "PairingHarness.java", "testkeys/client.crt.pem", "testkeys/server.crt.pem", "testkeys/server2.crt.pem"):
        check("vetores dourados: " + n, os.path.isfile(os.path.join(golden, n)))
    check("harness C usa o protocol.h ORIGINAL", '#include "protocol.h"' in read(os.path.join(golden, "protocol_harness.cpp")))
    test_sources = [x if isinstance(x, str) else x.get("path") for x in targets.get("StormVRTests", {}).get("sources", [])]
    for n in ("Tests/Golden/protocol_vectors.json", "Tests/Golden/pairing_vectors.json", "Tests/Golden/testkeys"):
        check("recurso de teste no bundle: " + n, n in test_sources)

    def sources(*dirs):
        for d in dirs:
            for base, _, files in os.walk(os.path.join(IOS, d)):
                for fn in files:
                    if fn.endswith((".swift", ".c", ".h", ".m")):
                        yield os.path.relpath(os.path.join(base, fn), IOS), read(os.path.join(base, fn))

    shipped = list(sources("App", "StormCore", "StormStreaming", "StormTracking", "StormRender", "StormInput", "StormSaber"))
    for needle, why in (("MockApollo", "mock só nos testes"), ("InMemorySecretStore()", "segredos só no Keychain no app"),
                        ("255.255.255.255", "sem broadcast"), ("allowBroadcast", "sem broadcast"),
                        ("NWMulticastGroup", "sem multicast"), ("NWConnectionGroup", "sem multicast")):
        hits = [p for p, txt in shipped if needle in txt and not (needle == "InMemorySecretStore()" and p.endswith("ClientIdentity.swift"))]
        check("código do app sem '%s' (%s)" % (needle, why), not hits, ", ".join(hits))
    # Nada de aceitar qualquer certificado: o único verify block do app é o do NvTLSContext (pinning).
    tls_hits = [p for p, txt in shipped if "sec_protocol_options_set_verify_block" in txt]
    check("verificação TLS só no transporte com pinning", tls_hits == [os.path.join("StormStreaming", "Sources", "Moonlight", "NWHTTPTransport.swift")],
          ", ".join(tls_hits))
    check("nenhum 'complete(true)' incondicional no app", not any("complete(true)" in t for _, t in shipped))

    wf_path = os.path.join(ROOT, ".github", "workflows", "ios.yml")
    if os.path.isfile(wf_path):
        wf = read(wf_path)
        check("workflow sem uso de secrets", "secrets." not in wf)
        check("workflow compila para iphoneos", "-sdk iphoneos" in wf)
        check("workflow desliga assinatura", "CODE_SIGNING_ALLOWED=NO" in wf)
        check("workflow confere vetores com o protocol.h original", "check-c" in wf and "protocol_harness.cpp" in wf)
        check("workflow confere vetores com o PairingManager (Java)", "check-java" in wf and "PairingHarness.java" in wf)
    else:
        check("workflow .github/workflows/ios.yml existe", False)

    print("\nRESULTADO:", "OK" if not failures else "FALHA (%d)" % len(failures))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
