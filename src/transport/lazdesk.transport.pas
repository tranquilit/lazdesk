unit lazdesk.transport;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  SysUtils,
  lazdesk.core;

type
  /// Classification of the underlying message channel's protection/trust.
  TLdChannelSecurity = (csLocalMemory, csUnprotected, csTLS, csHostVerified);

  /// Reliable, ordered messages. Receive is nonblocking; Send may block on
  // an adapter's documented I/O timeout. lsOk = accepted, not delivered.
  ILdTransport = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1C}']
    /// Submit a complete ordered message; lsOk means accepted, not necessarily delivered.
    function Send(const Data: RawByteString): TLdStatus;
    /// Retrieve one message without waiting for network data; lsAgain indicates no available
    // message.
    function Receive(out Data: RawByteString): TLdStatus;
    /// Report whether the logical channel or connection remains usable.
    function Connected: Boolean;
    /// Return the channel's actual transport security classification.
    function Security: TLdChannelSecurity;
    /// Return the maximum accepted message size in bytes.
    function MaxMessage: Integer;
    /// Close this logical message transport.
    procedure Close;
  end;

  /// Nonblocking local queue revocation, when provided by a transport.
  ILdTransportAbort = interface
    ['{C37138EC-F1BF-4AFB-9D87-E0818CA4AD51}']
    procedure Abort;
  end;

  /// Owner-thread connection lifetime, including adapter-specific resources.
  ILdConnection = interface
    ['{5A736981-4A1A-49D7-92F9-BE3D0C21F33C}']
    /// Return the message transport associated with this connection.
    function Transport: ILdTransport;
    /// Report whether the logical channel or connection remains usable.
    function Connected: Boolean;
    /// Close the connection and release its adapter-specific resources.
    procedure Close;
  end;

  /// One-shot owner-thread rendezvous. lsAgain = pending; lsOk transfers the
  // connection exactly once. Cancel never closes a connection already taken.
  ILdConnectionAttempt = interface
    ['{6CA4A8E8-8B27-43A1-9CE2-A99D0B538A01}']
    /// Transfer a completed connection once; lsAgain indicates a pending attempt.
    function TakeConnection(out Value: ILdConnection): TLdStatus;
    /// Return the last connection-attempt failure diagnostic.
    function LastError: string;
    /// Cancel a pending attempt without closing a connection already transferred to the caller.
    procedure Cancel;
  end;

  /// Optional, local diagnostics. Never include application payloads.
  ILdTransportDiagnostics = interface
    ['{A2F41913-859A-42E8-AED4-0F45A4FD1051}']
    /// Return the locally recorded reason for disconnection.
    function DisconnectReason: string;
  end;

  /// Portable acceptor of established incoming message transports.
  ILdListener = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1D}']
    /// Retrieve an available incoming transport, or return a status without assuming a peer is
    // ready.
    function Accept(out Peer: ILdTransport): TLdStatus;
    /// Close the listener and release its pending connection resources.
    procedure Close;
  end;

  /// Share one budget across mailboxes in a host. Counts retained queued
  // payload bytes, not allocator overhead, encoder storage or in-flight I/O.
  TLdQueueBudgetStats = record
    Limit, Used, Peak: QWord;
  end;

  /// Shared synchronized accounting of retained bytes across participating components.
  ILdQueueBudget = interface
    ['{5A736981-4A1A-49D7-92F9-BE3D0C21F33D}']
    /// Attempt to reserve the specified byte count within the configured limit.
    function Reserve(Bytes: QWord): Boolean;
    /// Release a previously reserved byte count; callers must preserve accounting balance.
    procedure Release(Bytes: QWord);
    /// Return the current limit, usage and high-water mark.
    function Stats: TLdQueueBudgetStats;
  end;

  /// Shared bounded FIFO, safe for a producer callback and owner consumer.
  // Closing discards pending data: this is a fail-closed transport queue.
  ILdMailbox = interface
    ['{A2F41913-859A-42E8-AED4-0F45A4FD1052}']
    /// Enqueue a complete message, rejecting invalid or over-budget data.
    function Push(const Data: RawByteString): TLdStatus;
    /// Remove the next queued message and release its queue reservation.
    function Pop(out Data: RawByteString): TLdStatus;
    /// Report whether the mailbox is open for queued messages.
    function Open: Boolean;
    /// Close the mailbox and discard pending data.
    procedure Close;
    /// Close the mailbox while retaining a diagnostic reason.
    procedure CloseWithReason(const Reason: string);
    /// Return the locally recorded reason for disconnection.
    function DisconnectReason: string;
  end;

/// Abort local queues without joining an I/O worker.
procedure AbortTransport(const Transport: ILdTransport);
/// Wrap an established transport in an owning connection; other borrowed native resources remain
// external.
function OwnTransport(const Transport: ILdTransport): ILdConnection;
/// Create synchronized accounting with a positive byte limit.
function CreateQueueBudget(MaxBytes: QWord): ILdQueueBudget;
/// Create a bounded synchronized FIFO with optional shared-byte accounting.
function CreateMailbox(MaxItems: Integer = 16; MaxBytes: Integer = 16 * 1024 * 1024;
  const Budget: ILdQueueBudget = nil): ILdMailbox;
/// Return a transport diagnostic when available, otherwise the supplied fallback.
function TransportFailure(const T: ILdTransport; const Fallback: string): string;
/// Test whether the channel reports an accepted protected or local-memory classification.
function SecureChannel(const T: ILdTransport): Boolean;
/// Evaluate whether the transport meets the configured channel protection policy.
function ChannelAllowed(const T: ILdTransport; AllowUnprotected: Boolean): Boolean;

implementation

procedure AbortTransport(const Transport: ILdTransport);
var
  A: ILdTransportAbort;
begin
  if Supports(Transport, ILdTransportAbort, A) then
    A.Abort;
end;


type
  TLdConnection = class(TInterfacedObject, ILdConnection)
  private
    FTransport: ILdTransport;
  public
    constructor Create(const Value: ILdTransport);
    destructor Destroy; override;
    function Transport: ILdTransport;
    function Connected: Boolean;
    procedure Close;
  end;
  TLdQueueBudget = class(TInterfacedObject, ILdQueueBudget)
  private
    FLock: TRTLCriticalSection;
    FStats: TLdQueueBudgetStats;
  public
    constructor Create(MaxBytes: QWord);
    destructor Destroy; override;
    function Reserve(Bytes: QWord): Boolean;
    procedure Release(Bytes: QWord);
    function Stats: TLdQueueBudgetStats;
  end;
  TLdMailbox = class(TInterfacedObject, ILdMailbox)
  private
    FLock: TRTLCriticalSection;
    FItems: array of RawByteString;
    FRead, FCount, FBytes, FLimit: Integer;
    FClosed: Boolean;
    FReason: string;
    FBudget: ILdQueueBudget;
  public
    constructor Create(N, B: Integer; const Budget: ILdQueueBudget);
    destructor Destroy; override;
    function Push(const Data: RawByteString): TLdStatus;
    function Pop(out Data: RawByteString): TLdStatus;
    function Open: Boolean;
    procedure Close;
    procedure CloseWithReason(const Reason: string);
    function DisconnectReason: string;
  end;

constructor TLdConnection.Create(const Value: ILdTransport);
begin
  inherited Create;
  if Value = nil then
    raise ELazDesk.Create('Missing connection transport');
  FTransport := Value;
end;

destructor TLdConnection.Destroy;
begin
  try
    Close;
  finally
    inherited Destroy;
  end;
end;

function TLdConnection.Transport: ILdTransport;
begin
  Result := FTransport;
end;

function TLdConnection.Connected: Boolean;
begin
  Result := (FTransport <> nil) and FTransport.Connected;
end;

procedure TLdConnection.Close;
var
  T: ILdTransport;
begin
  T := FTransport;
  FTransport := nil;
  if T <> nil then
    T.Close;
end;

function OwnTransport(const Transport: ILdTransport): ILdConnection;
begin
  Result := TLdConnection.Create(Transport);
end;

constructor TLdQueueBudget.Create(MaxBytes: QWord);
begin
  inherited Create;
  InitCriticalSection(FLock);
  if MaxBytes = 0 then
    raise ELazDesk.Create('Queue budget must be positive');
  FStats.Limit := MaxBytes;
end;

destructor TLdQueueBudget.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TLdQueueBudget.Reserve(Bytes: QWord): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := Bytes <= FStats.Limit - FStats.Used;
    if Result then
    begin
      Inc(FStats.Used, Bytes);
      if FStats.Used > FStats.Peak then
        FStats.Peak := FStats.Used;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLdQueueBudget.Release(Bytes: QWord);
begin
  EnterCriticalSection(FLock);
  try
    if Bytes > FStats.Used then
      raise ELazDesk.Create('Queue budget accounting underflow');
    Dec(FStats.Used, Bytes);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdQueueBudget.Stats: TLdQueueBudgetStats;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStats;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function CreateQueueBudget(MaxBytes: QWord): ILdQueueBudget;
begin
  Result := TLdQueueBudget.Create(MaxBytes);
end;

constructor TLdMailbox.Create(N, B: Integer; const Budget: ILdQueueBudget);
begin
  inherited Create;
  InitCriticalSection(FLock);
  if (N < 1) or (N > 1024) or (B < 1) or (B > 128 * 1024 * 1024) then
    raise ELazDesk.Create('Mailbox bounds');
  SetLength(FItems, N);
  FLimit := B;
  FBudget := Budget;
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
    if (FBudget <> nil) and not FBudget.Reserve(Length(Data)) then
      Exit(lsFull);
    try
      FItems[I] := Data;
    // An adapter may pass a buffer that mORMot later masks in place.
      UniqueString(FItems[I]);
    except
      FItems[I] := '';
      if FBudget <> nil then
        FBudget.Release(Length(Data));
      raise;
    end;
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
    if FBudget <> nil then
      FBudget.Release(Length(Data));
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
    if FBudget <> nil then
      FBudget.Release(FBytes);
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

function CreateMailbox(MaxItems: Integer; MaxBytes: Integer; const Budget: ILdQueueBudget): ILdMailbox;
begin
  Result := TLdMailbox.Create(MaxItems, MaxBytes, Budget);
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
