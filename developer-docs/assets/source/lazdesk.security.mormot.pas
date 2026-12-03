unit lazdesk.security.mormot;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.security;

// Authenticated storage blocks using mORMot2 AES-256-GCM.
// Key is raw 32-byte key, not a password. Use a fresh key per recording.
function CreateAesGcmProtector(const Key: RawByteString): ILdProtector;
function RandomToken: RawByteString;

implementation

uses
  SysUtils,
  lazdesk.core,
  mormot.core.base,
  mormot.crypt.core;

type
  TLdAesGcm = class(TInterfacedObject, ILdProtector)
  private
    FKey: array[0..31] of Byte;
  public
    constructor Create(const Key: RawByteString);
    destructor Destroy; override;
    function Seal(const Plain, Context: RawByteString; out ProtectedData: RawByteString): TLdStatus;
    function Open(const ProtectedData, Context: RawByteString; out Plain: RawByteString): TLdStatus;
  end;

constructor TLdAesGcm.Create(const Key: RawByteString);
begin
  inherited Create;
  if Length(Key) <> 32 then
    raise ELazDesk.Create('Expected raw AES-256 key');
  Move(Key[1], FKey, 32);
end;

destructor TLdAesGcm.Destroy;
begin
  FillChar(FKey, SizeOf(FKey), 0);
  inherited Destroy;
end;

function TLdAesGcm.Seal(const Plain, Context: RawByteString; out ProtectedData: RawByteString):
  TLdStatus;
var
  A: TAesGcm;
begin
  ProtectedData := '';
  if (Plain = '') or (Length(Plain) > 128 * 1024 * 1024 + 64) then
    Exit(lsInvalid);
  A := TAesGcm.Create(FKey, 256);
  try
    ProtectedData := A.MacAndCrypt(Plain, True, True, Context);
  finally
    A.Free;
  end;
  if ProtectedData = '' then
    Exit(lsFailed);
  Result := lsOk;
end;

function TLdAesGcm.Open(const ProtectedData, Context: RawByteString;
  out Plain: RawByteString): TLdStatus;
var
  A: TAesGcm;
begin
  Plain := '';
  if (Length(ProtectedData) < 48) or (Length(ProtectedData) > 128 * 1024 * 1024 + 128) or
    (Length(ProtectedData) mod 16 <> 0) then
    Exit(lsInvalid);
  A := TAesGcm.Create(FKey, 256);
  try
    Plain := A.MacAndCrypt(ProtectedData, False, True, Context);
  finally
    A.Free;
  end;
  if Plain = '' then
    Exit(lsDenied);
  Result := lsOk;
end;

function CreateAesGcmProtector(const Key: RawByteString): ILdProtector;
begin
  Result := TLdAesGcm.Create(Key);
end;

function RandomToken: RawByteString;
begin
  Result := RawByteString(TSystemPrng.Main.FillRandomHex(32));
end;

end.
