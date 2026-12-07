unit lazdesk.clipboard.sync;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.clipboard,
  lazdesk.session;

type
  /// Direction of clipboard synchronization relative to the viewer.
  TLdClipboardDirection = (csToRemote, csFromRemote);

  /// Set of permitted synchronization directions.
  TLdClipboardDirections = set of TLdClipboardDirection;

  /// Counters describing clipboard synchronization activity and failures.
  TLdClipboardSyncStats = record
    Reads, Writes, Applied, Conflicts, Errors: QWord;
  end;

  /// State of the outstanding clipboard synchronization operation.
  TLdClipboardOperation = (coNone, coRead, coWrite);

  /// Owner-thread, opt-in text synchronization. This object exclusively owns
  // the client's clipboard request/reply API while attached. It borrows the
  // client (free the synchronizer before destroying the client).
  TLdClipboardSync = class
  private
    fClient: TLdRemoteClient;
    fLocal: ILdClipboard;
    fDirections: TLdClipboardDirections;
    fInterval: Cardinal;
    fNext: QWord;
    fOperation: TLdClipboardOperation;
    fLocalKnown, fRemoteKnown, fDirty, fRebaselineLocal: Boolean;
    fLocalValue, fRemoteValue, fSent, fReadBaseline: RawByteString;
    fEpoch: QWord;
    fStats: TLdClipboardSyncStats;
    function Sample: TLdStatus;
    procedure Rebaseline;
    function CanSend: Boolean;
    function CanReceive: Boolean;
  public
    /// Bind the local clipboard and configure the synchronization directions and polling interval.
    constructor Create(Client: TLdRemoteClient; const Local: ILdClipboard;
      Directions: TLdClipboardDirections; IntervalMs: Cardinal = 500);
    /// lsOk = progress; lsAgain = idle/busy; errors are nonfatal locally.
    // A disconnected session returns lsClosed. Never call manual clipboard
    // APIs concurrently with this state machine.
    function Step: TLdStatus;
    /// Return the synchronization counters.
    property Stats: TLdClipboardSyncStats read fStats;
    /// Current clipboard operation state (none, read or write).
    property Pending: TLdClipboardOperation read fOperation;
  end;

implementation
uses
  SysUtils;

constructor TLdClipboardSync.Create(Client: TLdRemoteClient;
  const Local: ILdClipboard; Directions: TLdClipboardDirections; IntervalMs: Cardinal);
begin
  inherited Create;
  if (Client = nil) or (Local = nil) or (Directions = []) or
     (IntervalMs < 250) or (IntervalMs > 60000) then
    raise ELazDesk.Create('Invalid clipboard sync configuration');
  fClient := Client;
  fLocal := Local;
  fDirections := Directions;
  fInterval := IntervalMs;
  fEpoch := Client.DesktopEpoch;
end;

function TLdClipboardSync.CanSend: Boolean;
begin
  Result := (csToRemote in fDirections) and (lpClipboardWrite in fClient.Permissions);
end;

function TLdClipboardSync.CanReceive: Boolean;
begin
  Result := (csFromRemote in fDirections) and (lpClipboardRead in fClient.Permissions);
end;

procedure TLdClipboardSync.Rebaseline;
begin
  fLocalKnown := False;
  fRemoteKnown := False;
  fDirty := False;
  fRebaselineLocal := False;
  fLocalValue := '';
  fRemoteValue := '';
  fReadBaseline := '';
  fSent := '';
end;

function TLdClipboardSync.Sample: TLdStatus;
var
  Value: RawByteString;
begin
  try
    fLocal.Pump;
    Result := fLocal.ReadText(Value);
  except
    Result := lsFailed;
  end;
  if Result <> lsOk then
    Exit;
  if not ValidText(Value) then
    Exit(lsInvalid);
  if fLocalKnown and not fRebaselineLocal and (Value <> fLocalValue) then
    fDirty := CanSend and (Value <> '');
  fLocalValue := Value;
  fLocalKnown := True;
  fRebaselineLocal := False;
end;

function TLdClipboardSync.Step: TLdStatus;
var
  Value: RawByteString;
  NowMs: QWord;
  S, LocalStatus: TLdStatus;
  Changed, Paused: Boolean;
  Op: TLdClipboardOperation;
begin
  if fClient.State = ssClosed then
    Exit(lsClosed);
  if fClient.State <> ssActive then
    Exit(lsAgain);
  NowMs := GetTickCount64;
  Paused := fClient.DesktopPaused or (fEpoch <> fClient.DesktopEpoch);
  if Paused then
  begin
    Rebaseline;
    fEpoch := fClient.DesktopEpoch;
  end;
  if fOperation <> coNone then
  begin
    if not fClient.ClipboardReply(S, Value) then
      Exit(lsAgain);
    Op := fOperation;
    fOperation := coNone;
    fNext := NowMs + fInterval;
    if Paused or not fLocalKnown then
      Exit(lsAgain);
    if S <> lsOk then
    begin
      if Op = coWrite then
        fDirty := True;  // retry the latest local value, never the old buffer
      fSent := '';
      if not (S in [lsAgain, lsFull]) then
        Inc(fStats.Errors);
      Exit(S);
    end;
    if Op = coWrite then
    begin
      fRemoteValue := fSent;
      fRemoteKnown := True;
      fDirty := False;
      fSent := '';
      Inc(fStats.Writes);
      // A newer local change during the transaction will be sampled next.
      Exit(lsOk);
    end;
    Inc(fStats.Reads);
    LocalStatus := Sample;
    if LocalStatus <> lsOk then
    begin
      if not (LocalStatus in [lsAgain, lsFull, lsUnsupported]) then
        Inc(fStats.Errors);
      Exit(LocalStatus);
    end;
    Changed := fRemoteKnown and (Value <> fRemoteValue);
    // Initial snapshots establish a baseline: enabling sync must not
    // overwrite either clipboard. Empty/non-text values are not copied.
    if Changed and (Value <> '') and CanReceive and (Value <> fLocalValue) then
    begin
      if fDirty or (fLocalValue <> fReadBaseline) then
        Inc(fStats.Conflicts)  // local edit wins over a concurrent remote read
      else
      begin
        try
          S := fLocal.WriteText(Value);
        except
          S := lsFailed;
        end;
        if S <> lsOk then
        begin
          if not (S in [lsAgain, lsFull]) then
            Inc(fStats.Errors);
          Exit(S);  // keep previous remote baseline, retry on next read
        end;
        Inc(fStats.Applied);
        fLocalValue := Value;
        fDirty := False;
        // Some clipboard backends normalize line endings. Read back once
        // without reporting the local write as a new outgoing change.
        fRebaselineLocal := True;
        Sample;
      end;
    end;
    fRemoteValue := Value;
    fRemoteKnown := True;
    Exit(lsOk);
  end;
  if Paused or (NowMs < fNext) or not (CanSend or CanReceive) then
    Exit(lsAgain);
  fNext := NowMs + fInterval;
  S := Sample;
  if S <> lsOk then
  begin
    if not (S in [lsAgain, lsFull, lsUnsupported]) then
      Inc(fStats.Errors);
    Exit(S);
  end;
  if fDirty and CanSend and (fLocalValue <> '') then
  begin
    if fRemoteKnown and (fLocalValue = fRemoteValue) then
      fDirty := False
    else
    begin
      S := fClient.RequestClipboardWrite(fLocalValue);
      if S = lsOk then
      begin
        fOperation := coWrite;
        fSent := fLocalValue;
      end;
      Exit(S);
    end;
  end;
  if CanReceive then
  begin
    S := fClient.RequestClipboardRead;
    if S = lsOk then
    begin
      fOperation := coRead;
      fReadBaseline := fLocalValue;
    end;
    Exit(S);
  end;
  Result := lsAgain;
end;

end.
