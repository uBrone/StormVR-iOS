// StormCrypto — primitivas do pareamento GameStream/Apollo sobre o OpenSSL 3.5.10 já ligado ao app.
// Porte de AndroidCryptoProvider.java (identidade do cliente) e das partes criptográficas de PairingManager.java
// (AES-128-ECB sem padding, SHA-1/SHA-256, assinatura SHA256withRSA / SHA256withECDSA, assinatura do certificado).
// Nenhuma função registra material sensível (chave privada, PIN, segredos) em log.
#include "StormNative.h"

#include <string.h>
#include <time.h>

#include <openssl/bio.h>
#include <openssl/bn.h>
#include <openssl/evp.h>
#include <openssl/objects.h>
#include <openssl/pem.h>
#include <openssl/pkcs12.h>
#include <openssl/rand.h>
#include <openssl/x509.h>

static int copy_out(const unsigned char *src, size_t len, uint8_t *out, size_t cap, size_t *out_len) {
    if (!src || !out || !out_len || len > cap) return 0;
    memcpy(out, src, len);
    *out_len = len;
    return 1;
}

static int bio_out(BIO *bio, uint8_t *out, size_t cap, size_t *out_len) {
    char *p = NULL;
    long n = BIO_get_mem_data(bio, &p);
    return n > 0 && copy_out((const unsigned char *)p, (size_t)n, out, cap, out_len);
}

static X509 *load_cert(const uint8_t *data, size_t len) {
    if (!data || len == 0) return NULL;
    if (len > 10 && memcmp(data, "-----BEGIN", 10) == 0) {
        BIO *b = BIO_new_mem_buf(data, (int)len);
        X509 *x = b ? PEM_read_bio_X509(b, NULL, NULL, NULL) : NULL;
        BIO_free(b);
        return x;
    }
    const unsigned char *p = data;
    return d2i_X509(NULL, &p, (long)len);
}

static EVP_PKEY *load_pkcs8(const uint8_t *der, size_t len) {
    const unsigned char *p = der;
    PKCS8_PRIV_KEY_INFO *p8 = d2i_PKCS8_PRIV_KEY_INFO(NULL, &p, (long)len);
    if (!p8) return NULL;
    EVP_PKEY *k = EVP_PKCS82PKEY(p8);
    PKCS8_PRIV_KEY_INFO_free(p8);
    return k;
}

/// Mesmo certificado de AndroidCryptoProvider.generateCertKeyPair (linhas 114-160): RSA-2048, X.509 v3 sem extensões,
/// série = |BigInteger(8 bytes aleatórios)|, validade de agora até +20 anos, CN=NVIDIA GameStream Client (emissor =
/// sujeito), assinatura SHA256withRSA. Saída: certificado PEM com quebras de linha UNIX ("\n", exigência do servidor)
/// e chave privada PKCS#8 DER (o formato que o Android grava em client.key).
int storm_crypto_generate_client_identity(uint8_t *cert_pem, size_t cert_cap, size_t *cert_len,
                                          uint8_t *key_der, size_t key_cap, size_t *key_len) {
    int ok = 0;
    EVP_PKEY *pkey = EVP_RSA_gen(2048);
    X509 *x = X509_new();
    X509_NAME *name = X509_NAME_new();
    BIGNUM *bn = NULL;
    BIO *bio = NULL;
    PKCS8_PRIV_KEY_INFO *p8 = NULL;
    unsigned char *der = NULL;
    int n = 0;
    if (!pkey || !x || !name) goto done;

    unsigned char sn[8];
    if (RAND_bytes(sn, sizeof sn) != 1) goto done;
    if (sn[0] & 0x80) {                                   // BigInteger(sn).abs(): magnitude do complemento de dois
        int carry = 1;
        for (int i = 7; i >= 0; --i) { int v = (unsigned char)~sn[i] + carry; sn[i] = (unsigned char)v; carry = v >> 8; }
    }
    bn = BN_bin2bn(sn, sizeof sn, NULL);
    if (!bn) goto done;
    if (!X509_set_version(x, X509_VERSION_3)) goto done;
    if (!BN_to_ASN1_INTEGER(bn, X509_get_serialNumber(x))) goto done;

    time_t now = time(NULL);
    struct tm tmv;
    gmtime_r(&now, &tmv);
    tmv.tm_year += 20;                                     // Calendar.add(Calendar.YEAR, 20)
    time_t expires = timegm(&tmv);
    if (!ASN1_TIME_set(X509_getm_notBefore(x), now)) goto done;
    if (!ASN1_TIME_set(X509_getm_notAfter(x), expires)) goto done;

    if (!X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_UTF8, (const unsigned char *)"NVIDIA GameStream Client", -1, -1, 0)) goto done;
    if (!X509_set_subject_name(x, name) || !X509_set_issuer_name(x, name)) goto done;
    if (!X509_set_pubkey(x, pkey)) goto done;
    if (!X509_sign(x, pkey, EVP_sha256())) goto done;

    bio = BIO_new(BIO_s_mem());
    if (!bio || !PEM_write_bio_X509(bio, x)) goto done;
    if (!bio_out(bio, cert_pem, cert_cap, cert_len)) goto done;

    p8 = EVP_PKEY2PKCS8(pkey);
    if (!p8) goto done;
    n = i2d_PKCS8_PRIV_KEY_INFO(p8, &der);
    if (n <= 0 || !copy_out(der, (size_t)n, key_der, key_cap, key_len)) goto done;
    ok = 1;
done:
    if (der) { OPENSSL_cleanse(der, (size_t)(n > 0 ? n : 0)); OPENSSL_free(der); }
    PKCS8_PRIV_KEY_INFO_free(p8);
    BIO_free(bio);
    BN_free(bn);
    X509_NAME_free(name);
    X509_free(x);
    EVP_PKEY_free(pkey);
    return ok;
}

/// PKCS#12 só em memória, para o iOS montar a SecIdentity (SecPKCS12Import) usada no TLS com certificado de cliente.
/// Algoritmos "legados" de propósito (PBE SHA1+3DES, MAC SHA-1): é o conjunto que o SecPKCS12Import aceita em
/// todas as versões do iOS 15+. O arquivo nunca é gravado em disco; a senha é efêmera.
int storm_crypto_make_pkcs12(const uint8_t *cert, size_t cert_len, const uint8_t *key_der, size_t key_len,
                             const char *password, uint8_t *out, size_t cap, size_t *out_len) {
    int ok = 0;
    X509 *x = load_cert(cert, cert_len);
    EVP_PKEY *k = load_pkcs8(key_der, key_len);
    PKCS12 *p12 = NULL;
    unsigned char *der = NULL;
    int n = 0;
    if (!x || !k || !password) goto done;
    p12 = PKCS12_create(password, "StormVR", k, x, NULL,
                        NID_pbe_WithSHA1And3_Key_TripleDES_CBC, NID_pbe_WithSHA1And3_Key_TripleDES_CBC,
                        2048, -1, 0);
    if (!p12) goto done;
    if (!PKCS12_set_mac(p12, password, -1, NULL, 0, 2048, EVP_sha1())) goto done;
    n = i2d_PKCS12(p12, &der);
    if (n <= 0 || !copy_out(der, (size_t)n, out, cap, out_len)) goto done;
    ok = 1;
done:
    if (der) { OPENSSL_cleanse(der, (size_t)n); OPENSSL_free(der); }
    PKCS12_free(p12);
    EVP_PKEY_free(k);
    X509_free(x);
    return ok;
}

/// PEM ou DER -> DER.
int storm_crypto_cert_to_der(const uint8_t *cert, size_t len, uint8_t *out, size_t cap, size_t *out_len) {
    X509 *x = load_cert(cert, len);
    if (!x) return 0;
    unsigned char *der = NULL;
    int n = i2d_X509(x, &der);
    int ok = n > 0 && copy_out(der, (size_t)n, out, cap, out_len);
    OPENSSL_free(der);
    X509_free(x);
    return ok;
}

/// `X509Certificate.getSignature()` do Java: os bytes da assinatura (BIT STRING) do certificado.
int storm_crypto_cert_signature(const uint8_t *cert, size_t len, uint8_t *out, size_t cap, size_t *out_len) {
    X509 *x = load_cert(cert, len);
    if (!x) return 0;
    const ASN1_BIT_STRING *sig = NULL;
    X509_get0_signature(&sig, NULL, x);
    int ok = sig && copy_out(ASN1_STRING_get0_data(sig), (size_t)ASN1_STRING_length(sig), out, cap, out_len);
    X509_free(x);
    return ok;
}

/// AES-128-ECB SEM padding, bloco a bloco, como `performBlockCipher` com `AESLightEngine` (len múltiplo de 16).
int storm_crypto_aes128_ecb(int encrypt, const uint8_t key[16], const uint8_t *in, size_t len, uint8_t *out) {
    if (!key || !in || !out || len == 0 || (len % 16) != 0) return 0;
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int ok = 0, l1 = 0, l2 = 0;
    if (!ctx) return 0;
    if (EVP_CipherInit_ex(ctx, EVP_aes_128_ecb(), NULL, key, NULL, encrypt ? 1 : 0) != 1) goto done;
    EVP_CIPHER_CTX_set_padding(ctx, 0);
    if (EVP_CipherUpdate(ctx, out, &l1, in, (int)len) != 1) goto done;
    if (EVP_CipherFinal_ex(ctx, out + l1, &l2) != 1) goto done;
    ok = (size_t)(l1 + l2) == len;
done:
    EVP_CIPHER_CTX_free(ctx);
    return ok;
}

/// algo: 1 = SHA-1 (20 B), 256 = SHA-256 (32 B).
int storm_crypto_digest(int algo, const uint8_t *in, size_t len, uint8_t *out, size_t cap, size_t *out_len) {
    const EVP_MD *md = algo == 1 ? EVP_sha1() : (algo == 256 ? EVP_sha256() : NULL);
    unsigned char buf[EVP_MAX_MD_SIZE];
    unsigned int n = 0;
    if (!md || EVP_Digest(in, len, buf, &n, md, NULL) != 1) return 0;
    return copy_out(buf, n, out, cap, out_len);
}

/// `signData` (SHA256withRSA para chave RSA, SHA256withECDSA para EC).
int storm_crypto_sign_sha256(const uint8_t *key_der, size_t key_len, const uint8_t *data, size_t len,
                             uint8_t *out, size_t cap, size_t *out_len) {
    EVP_PKEY *k = load_pkcs8(key_der, key_len);
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    int ok = 0;
    size_t n = cap;
    if (!k || !ctx || !out || !out_len) goto done;
    if (EVP_DigestSignInit(ctx, NULL, EVP_sha256(), NULL, k) != 1) goto done;
    if (EVP_DigestSign(ctx, out, &n, data, len) != 1) goto done;
    *out_len = n;
    ok = 1;
done:
    EVP_MD_CTX_free(ctx);
    EVP_PKEY_free(k);
    return ok;
}

/// `verifySignature` com a chave pública do certificado. 1 = válida, 0 = inválida, -1 = erro de entrada.
int storm_crypto_verify_sha256(const uint8_t *cert, size_t cert_len, const uint8_t *data, size_t len,
                               const uint8_t *sig, size_t sig_len) {
    X509 *x = load_cert(cert, cert_len);
    EVP_PKEY *k = x ? X509_get_pubkey(x) : NULL;
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    int r = -1;
    if (!k || !ctx) goto done;
    if (EVP_DigestVerifyInit(ctx, NULL, EVP_sha256(), NULL, k) != 1) goto done;
    r = EVP_DigestVerify(ctx, sig, sig_len, data, len) == 1 ? 1 : 0;
done:
    EVP_MD_CTX_free(ctx);
    EVP_PKEY_free(k);
    X509_free(x);
    return r;
}

/// Bytes aleatórios criptograficamente seguros (SecureRandom do Java).
int storm_crypto_random(uint8_t *out, size_t len) {
    return RAND_bytes(out, (int)len) == 1;
}
