# Authentication, authorization and protection contracts

`lazdesk.security`

| API | Contract |
|---|---|
| `ILdAuthenticator.Authenticate(Credential,out Permissions)` | True with granted rights; False with no rights |
| `ILdAuthorization.Grant(Requested)` | Return subset allowed by host; evaluated per session |
| `CreateTokenAuthenticator(Token,Permissions)` | Fixed credential, 32–256 bytes; invalid length raises `ELazDesk` |
| `CreateFixedAuthorization(Permissions)` | Intersection with allowed rights |
| `ILdProtector.Seal(Plain,Context,out ProtectedData)` | Protect payload with authenticated context; status |
| `ILdProtector.Open(ProtectedData,Context,out Plain)` | Validate and decrypt; status; reject on failure |

```pascal
Rights := [lpView];
Auth := CreateTokenAuthenticator(Token, Rights);
Policy := CreateFixedAuthorization(Rights);
```

**Security:** generate token using CSPRNG, not a fixed tutorial password. Token auth does not negotiate encryption. `Grant` must never expand authentication rights; session intersects results. Revoke active sessions through server when host policy changes. Do not log tokens or sensitive payloads. Storage protection does not secure transport.

## Layered authentication and permission example

A transport can be encrypted and authenticated before the LazDesk session receives Hello. `CreateTokenAuthenticator` checks a separate application credential (32–256 bytes). `CreateFixedAuthorization` intersects with allowed permissions; actual adapters and requested rights further constrain the session. `lpView` is necessary for a desktop session. To enable later control, request keyboard/mouse capability on the client but leave `StartControl=False`; actual control also depends on fresh frame ACKs and the server's control policy.

Use `RandomToken` from `lazdesk.security.mormot` after local consent. Create a new share-specific token; do not reuse the relay/tunnel secrets. OpenDirect optional `SignCert`/`VerifyCert` pins endpoint identities, not LazDesk permissions. See [certificate authentication](../guides/tunnel-certificates.md). Avoid broad guard or cleartext overrides in production. A `TLdShareOptions` region is not a control sandbox.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.security.pas) · interface ends before line 56.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  Classes,
  lazdesk.core;

type
  /// Application credential verifier returning the maximum permissions for a credential.
  ILdAuthenticator = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A20}']
    /// Verify a credential and return its permitted operations on success.
    function Authenticate(const Credential:
      RawByteString; out Permissions: TLdPermissions): Boolean;
  end;

  /// Host grants are evaluated per session; caller can revoke immediately.
  ILdAuthorization = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A21}']
    /// Evaluate the requested permissions against the host policy and return the allowed grants.
    function Grant(Requested: TLdPermissions):
      TLdPermissions;
  end;

  /// Digest must hash the exact stream bytes (SHA-256, 32 binary bytes).
  // An authenticated cache binds all offsets to that digest; no timestamp
  // or pathname-based trust. The input file must remain immutable.
  ILdRecordingDigest = interface
    ['{E57F0CDC-029A-4E1A-A947-C87F820B3161}']
    /// Hash the exact input stream for authenticated recording-index binding.
    function HashStream(Stream: TStream; out Digest: RawByteString): TLdStatus;
  end;

  /// Pluggable authenticated protection for binary data bound to a supplied context.
  ILdProtector = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A22}']
    /// Protect plaintext using Context as associated data.
    function Seal(const Plain, Context: RawByteString;
      out ProtectedData: RawByteString): TLdStatus;
    /// Authenticate and recover protected data for the same Context.
    function Open(const ProtectedData, Context: RawByteString; out Plain: RawByteString): TLdStatus;
  end;

/// Create a fixed, reusable token verifier; token length must be 32..256 bytes.
function CreateTokenAuthenticator(const Token: RawByteString; Permissions: TLdPermissions):
  ILdAuthenticator;

/// Create a policy which intersects requests with a fixed set of grants.
function CreateFixedAuthorization(Permissions: TLdPermissions): ILdAuthorization;
```

<!-- END GENERATED API -->
