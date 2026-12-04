// PairingHarness.java — reproduz, com o JCE do JDK, as funções de
// Source/android/moonlightcore/src/main/java/com/limelight/nvstream/http/PairingManager.java
// (saltPin, generateAesKey, performBlockCipher/encryptAes/decryptAes, signData, getSignature, bytesToHex, otpauth).
// A única troca é o AESLightEngine do BouncyCastle pelo "AES/ECB/NoPadding" do JCE, que é o mesmo AES-128 bloco a
// bloco. O PairingManager original não compila fora do Android (BouncyCastle/Toast/XmlPull), por isso as funções
// são transcritas aqui, sem alteração de lógica.
//   javac -d build PairingHarness.java && python gen_vectors.py java-input | java -cp build PairingHarness > saida.txt
//   python gen_vectors.py check-java saida.txt
import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.InputStreamReader;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.security.KeyFactory;
import java.security.MessageDigest;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.spec.PKCS8EncodedKeySpec;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import javax.crypto.Cipher;
import javax.crypto.spec.SecretKeySpec;

public class PairingHarness {
    // ---- transcrito de PairingManager.java ----
    final private static char[] hexArray = "0123456789ABCDEF".toCharArray();
    private static String bytesToHex(byte[] bytes) {
        char[] hexChars = new char[bytes.length * 2];
        for (int j = 0; j < bytes.length; j++) {
            int v = bytes[j] & 0xFF;
            hexChars[j * 2] = hexArray[v >>> 4];
            hexChars[j * 2 + 1] = hexArray[v & 0x0F];
        }
        return new String(hexChars);
    }

    private static byte[] hexToBytes(String s) {
        int len = s.length();
        byte[] data = new byte[len / 2];
        for (int i = 0; i < len; i += 2) {
            data[i / 2] = (byte) ((Character.digit(s.charAt(i), 16) << 4) + Character.digit(s.charAt(i + 1), 16));
        }
        return data;
    }

    private static byte[] saltPin(byte[] salt, String pin) throws Exception {
        byte[] saltedPin = new byte[salt.length + pin.length()];
        System.arraycopy(salt, 0, saltedPin, 0, salt.length);
        System.arraycopy(pin.getBytes("UTF-8"), 0, saltedPin, salt.length, pin.length());
        return saltedPin;
    }

    private static byte[] performBlockCipher(Cipher blockCipher, byte[] input) throws Exception {
        int blockSize = 16;
        int blockRoundedSize = (input.length + (blockSize - 1)) & ~(blockSize - 1);
        byte[] blockRoundedInputData = Arrays.copyOf(input, blockRoundedSize);
        byte[] blockRoundedOutputData = new byte[blockRoundedSize];
        for (int offset = 0; offset < blockRoundedSize; offset += blockSize) {
            blockCipher.update(blockRoundedInputData, offset, blockSize, blockRoundedOutputData, offset);
        }
        return blockRoundedOutputData;
    }

    private static byte[] encryptAes(byte[] plaintextData, byte[] aesKey) throws Exception {
        Cipher c = Cipher.getInstance("AES/ECB/NoPadding");
        c.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(aesKey, "AES"));
        return performBlockCipher(c, plaintextData);
    }

    private static byte[] decryptAes(byte[] encryptedData, byte[] aesKey) throws Exception {
        Cipher c = Cipher.getInstance("AES/ECB/NoPadding");
        c.init(Cipher.DECRYPT_MODE, new SecretKeySpec(aesKey, "AES"));
        return performBlockCipher(c, encryptedData);
    }

    private static byte[] hashData(String algo, byte[] data) throws Exception {
        return MessageDigest.getInstance(algo).digest(data);
    }

    private static byte[] generateAesKey(String algo, byte[] keyData) throws Exception {
        return Arrays.copyOf(hashData(algo, keyData), 16);
    }

    private static byte[] concatBytes(byte[] a, byte[] b) {
        byte[] c = new byte[a.length + b.length];
        System.arraycopy(a, 0, c, 0, a.length);
        System.arraycopy(b, 0, c, a.length, b.length);
        return c;
    }

    private static byte[] signData(byte[] data, PrivateKey key) throws Exception {
        Signature sig = Signature.getInstance("SHA256withRSA");
        sig.initSign(key);
        sig.update(data);
        return sig.sign();
    }

    private static boolean verifySignature(byte[] data, byte[] signature, X509Certificate cert) throws Exception {
        Signature sig = Signature.getInstance("SHA256withRSA");
        sig.initVerify(cert.getPublicKey());
        sig.update(data);
        return sig.verify(signature);
    }
    // ---- fim do trecho transcrito ----

    public static void main(String[] args) throws Exception {
        Map<String, String> in = new HashMap<>();
        BufferedReader r = new BufferedReader(new InputStreamReader(System.in, "UTF-8"));
        for (String l; (l = r.readLine()) != null; ) {
            int i = l.indexOf('=');
            if (i > 0) in.put(l.substring(0, i).trim(), l.substring(i + 1).trim());
        }
        byte[] cpem = Files.readAllBytes(Paths.get(in.get("file.client.crt.pem")));
        byte[] spem = Files.readAllBytes(Paths.get(in.get("file.server.crt.pem")));
        CertificateFactory cf = CertificateFactory.getInstance("X.509");
        X509Certificate ccert = (X509Certificate) cf.generateCertificate(new ByteArrayInputStream(cpem));
        X509Certificate scert = (X509Certificate) cf.generateCertificate(new ByteArrayInputStream(spem));
        KeyFactory kf = KeyFactory.getInstance("RSA");
        PrivateKey ckey = kf.generatePrivate(new PKCS8EncodedKeySpec(Files.readAllBytes(Paths.get(in.get("file.client.key.der")))));
        PrivateKey skey = kf.generatePrivate(new PKCS8EncodedKeySpec(Files.readAllBytes(Paths.get(in.get("file.server.key.der")))));

        byte[] salt = hexToBytes(in.get("salt"));
        String pin = in.get("pin");
        String passphrase = in.get("passphrase");
        byte[] randomChallenge = hexToBytes(in.get("randomChallenge"));
        byte[] serverChallenge = hexToBytes(in.get("serverChallenge"));
        byte[] clientSecret = hexToBytes(in.get("clientSecret"));
        byte[] serverSecret = hexToBytes(in.get("serverSecret"));

        String saltStr = bytesToHex(salt);
        System.out.println("clientCertSignature=" + bytesToHex(ccert.getSignature()));
        System.out.println("serverCertSignature=" + bytesToHex(scert.getSignature()));
        // "pemCertBytes" = o arquivo client.crt (PEM) como o AndroidCryptoProvider o grava
        System.out.println("getServerCertArgs=phrase=getservercert&salt=" + saltStr + "&clientcert=" + bytesToHex(cpem));
        // otpauth: PairingManager.java:212-227
        byte[] otp = MessageDigest.getInstance("SHA-256").digest((pin + saltStr + passphrase).getBytes());
        StringBuilder hexString = new StringBuilder();
        for (byte b : otp) hexString.append(String.format("%02X", b));
        System.out.println("otpauth=" + hexString);
        byte[] clientPairingSecret = concatBytes(clientSecret, signData(clientSecret, ckey));
        System.out.println("clientPairingSecret=" + bytesToHex(clientPairingSecret));
        byte[] pairingSecret = concatBytes(serverSecret, signData(serverSecret, skey));
        System.out.println("pairingSecret=" + bytesToHex(pairingSecret));
        if (!verifySignature(serverSecret, Arrays.copyOfRange(pairingSecret, 16, pairingSecret.length), scert)) {
            throw new IllegalStateException("assinatura do servidor não confere");
        }

        String[][] algos = {{"sha256", "SHA-256", "32"}, {"sha1", "SHA-1", "20"}};
        for (String[] a : algos) {
            String p = a[0] + ".";
            int hashLen = Integer.parseInt(a[2]);
            byte[] aesKey = generateAesKey(a[1], saltPin(salt, pin));
            System.out.println(p + "hashLength=" + hashLen);
            System.out.println(p + "aesKey=" + bytesToHex(aesKey));
            System.out.println(p + "encryptedChallenge=" + bytesToHex(encryptAes(randomChallenge, aesKey)));
            // lado do servidor (o que o cliente espera receber): hash(randomChallenge || sig(serverCert) || serverSecret)
            byte[] serverResponse = hashData(a[1], concatBytes(concatBytes(randomChallenge, scert.getSignature()), serverSecret));
            System.out.println(p + "expectedServerResponse=" + bytesToHex(serverResponse));
            byte[] challengeResponse = encryptAes(concatBytes(serverResponse, serverChallenge), aesKey);
            System.out.println(p + "challengeResponse=" + bytesToHex(challengeResponse));
            // lado do cliente, exatamente como PairingManager.pair
            byte[] dec = decryptAes(challengeResponse, aesKey);
            byte[] gotResponse = Arrays.copyOfRange(dec, 0, hashLen);
            byte[] gotChallenge = Arrays.copyOfRange(dec, hashLen, hashLen + 16);
            if (!Arrays.equals(gotResponse, serverResponse) || !Arrays.equals(gotChallenge, serverChallenge)) {
                throw new IllegalStateException("decifragem do desafio não confere (" + a[1] + ")");
            }
            byte[] challengeRespHash = hashData(a[1], concatBytes(concatBytes(gotChallenge, ccert.getSignature()), clientSecret));
            System.out.println(p + "challengeResponseHash=" + bytesToHex(challengeRespHash));
            System.out.println(p + "encryptedChallengeResponseHash=" + bytesToHex(encryptAes(challengeRespHash, aesKey)));
        }
    }
}
