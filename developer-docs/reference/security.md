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

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.security.pas) · interface ends before line 37.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core;

type
  ILdAuthenticator = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A20}']
    function Authenticate(const Credential:
      RawByteString; out Permissions: TLdPermissions): Boolean;
  end;
  // Host grants are evaluated per session; caller can revoke immediately.
  ILdAuthorization = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A21}']
    function Grant(Requested: TLdPermissions):
      TLdPermissions;
  end;

  ILdProtector = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A22}']
    function Seal(const Plain, Context: RawByteString;
      out ProtectedData: RawByteString): TLdStatus;
    function Open(const ProtectedData, Context: RawByteString; out Plain: RawByteString): TLdStatus;
  end;

function CreateTokenAuthenticator(const Token: RawByteString; Permissions: TLdPermissions):
  ILdAuthenticator;

function CreateFixedAuthorization(Permissions: TLdPermissions): ILdAuthorization;
```

<!-- END GENERATED API -->
