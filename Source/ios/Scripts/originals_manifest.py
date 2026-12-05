#!/usr/bin/env python3
"""Manifesto de preservação dos arquivos originais do StormVR.

Garante que o porte iOS não altera nenhum arquivo do projeto original
(app Android, driver Windows, driver Linux/DroidDeck, firmware ESP32, LICENSE, README).

Uso:
  originals_manifest.py generate [--upstream-tree tree.json]   # grava o manifesto
  originals_manifest.py verify                                  # falha se algo mudou

Conjunto de originais = arquivos versionados (ou versionáveis) pelo Git nas pastas
originais + os arquivos listados em Tests/Preservation/excluded_from_remote.txt, que
existem só na cópia local e não vão para o repositório remoto.

  * categoria "android-binary": o hash fica no manifesto público; na cópia local o
    arquivo é conferido, no CI a ausência é aceita.
  * categoria "android-build": saídas de compilação e da IDE que o repositório original
    versiona (build/, .gradle/, .idea/, local.properties). Não entram no manifesto e não são
    conferidas: mudam a cada build do Android e não fazem parte do código-fonte.
  * categoria "secret" (credenciais): o hash NÃO entra no manifesto público (permitiria
    testar senhas por força bruta); fica em originals.local.sha256, ignorado pelo Git.

--upstream-tree: JSON da API do GitHub (git/trees/<ref>?recursive=1) do upstream. Quando
informado, cada original presente também é comparado pelo SHA-1 de blob do Git.
"""
import fnmatch
import glob
import hashlib
import json
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
PRES = os.path.join(ROOT, "Source", "ios", "Tests", "Preservation")
MANIFEST = os.path.join(PRES, "originals.sha256")
LOCAL_MANIFEST = os.path.join(PRES, "originals.local.sha256")
EXCLUSIONS = os.path.join(PRES, "excluded_from_remote.txt")
SECRET_MARK = "SECRET-NOT-PUBLISHED"
ORIGINAL_PREFIXES = (
    "Source/android/",
    "Source/pc_driver/",
    "Source/linux_droiddeck/",
    "Source/esp32_firmware/",
)
ORIGINAL_FILES = ("LICENSE", "README.md")


def is_original(path):
    return path in ORIGINAL_FILES or path.startswith(ORIGINAL_PREFIXES)


def exclusions():
    """[(categoria, padrão)] do arquivo de exclusões."""
    out = []
    with open(EXCLUSIONS, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#"):
                cat, pat = line.split(None, 1)
                out.append((cat, pat.strip()))
    return out


def excluded_category(path, excl):
    for cat, pat in excl:
        if fnmatch.fnmatchcase(path, pat):
            return cat
    return None


def git_files():
    out = subprocess.run(
        ["git", "-c", "core.quotepath=off", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=ROOT, check=True, capture_output=True,
    ).stdout
    files = [p.decode("utf-8") for p in out.split(b"\0") if p]
    return sorted(p for p in files if is_original(p))


def local_excluded_files(excl):
    found = set()
    for _cat, pat in excl:
        for p in glob.glob(os.path.join(ROOT, pat)):
            if os.path.isfile(p):
                found.add(os.path.relpath(p, ROOT).replace(os.sep, "/"))
    return found


def present_originals(excl):
    return sorted(set(git_files()) | local_excluded_files(excl))


def sha256(path):
    h = hashlib.sha256()
    with open(os.path.join(ROOT, path), "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def git_blob_sha1(path):
    with open(os.path.join(ROOT, path), "rb") as f:
        data = f.read()
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def read_manifest(path):
    entries = {}
    if not os.path.isfile(path):
        return entries
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            digest, p = line.split("  ", 1)
            entries[p] = digest
    return entries


def generate(upstream_tree=None):
    excl = exclusions()
    files = [p for p in present_originals(excl) if excluded_category(p, excl) != "android-build"]
    if upstream_tree:
        tree = json.load(open(upstream_tree, encoding="utf-8"))
        if tree.get("truncated"):
            sys.exit("árvore upstream truncada; não é possível comparar")
        remote = {e["path"]: e["sha"] for e in tree["tree"] if e["type"] == "blob"}
        bad = [p for p in files if remote.get(p) != git_blob_sha1(p)]
        if bad:
            sys.exit("arquivos diferentes do upstream (%d): %s" % (len(bad), bad[:20]))
        print("OK: %d arquivos idênticos ao upstream (SHA-1 de blob do Git)." % len(files))
    with open(MANIFEST, "w", encoding="utf-8", newline="\n") as f, \
         open(LOCAL_MANIFEST, "w", encoding="utf-8", newline="\n") as lf:
        f.write("# SHA-256 dos arquivos originais do StormVR (não podem ser alterados pelo porte iOS).\n")
        f.write("# Gerado por Source/ios/Scripts/originals_manifest.py generate. Formato: <sha256>  <caminho>\n")
        f.write("# %s = arquivo com credenciais, só na cópia local; hash em originals.local.sha256.\n" % SECRET_MARK)
        lf.write("# LOCAL, NÃO VERSIONAR: hashes dos originais com credenciais.\n")
        for p in files:
            if excluded_category(p, excl) == "secret":
                f.write("%s  %s\n" % (SECRET_MARK, p))
                lf.write("%s  %s\n" % (sha256(p), p))
            else:
                f.write("%s  %s\n" % (sha256(p), p))
    print("manifesto gravado: %d arquivos -> %s" % (len(files), os.path.relpath(MANIFEST, ROOT)))


def verify():
    excl = exclusions()
    expected = read_manifest(MANIFEST)
    local = read_manifest(LOCAL_MANIFEST)
    present = set(present_originals(excl))
    missing, changed, absent_ok, unchecked_secret = [], [], [], []
    for p, digest in sorted(expected.items()):
        if p not in present:
            (absent_ok if excluded_category(p, excl) else missing).append(p)
            continue
        if digest == SECRET_MARK:
            if p in local:
                if sha256(p) != local[p]:
                    changed.append(p)
            else:
                unchecked_secret.append(p)
        elif sha256(p) != digest:
            changed.append(p)
    extra = sorted(p for p in present - set(expected) if excluded_category(p, excl) != "android-build")
    for label, items in (("AUSENTES", missing), ("NOVOS (não previstos)", extra), ("ALTERADOS", changed)):
        if items:
            print("%s: %d" % (label, len(items)))
            for p in items[:50]:
                print("   ", p)
    if missing or extra or changed:
        sys.exit("FALHA: os arquivos originais não estão preservados.")
    checked = len(expected) - len(absent_ok) - len(unchecked_secret)
    print("OK: %d de %d arquivos originais conferidos (SHA-256 idêntico)." % (checked, len(expected)))
    if absent_ok:
        print("    %d ausentes por política (só na cópia local; excluded_from_remote.txt)." % len(absent_ok))
    if unchecked_secret:
        print("    %d com credenciais presentes, mas sem manifesto local para conferir." % len(unchecked_secret))


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "generate":
        tree = sys.argv[3] if len(sys.argv) >= 4 and sys.argv[2] == "--upstream-tree" else None
        generate(tree)
    elif len(sys.argv) == 2 and sys.argv[1] == "verify":
        verify()
    else:
        sys.exit(__doc__)
