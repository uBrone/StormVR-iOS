# Chaves SÓ DE TESTE

Estes certificados e chaves RSA-2048 foram gerados (Python `cryptography`, em 2026-12-04) **exclusivamente** para:

- os vetores dourados do pareamento (`../pairing_vectors.json`), conferidos no CI pelo `PairingHarness.java`;
- o servidor Apollo **simulado** dos testes automatizados (`Tests/Unit/MockApolloServer.swift`).

Não pertencem a nenhum PC, servidor Apollo/Sunshine ou celular real, não são usados pelo app e não protegem nada.
O app gera a identidade real do cliente no próprio aparelho e a guarda só no Keychain.

| Arquivo | Papel |
|---|---|
| `client.crt.pem` / `client.key.der` | cliente de teste (CN "NVIDIA GameStream Client") |
| `server.crt.pem` / `server.key.der` | servidor de teste |
| `server2.crt.pem` / `server2.key.der` | servidor "reinstalado" (teste de certificado inesperado) |
