unit lazdesk.security;

{$mode objfpc}
{$H+}
{$B-}

interface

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

implementation

uses
  SysUtils;

type
  TLdToken = class(TInterfacedObject, ILdAuthenticator)
  private
    FToken: RawByteString;
    FPermissions: TLdPermissions;
  public
    constructor Create(const Token: RawByteString; Permissions: TLdPermissions);
    destructor Destroy; override;
    function Authenticate(const Credential: RawByteString; out Permissions: TLdPermissions):
      Boolean;
  end;

  TLdGrant = class(TInterfacedObject, ILdAuthorization)
  private
    FAllowed: TLdPermissions;
  public
    constructor Create(P: TLdPermissions);
    function Grant(Requested: TLdPermissions): TLdPermissions;
  end;

constructor TLdToken.Create(const Token: RawByteString; Permissions: TLdPermissions);
begin
  inherited Create;
  if (Length(Token) < 32) or (Length(Token) > 256) then
    raise ELazDesk.Create('Token must be 32..256 bytes, randomly generated');
  FToken := Token;
  UniqueString(FToken);
  FPermissions := Permissions;
end;

destructor TLdToken.Destroy;
begin
  if FToken <> '' then
    FillChar(FToken[1], Length(FToken), 0);
  inherited Destroy;
end;

function TLdToken.Authenticate(const Credential: RawByteString; out Permissions: TLdPermissions):
  Boolean;
var
  I: Integer;
  A, B: Byte;
  Diff: Cardinal;
begin
  Permissions := [];
  if Length(Credential) > 256 then
    Exit(False);
  Diff := Length(Credential) xor Length(FToken);
  for I := 1 to 256 do
  begin
    A := 0;
    B := 0;
    if I <= Length(Credential) then
      A := Ord(Credential[I]);
    if I <= Length(FToken) then
      B := Ord(FToken[I]);
    Diff := Diff or (A xor B);
  end;
  Result := Diff = 0;
  if Result then
    Permissions := FPermissions;
end;

constructor TLdGrant.Create(P: TLdPermissions);
begin
  inherited Create;
  FAllowed := P;
end;

function TLdGrant.Grant(Requested: TLdPermissions): TLdPermissions;
begin
  Result := Requested * FAllowed;
end;

function CreateTokenAuthenticator(const Token: RawByteString; Permissions: TLdPermissions):
  ILdAuthenticator;
begin
  Result := TLdToken.Create(Token, Permissions);
end;

function CreateFixedAuthorization(Permissions: TLdPermissions): ILdAuthorization;
begin
  Result := TLdGrant.Create(Permissions);
end;

end.
