unit lazdesk.transport.buffered;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core,
  lazdesk.transport;

type
  /// Factory and all native I/O execute on the SAME worker. The stop mailbox
  // is a cancellation signal; the factory must check Open during rendezvous.
  ILdConnectionOpener = interface
    ['{D69D0193-0CBB-4BCE-956B-3C6011A641F1}']
    /// Establish an owned connection on the worker thread, observing the supplied stop mailbox.
    function Open(const Stop: ILdMailbox; out Connection: ILdConnection): TLdStatus;
  end;

  /// Optional connection-establishment state exposed by buffered connections.
  ILdPendingConnection = interface
    ['{D69D0193-0CBB-4BCE-956B-3C6011A641F2}']
    /// Report whether the underlying connection is still being established.
    function Pending: Boolean;
    /// Return the connection establishment or transport failure diagnostic.
    function LastError: string;
  end;

/// Optional I/O isolation for transports whose complete connection can be
// transferred to a different owner thread. Never use the original connection
// after wrapping. No session or desktop APIs run on this thread. Close drops
// all queued messages; a native send already in progress cannot be recalled.
// This adapter is experimental for native network integrations: validate the
// adapter's thread affinity, security and shutdown behaviour first.
function BufferConnection(const Connection: ILdConnection; MaxItems: Integer = 64;
  MaxBytes: Integer = 8 * 1024 * 1024; const Budget: ILdQueueBudget = nil): ILdConnection;

/// The returned connection is not Connected until the opener succeeds.
// Supports(Transport, ILdPendingConnection, ...) exposes handshake progress.
function StartBufferedConnection(const Opener: ILdConnectionOpener;
  MaxMessage: Integer; MaxItems: Integer = 64; MaxBytes: Integer = 8 * 1024 * 1024;
  const Budget: ILdQueueBudget = nil): ILdConnection;

/// Wrap an existing or opening connection as a one-shot SDK rendezvous.
// Do not use the connection independently after handing it to this attempt.
function OwnConnectionAttempt(const Connection: ILdConnection): ILdConnectionAttempt;

implementation

uses
  Classes,
  SysUtils,
  SyncObjs;

type
  TLdConnectionAttempt = class(TInterfacedObject, ILdConnectionAttempt)
  private
    FConnection: ILdConnection;
    FPending: ILdPendingConnection;
    FError: string;
  public
    constructor Create(const Connection: ILdConnection);
    destructor Destroy; override;
    function TakeConnection(out Value: ILdConnection): TLdStatus;
    function LastError: string;
    procedure Cancel;
  end;
  TLdIOWorker = class(TThread)
  private
    FConnection: ILdConnection;
    FOpener: ILdConnectionOpener;
    FBudget: ILdQueueBudget;
    FReady, FSecurity: LongInt;
    FIncoming, FOutgoing: ILdMailbox;
    FWake: TEvent;
    FMaxMessage: Integer;
    procedure Fail(const Reason: string);
  protected
    procedure Execute; override;
  public
    constructor Create(const Connection: ILdConnection; const Incoming, Outgoing: ILdMailbox;
      MaxMessage: Integer; const Budget: ILdQueueBudget;
      const Opener: ILdConnectionOpener = nil);
    function Ready: Boolean;
    function Security: TLdChannelSecurity;
    destructor Destroy; override;
    procedure RequestClose;
    procedure Wake;
  end;
  TLdBufferedTransport = class(TInterfacedObject, ILdTransport, ILdTransportDiagnostics, ILdPendingConnection, ILdTransportAbort)
  private
    FIncoming, FOutgoing: ILdMailbox;
    FWorker: TLdIOWorker;
    FMaxMessage: Integer;
  public
    constructor Create(const Connection: ILdConnection; MaxItems, MaxBytes: Integer;
      const Budget: ILdQueueBudget); overload;
    constructor Create(const Opener: ILdConnectionOpener; MaxMessage, MaxItems,
      MaxBytes: Integer; const Budget: ILdQueueBudget); overload;
    function Pending: Boolean;
    function LastError: string;
    destructor Destroy; override;
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    function DisconnectReason: string;
    procedure Abort;
    procedure Close;
  end;

constructor TLdConnectionAttempt.Create(const Connection: ILdConnection);
begin
  inherited Create;
  if Connection = nil then
    raise ELazDesk.Create('Missing connection');
  FConnection := Connection;
  Supports(Connection.Transport, ILdPendingConnection, FPending);
end;

destructor TLdConnectionAttempt.Destroy;
begin
  try
    Cancel;
  finally
    inherited Destroy;
  end;
end;

function TLdConnectionAttempt.TakeConnection(out Value: ILdConnection): TLdStatus;
begin
  Value := nil;
  if FConnection = nil then
    Exit(lsClosed);
  if FConnection.Connected then
  begin
    Value := FConnection;
    FConnection := nil;
    FPending := nil;
    Exit(lsOk);
  end;
  if (FPending <> nil) and FPending.Pending then
    Exit(lsAgain);
  FError := TransportFailure(FConnection.Transport, 'Connection did not open');
  Cancel;
  Result := lsFailed;
end;

function TLdConnectionAttempt.LastError: string;
begin
  Result := FError;
end;

procedure TLdConnectionAttempt.Cancel;
begin
  if FConnection = nil then
    Exit;
  if FError = '' then
    FError := 'Connection cancelled';
  try
    FConnection.Close;
  finally
    FConnection := nil;
    FPending := nil;
  end;
end;

function OwnConnectionAttempt(const Connection: ILdConnection): ILdConnectionAttempt;
begin
  Result := TLdConnectionAttempt.Create(Connection);
end;

constructor TLdIOWorker.Create(const Connection: ILdConnection;
  const Incoming, Outgoing: ILdMailbox; MaxMessage: Integer;
  const Budget: ILdQueueBudget; const Opener: ILdConnectionOpener);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FConnection := Connection;
  FOpener := Opener;
  FBudget := Budget;
  FIncoming := Incoming;
  FOutgoing := Outgoing;
  FMaxMessage := MaxMessage;
  FWake := TEvent.Create(nil, False, False, '');
end;

destructor TLdIOWorker.Destroy;
begin
  RequestClose;
  // The caller must not unload the native I/O implementation while it runs.
  // A transport violating its documented send deadline can delay destruction.
  inherited Destroy;
  FWake.Free;
end;

function TLdIOWorker.Ready: Boolean;
begin
  Result := InterlockedCompareExchange(FReady, 0, 0) <> 0;
end;

function TLdIOWorker.Security: TLdChannelSecurity;
begin
  Result := TLdChannelSecurity(InterlockedCompareExchange(FSecurity, 0, 0));
end;

procedure TLdIOWorker.Fail(const Reason: string);
begin
  FOutgoing.CloseWithReason(Reason);
  FIncoming.CloseWithReason(Reason);
end;

procedure TLdIOWorker.RequestClose;
begin
  Terminate;
  if FOutgoing <> nil then
    FOutgoing.Close;
  if FIncoming <> nil then
    FIncoming.Close;
  if FWake <> nil then
    FWake.SetEvent;
end;

procedure TLdIOWorker.Wake;
begin
  FWake.SetEvent;
end;

procedure TLdIOWorker.Execute;
var
  T: ILdTransport;
  Data, Pending: RawByteString;
  S: TLdStatus;
  I: Integer;
  Progress: Boolean;
  Reserved: QWord;
begin
  Reserved := 0;
  try
    try
      if FOpener <> nil then
      begin
        if Terminated or not FOutgoing.Open then
          Exit;
        S := FOpener.Open(FOutgoing, FConnection);
        FOpener := nil;
        if S <> lsOk then
        begin
          Fail('Connection: ' + StatusText(S));
          Exit;
        end;
      end;
      if (FConnection = nil) or not FConnection.Connected then
      begin
        Fail('Missing live connection');
        Exit;
      end;
      T := FConnection.Transport;
      if (T = nil) or (T.MaxMessage < FMaxMessage) then
      begin
        Fail('Invalid underlying transport');
        Exit;
      end;
      InterlockedExchange(FSecurity, Ord(T.Security));
      InterlockedExchange(FReady, 1);
      while not Terminated and FIncoming.Open and FOutgoing.Open do
      begin
        if not FConnection.Connected then
        begin
          Fail('Underlying connection closed');
          Break;
        end;
        Progress := False;
        // Bounded bursts ensure receiving control messages is not starved by sending.
        for I := 1 to 16 do
        begin
          if Terminated or not FIncoming.Open then
            Break;
          S := T.Receive(Data);
          if S = lsAgain then
            Break;
          if S <> lsOk then
          begin
            Fail('Receive: ' + StatusText(S));
            Break;
          end;
          if (Length(Data) > FMaxMessage) or (FIncoming.Push(Data) <> lsOk) then
          begin
            Fail('Buffered receive queue exhausted');
            Break;
          end;
          Data := '';
          Progress := True;
        end;
        if Terminated or not FOutgoing.Open then
          Break;
        if Pending = '' then
        begin
          FOutgoing.Pop(Pending);
          // Pop releases the queue reservation. Reserve the worker's retained
          // message before native I/O; fail closed if another peer took it.
          if (Pending <> '') and (FBudget <> nil) then
          begin
            if not FBudget.Reserve(Length(Pending)) then
            begin
              Fail('In-flight budget exhausted');
              Break;
            end;
            Reserved := Length(Pending);
          end;
        end;
        if (Pending <> '') and FOutgoing.Open and not Terminated then
        begin
          S := T.Send(Pending);
          case S of
            lsOk:
            begin
              Pending := '';
              if Reserved <> 0 then
              begin
                FBudget.Release(Reserved);
                Reserved := 0;
              end;
              Progress := True;
            end;
            lsAgain, lsFull: ;  // one in-flight message retained outside queue budget
          else
            Fail('Send: ' + StatusText(S));
          end;
        end;
        if not Progress then
          FWake.WaitFor(5);
      end;
    except
      on E: Exception do
        Fail('Buffered transport failed: ' + E.ClassName);
    end;
  finally
    FOutgoing.Close;
    FIncoming.Close;
    if Reserved <> 0 then
      FBudget.Release(Reserved);
    Pending := '';
    Data := '';
    T := nil;
    try
      if FConnection <> nil then
        FConnection.Close;
    except
    end;
    FConnection := nil;
    FOpener := nil;
  end;
end;

constructor TLdBufferedTransport.Create(const Connection: ILdConnection;
  MaxItems, MaxBytes: Integer; const Budget: ILdQueueBudget);
var
  T: ILdTransport;
begin
  inherited Create;
  if (Connection = nil) or not Connection.Connected then
    raise ELazDesk.Create('Missing live connection');
  T := Connection.Transport;
  if T = nil then
    raise ELazDesk.Create('Missing underlying transport');
  FMaxMessage := T.MaxMessage;
  if (FMaxMessage < 1) or (FMaxMessage > LDMaxPayload) then
    raise ELazDesk.Create('Invalid transport message bound');
  // The queued message limit is also the maximum logical Send size. Reject
  // permanently unsendable configuration rather than loop on lsFull forever.
  if MaxBytes < FMaxMessage then
    raise ELazDesk.Create('Queue smaller than transport maximum message');
  FIncoming := CreateMailbox(MaxItems, MaxBytes, Budget);
  FOutgoing := CreateMailbox(MaxItems, MaxBytes, Budget);
  FWorker := TLdIOWorker.Create(Connection, FIncoming, FOutgoing, FMaxMessage, Budget);
  // Legacy wrapper reports ready immediately, for callers transferring an
  // already connected transport. Deferred factory publishes readiness itself.
  InterlockedExchange(FWorker.FSecurity, Ord(T.Security));
  InterlockedExchange(FWorker.FReady, 1);
  FWorker.Start;
end;

constructor TLdBufferedTransport.Create(const Opener: ILdConnectionOpener;
  MaxMessage, MaxItems, MaxBytes: Integer; const Budget: ILdQueueBudget);
begin
  inherited Create;
  if (Opener = nil) or (MaxMessage < 1) or (MaxMessage > LDMaxPayload) or
    (MaxBytes < MaxMessage) then
      raise ELazDesk.Create('Invalid deferred transport options');
  FMaxMessage := MaxMessage;
  FIncoming := CreateMailbox(MaxItems, MaxBytes, Budget);
  FOutgoing := CreateMailbox(MaxItems, MaxBytes, Budget);
  FWorker := TLdIOWorker.Create(nil, FIncoming, FOutgoing, FMaxMessage, Budget, Opener);
  FWorker.Start;
end;

function TLdBufferedTransport.Pending: Boolean;
begin
  Result := (FWorker <> nil) and not FWorker.Ready and
  (FIncoming <> nil) and (FOutgoing <> nil) and FIncoming.Open and FOutgoing.Open;
  end;
function TLdBufferedTransport.LastError: string;
begin
  Result := DisconnectReason;
end;

destructor TLdBufferedTransport.Destroy;
begin
  Close;
  FreeAndNil(FWorker);
  inherited Destroy;
end;

function TLdBufferedTransport.Send(const Data: RawByteString): TLdStatus;
begin
  if not Connected then
    Exit(lsClosed);
  if (Length(Data) = 0) or (Length(Data) > FMaxMessage) then
    Exit(lsInvalid);
  Result := FOutgoing.Push(Data);
  if Result = lsOk then
    FWorker.Wake;
end;

function TLdBufferedTransport.Receive(out Data: RawByteString): TLdStatus;
begin
  Data := '';
  if not Connected then
    Exit(lsClosed);
  Result := FIncoming.Pop(Data);
end;

function TLdBufferedTransport.Connected: Boolean;
begin
  Result := (FWorker <> nil) and FWorker.Ready and (FIncoming <> nil) and
  (FOutgoing <> nil) and FIncoming.Open and FOutgoing.Open;
  end;
function TLdBufferedTransport.Security: TLdChannelSecurity;
begin
  if Connected then
    Result := FWorker.Security
  else
    Result := csUnprotected;
end;

function TLdBufferedTransport.MaxMessage: Integer;
begin
  Result := FMaxMessage;
end;

function TLdBufferedTransport.DisconnectReason: string;
begin
  Result := '';
  if FIncoming <> nil then
    Result := FIncoming.DisconnectReason;
  if (Result = '') and (FOutgoing <> nil) then
    Result := FOutgoing.DisconnectReason;
end;

procedure TLdBufferedTransport.Abort;
begin
  Close;
end;

procedure TLdBufferedTransport.Close;
begin
  if FOutgoing <> nil then
    FOutgoing.Close;
  if FIncoming <> nil then
    FIncoming.Close;
  if FWorker <> nil then
    FWorker.RequestClose;
end;

function BufferConnection(const Connection: ILdConnection; MaxItems, MaxBytes: Integer;
  const Budget: ILdQueueBudget): ILdConnection;
begin
  Result := OwnTransport(TLdBufferedTransport.Create(Connection, MaxItems, MaxBytes, Budget));
end;

function StartBufferedConnection(const Opener: ILdConnectionOpener; MaxMessage,
  MaxItems, MaxBytes: Integer; const Budget: ILdQueueBudget): ILdConnection;
begin
  Result := OwnTransport(TLdBufferedTransport.Create(Opener, MaxMessage, MaxItems, MaxBytes, Budget));
end;

end.
