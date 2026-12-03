unit lazdesk.transport;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  SysUtils,
  lazdesk.core;

type
  TLdChannelSecurity = (csLocalMemory, csUnprotected, csTLS, csHostVerified);
  // Reliable, ordered messages. Receive is nonblocking; Send may block on
  // an adapter's documented I/O timeout. lsOk = accepted, not delivered.
  ILdTransport = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1C}']
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Close;
  end;

  // Optional, local diagnostics. Never include application payloads.
  ILdTransportDiagnostics = interface
    ['{A2F41913-859A-42E8-AED4-0F45A4FD1051}']
    function DisconnectReason: string;
  end;

  ILdListener = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1D}']
    function Accept(out Peer: ILdTransport): TLdStatus;
    procedure Close;
  end;
  // Shared bounded FIFO, safe for a producer callback and owner consumer.
  // Closing discards pending data: this is a fail-closed transport queue.
  ILdMailbox = interface
    ['{A2F41913-859A-42E8-AED4-0F45A4FD1052}']
    function Push(const Data: RawByteString): TLdStatus;
    function Pop(out Data: RawByteString): TLdStatus;
    function Open: Boolean;
    procedure Close;
    procedure CloseWithReason(const Reason: string);
    function DisconnectReason: string;
  end;

function CreateMailbox(MaxItems: Integer = 16; MaxBytes: Integer = 16 * 1024 * 1024): ILdMailbox;
function TransportFailure(const T: ILdTransport; const Fallback: string): string;
function SecureChannel(const T: ILdTransport): Boolean;
function ChannelAllowed(const T: ILdTransport; AllowUnprotected: Boolean): Boolean;

implementation

type
  TLdMailbox = class(TInterfacedObject, ILdMailbox)
  private
    FLock: TRTLCriticalSection;
    FItems: array of RawByteString;
    FRead, FCount, FBytes, FLimit: Integer;
    FClosed: Boolean;
    FReason: string;
  public
    constructor Create(N, B: Integer);
    destructor Destroy; override;
    function Push(const Data: RawByteString): TLdStatus;
    function Pop(out Data: RawByteString): TLdStatus;
    function Open: Boolean;
    procedure Close;
    procedure CloseWithReason(const Reason: string);
    function DisconnectReason: string;
  end;

constructor TLdMailbox.Create(N, B: Integer);
begin
  inherited Create;
  InitCriticalSection(FLock);
  if (N < 1) or (N > 1024) or (B < 1) or (B > 128 * 1024 * 1024) then
    raise ELazDesk.Create('Mailbox bounds');
  SetLength(FItems, N);
  FLimit := B;
end;

destructor TLdMailbox.Destroy;
begin
  Close;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TLdMailbox.Push(const Data: RawByteString): TLdStatus;
var
  I: Integer;
begin
  if (Length(Data) = 0) or (Length(Data) > LDMaxPayload) then
    Exit(lsInvalid);
  EnterCriticalSection(FLock);
  try
    if FClosed then
      Exit(lsClosed);
    if (FCount = Length(FItems)) or (Length(Data) > FLimit - FBytes) then
      Exit(lsFull);
    I := (FRead + FCount) mod Length(FItems);
    FItems[I] := Data;
    // An adapter may pass a buffer that mORMot later masks in place.
    UniqueString(FItems[I]);
    Inc(FCount);
    Inc(FBytes, Length(Data));
    Result := lsOk;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdMailbox.Pop(out Data: RawByteString): TLdStatus;
begin
  Data := '';
  EnterCriticalSection(FLock);
  try
    if FClosed then
      Exit(lsClosed);
    if FCount = 0 then
      Exit(lsAgain);
    Data := FItems[FRead];
    FItems[FRead] := '';
    Dec(FBytes, Length(Data));
    FRead := (FRead + 1) mod Length(FItems);
    Dec(FCount);
    Result := lsOk;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdMailbox.Open: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := not FClosed;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLdMailbox.Close;
begin
  CloseWithReason('');
end;

procedure TLdMailbox.CloseWithReason(const Reason: string);
var
  I: Integer;
begin
  EnterCriticalSection(FLock);
  try
    if FClosed then
      Exit;
    FReason := Reason;
    FClosed := True;
    for I := 0 to High(FItems) do
      FItems[I] := '';
    FCount := 0;
    FBytes := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdMailbox.DisconnectReason: string;
begin
  EnterCriticalSection(FLock);
  try
    Result := FReason;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function CreateMailbox(MaxItems: Integer; MaxBytes: Integer): ILdMailbox;
begin
  Result := TLdMailbox.Create(MaxItems, MaxBytes);
end;

function TransportFailure(const T: ILdTransport; const Fallback: string): string;
var
  D: ILdTransportDiagnostics;
  Reason: string;
begin
  Result := Fallback;
  if (T <> nil) and Supports(T, ILdTransportDiagnostics, D) then
  begin
    Reason := D.DisconnectReason;
    if Reason <> '' then
      Result := Result + ': ' + Reason;
  end;
end;

function SecureChannel(const T: ILdTransport): Boolean;
begin
  Result := (T <> nil) and (T.Security in [csLocalMemory, csTLS, csHostVerified]);
end;

function ChannelAllowed(const T: ILdTransport; AllowUnprotected: Boolean): Boolean;
begin
  Result := SecureChannel(T) or (AllowUnprotected and (T <> nil) and (T.Security = csUnprotected));
end;

end.
