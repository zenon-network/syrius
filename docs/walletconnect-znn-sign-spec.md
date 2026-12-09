# Zenon Signed Message Specification (`znn_sign` / In-App Message Signing)

Status: **Active in Syrius v0.3.0+** (Breaking change from Syrius v0.2.5)

## Motivation

In Syrius `v0.2.5`, WalletConnect `znn_sign` signed `message.codeUnits` directly with Ed25519. Because Zenon account blocks are signed directly over their raw 32-byte `Hash` (`KeyPair.signTx`), an attacker could craft a 32-byte message representing an account-block hash and obtain a valid transaction signature via `znn_sign`.

Starting in Syrius `v0.3.0`, both WalletConnect `znn_sign` (`NoMService.encodeSignedMessagePayload`) and in-app message signing (`SettingsSecurityBloc`) apply EIP-191-style **domain separation** before signing with Ed25519.

## Wire Format

Given a UTF-8 string `message`:

1. Encode `message` as UTF-8 bytes: `msg_bytes = utf8(message)`.
2. Let `len_ascii` be the base-10 ASCII decimal representation of `len(msg_bytes)` (byte length, **not** UTF-16 code-unit length).
3. Construct the signed payload bytes:

```text
payload = 0x19 || "Zenon Signed Message:\n" || len_ascii || "\n" || msg_bytes
```

4. Sign `payload` with the account's Ed25519 private key (RFC 8032 / SHA-512), returning `signature` (hex-encoded 64-byte Ed25519 signature) and `publicKey` (hex-encoded 32-byte Ed25519 public key).

### Formal Properties (Proved in `test/bend/wallet_connect/LAWS.bend`)

- **Injectivity**: `encode(m1) == encode(m2) => m1 == m2`.
- **Prefix presence**: Every encoded payload starts with `0x19 "Zenon Signed Message:\n"`.
- **Disjointness from raw hashes**: No encoded payload can collide with any raw 32-byte Zenon account-block hash lacking the 23-byte prefix (minimum encoded length is 25 bytes for an empty message, and every encoded message is strictly prefixed with `0x19`).

## Golden Test Vectors

Using `KeyStore.fromMnemonic("abandon abandon ... about").getKeyPair(0)`:
- Public key: `0676964bd73881f251782a9c40cda2e6063381fdc06e11c083ffae0170821379`
- Address: `z1qpvmy2md6as6p5au5pylsnrp66egw5gfx6dllm`

| Message | UTF-8 Byte Length | Encoded Payload (hex) |
| --- | ---: | --- |
| `"Hello Zenon"` | `11` | `195a656e6f6e205369676e6564204d6573736167653a0a31310a48656c6c6f205a656e6f6e` |
| `"é"` (U+00E9) | `2` | `195a656e6f6e205369676e6564204d6573736167653a0a320ac3a9` |

## Reference Verification Helpers

### Dart (`znn_sdk_dart`)

```dart
import 'dart:convert';
import 'dart:typed_data';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

const String kZenonSignedMessagePrefix = '\x19Zenon Signed Message:\n';

Uint8List encodeZenonSignedMessage(String message) {
  final List<int> messageBytes = utf8.encode(message);
  final List<int> prefixBytes = utf8.encode(
    '$kZenonSignedMessagePrefix${messageBytes.length}\n',
  );
  return Uint8List.fromList(<int>[...prefixBytes, ...messageBytes]);
}

Future<bool> verifyZenonSignedMessage({
  required String message,
  required List<int> signature,
  required List<int> publicKey,
}) {
  return Crypto.verify(
    Uint8List.fromList(signature),
    encodeZenonSignedMessage(message),
    Uint8List.fromList(publicKey),
  );
}
```

### TypeScript / JavaScript

```ts
const encoder = new TextEncoder();

export function encodeZenonSignedMessage(message: string): Uint8Array {
  const msgBytes = encoder.encode(message);
  const prefixBytes = encoder.encode(
    `\x19Zenon Signed Message:\n${msgBytes.length}\n`,
  );
  const out = new Uint8Array(prefixBytes.length + msgBytes.length);
  out.set(prefixBytes, 0);
  out.set(msgBytes, prefixBytes.length);
  return out;
}
```

### Go

```go
func EncodeZenonSignedMessage(message string) []byte {
    msgBytes := []byte(message)
    prefix := fmt.Sprintf("\x19Zenon Signed Message:\n%d\n", len(msgBytes))
    out := make([]byte, 0, len(prefix)+len(msgBytes))
    out = append(out, prefix...)
    out = append(out, msgBytes...)
    return out
}
```

## Breaking-Change Migration Guide for dApps & SDKs

1. **Verifiers (dApps, bridges, backends, ZVM tooling)**: Update signature verification to verify against `encodeZenonSignedMessage(message)` first. During transition windows where legacy `v0.2.5` wallets may still connect, verifiers may optionally fall back to raw `utf8(message)` / `codeUnits` only when legacy compatibility is explicitly required (as Syrius's own in-app verifier does in `SettingsSecurityBloc`).
2. **WalletConnect `znn_sign` request parameters**: Syrius `v0.3.0` accepts either a plain string `params = "message"` or an object `params = { "message": "...", "fromAddress": "z1..." }`, where `fromAddress` must belong to the accounts explicitly approved for that WalletConnect session.
3. **Ecosystem SDK follow-up**: Upstream `znn_sdk_dart`, `znn-ts-sdk`, and `go-zenon` should expose matching `signMessage` / `verifyMessage` helpers implementing this exact encoding.
