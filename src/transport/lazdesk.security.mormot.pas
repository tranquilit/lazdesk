unit lazdesk.security.mormot;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.security;

/// Authenticated storage blocks using mORMot2 AES-256-GCM.
// Key is raw 32-byte key, not a password. Use a fresh key per recording.
function CreateAesGcmProtector(const Key: RawByteString): ILdProtector;
/// Generate a random application authentication token with mORMot2's cryptographic generator.
function RandomToken: RawByteString;
/// Create a SHA-256 stream digest adapter for authenticated recording indexes.
function CreateRecordingSha256: ILdRecordingDigest;

implementation

uses
  SysUtils,
  Classes,
  lazdesk.core,
  mormot.core.base,
  mormot.crypt.core;

type
  TLdSha256Stream = class(TInterfacedObject, ILdRecordingDigest)
  public
    function HashStream(Stream: TStream; out Digest: RawByteString): TLdStatus;
  end;
  TLdAesGcm = class(TInterfacedObject, ILdProtector)
  private
    FKey: array[0..31] of Byte;
  public
    constructor Create(const Key: RawByteString);
    destructor Destroy; override;
    function Seal(const Plain, Context: RawByteString; out ProtectedData: RawByteString): TLdStatus;
    function Open(const ProtectedData, Context: RawByteString; out Plain: RawByteString): TLdStatus;
  end;

function TLdSha256Stream.HashStream(Stream: TStream; out Digest: RawByteString): TLdStatus;
var
  H: TSha256;
  D: TSha256Digest;
  B: array[0..65535] of Byte;
  N: Integer;
begin
  Digest := '';
  if Stream = nil then
    Exit(lsInvalid);
  H.Init;
  try
    repeat
      N := Stream.Read(B, SizeOf(B));
      if N < 0 then
        Exit(lsFailed);
      if N <> 0 then
        H.Update(@B[0], N);
    until N = 0;
    H.Final(D);
    SetLength(Digest, SizeOf(D));
    Move(D, Digest[1], SizeOf(D));
    Result := lsOk;
  except
    Result := lsFailed;
  end;
end;

function CreateRecordingSha256: ILdRecordingDigest;
begin
  Result := TLdSha256Stream.Create;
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
