# AES-GCM storage protection and random tokens

`lazdesk.security.mormot`

`CreateAesGcmProtector(Key)` requires exactly 32 **raw bytes**, not hex or a password; wrong length raises `ELazDesk`. `Seal` rejects empty/oversize plaintext (`lsInvalid`), returns `lsFailed` if encryption returns empty. `Open` checks ciphertext bounds/alignment; invalid structure is `lsInvalid`, authentication failure `lsDenied`. Both return `lsOk` with nonempty output on success; cryptographic dependency exceptions may propagate. Same Context is required when opening.

`RandomToken` returns 64 hex characters from 32 random bytes via mORMot2 system PRNG.

```pascal
Token := RandomToken;
Protector := CreateAesGcmProtector(Key32);
Require(Protector.Seal('data', Context, Ciphertext), 'seal');
Require(Protector.Open(Ciphertext, Context, Plain), 'open');
```

**Security:** use random keys and a unique 16-byte context per LDREC recording. No password derivation, key store or recovery is implemented here. See [recording](recording.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.security.mormot.pas) · interface ends before line 20.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.security;

/// Authenticated storage blocks using mORMot2 AES-256-GCM.
// Key is raw 32-byte key, not a password. Use a fresh key per recording.
function CreateAesGcmProtector(const Key: RawByteString): ILdProtector;
/// Generate a random application authentication token with mORMot2's cryptographic generator.
function RandomToken: RawByteString;
/// Create a SHA-256 stream digest adapter for authenticated recording indexes.
function CreateRecordingSha256: ILdRecordingDigest;
```

<!-- END GENERATED API -->
