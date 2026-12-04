unit lazdesk.recording.session;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.codec,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.processing,
  lazdesk.recording;

type
  // Observer, called only on the session owner thread. A separate encoder
  // is required (never reuse the network encoder while it owns a worker).
  // Peer=0 is the local viewer; positive IDs are server-local connection IDs.
  // LDREC002 attribution is a marker immediately before the input/receipt.
  ILdSessionRecorder = interface
    ['{F77F7CA8-0C82-43F8-8304-BC0C1AB441F2}']
    procedure Frame(const Value: TLdFrame; const Layout: TLdDisplayLayout; Epoch: QWord);
    procedure Cursor(const Value: TLdCursor);
    procedure Input(Peer: QWord; const Value: TLdInputEvent; Status: TLdStatus);
    procedure Receipt(Peer: QWord; const Value: TLdTextReceipt);
    procedure Notice(Peer: QWord; const Value: RawByteString);
    function LastStatus: TLdStatus;
    function Finish: TLdStatus;
  end;

function CreateSessionRecorder(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks = [];
  Differential: Boolean = True): ILdSessionRecorder;

// FIFO worker with bounded snapshot memory. Overflow latches lsFull and
// leaves an incomplete file; no event is silently discarded in a valid file.
// Writer/encoder must permit exclusive ownership on a worker thread.
function CreateAsyncSessionRecorder(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks = [];
  Differential: Boolean = True; MaxJobs: Integer = 256;
  MaxBytes: Int64 = 128 * 1024 * 1024): ILdSessionRecorder;

type
  TLdRecorderQueueStats = record
    PendingJobs, PeakJobs: Integer;
    PendingBytes, PeakBytes: Int64;
    ProcessedJobs: QWord;
  end;
  ILdRecorderQueue = interface
    ['{E3F10681-0AA4-4823-A5DE-DA562740DAB7}']
    function QueueStats: TLdRecorderQueueStats;
  end;

implementation

uses
  SysUtils,
  Classes,
  SyncObjs,
  lazdesk.serialization,
  lazdesk.delta;

type
  TLdSessionRecorder = class(TInterfacedObject, ILdSessionRecorder)
  private
    fWriter: ILdSessionRecordingWriter;
    fEncoder: ILdEncoder;
    fDetector: ILdDamageDetector;
    fTracks: TLdRecordTracks;
    fStatus: TLdStatus;
    fFinished, fTimed: Boolean;
    fStamp: QWord;
    fPrevious: TLdFrame;
    fLayout, fCursor: RawByteString;
    fEpoch, fSourceEpoch, fLastFull: QWord;
    function StampMs: QWord;
    function Write(const Event: TLdRecordEvent): Boolean;
    function Marker(Peer, Stamp: QWord; const Value: RawByteString): Boolean;
  public
    constructor Create(const Writer: ILdSessionRecordingWriter;
      const Encoder: ILdEncoder; Tracks: TLdRecordTracks; Differential: Boolean);
    procedure Frame(const Value: TLdFrame; const Layout: TLdDisplayLayout; Epoch: QWord);
    procedure Cursor(const Value: TLdCursor);
    procedure Input(Peer: QWord; const Value: TLdInputEvent; Status: TLdStatus);
    procedure Receipt(Peer: QWord; const Value: TLdTextReceipt);
    procedure Notice(Peer: QWord; const Value: RawByteString);
    function LastStatus: TLdStatus;
    function Finish: TLdStatus;
  end;

type
  TLdRecorderJobKind = (rjFrame, rjCursor, rjInput, rjReceipt, rjNotice);
  TLdRecorderJob = record
    Kind: TLdRecorderJobKind;
    Stamp, Peer, Epoch: QWord;
    Bytes: Int64;
    Frame: TLdFrame;
    Layout: TLdDisplayLayout;
    Cursor: TLdCursor;
    Input: TLdInputEvent;
    Status: TLdStatus;
    Receipt: TLdTextReceipt;
    Notice: RawByteString;
  end;

  TLdRecorderThread = class(TThread)
  private
    fLock: TRTLCriticalSection;
    fWake: TEvent;
    fRecorderStarted, fClosing, fCommit: Boolean;
    fStatus: TLdStatus;
    fClock, fOffset, fStopStamp: QWord;
    fMaxBytes: Int64;
    fJobs: array of TLdRecorderJob;
    fHead, fCount: Integer;
    fStats: TLdRecorderQueueStats;
    fRecorder: TLdSessionRecorder;
    function ClockMs: QWord;
  protected
    procedure Execute; override;
  public
    constructor Create(const Writer: ILdSessionRecordingWriter;
      const Encoder: ILdEncoder; Tracks: TLdRecordTracks; Differential: Boolean;
      MaxJobs: Integer; MaxBytes: Int64);
    destructor Destroy; override;
    procedure Submit(var Job: TLdRecorderJob);
    procedure Stop(Commit: Boolean);
    function LastStatus: TLdStatus;
    function QueueStats: TLdRecorderQueueStats;
  end;

  TLdAsyncSessionRecorder = class(TInterfacedObject, ILdSessionRecorder, ILdRecorderQueue)
  private
    fWorker: TLdRecorderThread;
    fTracks: TLdRecordTracks;
  public
    constructor Create(const Writer: ILdSessionRecordingWriter;
      const Encoder: ILdEncoder; Tracks: TLdRecordTracks; Differential: Boolean;
      MaxJobs: Integer; MaxBytes: Int64);
    destructor Destroy; override;
    procedure Frame(const Value: TLdFrame; const Layout: TLdDisplayLayout; Epoch: QWord);
    procedure Cursor(const Value: TLdCursor);
    procedure Input(Peer: QWord; const Value: TLdInputEvent; Status: TLdStatus);
    procedure Receipt(Peer: QWord; const Value: TLdTextReceipt);
    procedure Notice(Peer: QWord; const Value: RawByteString);
    function LastStatus: TLdStatus;
    function Finish: TLdStatus;
    function QueueStats: TLdRecorderQueueStats;
  end;

constructor TLdSessionRecorder.Create(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks; Differential: Boolean);
begin
  inherited Create;
  if (Writer = nil) or (Encoder = nil) or (Encoder.Codec = lcH264) then
    raise ELazDesk.Create('Recording needs an independent RAW/RLE/JPEG encoder');
  fWriter := Writer;
  fEncoder := Encoder;
  fTracks := Tracks;
  fStatus := lsOk;
  if Differential then
    fDetector := CreateDamageDetector(128);
end;

function TLdSessionRecorder.StampMs: QWord;
begin
  if fTimed then
    Result := fStamp
  else
    Result := fWriter.ElapsedMs;
end;

function TLdSessionRecorder.Write(const Event: TLdRecordEvent): Boolean;
begin
  Result := False;
  if fFinished or (fStatus <> lsOk) then
    Exit;
  fStatus := fWriter.WriteEvent(Event);
  Result := fStatus = lsOk;
end;

function TLdSessionRecorder.Marker(Peer, Stamp: QWord; const Value: RawByteString): Boolean;
var
  E: TLdRecordEvent;
begin
  E := Default(TLdRecordEvent);
  E.Kind := rkMarker;
  E.TimeMs := Stamp;
  E.Marker := RawByteString('peer=' + UIntToStr(Peer) + ' ') + Value;
  Result := Write(E);
end;

procedure TLdSessionRecorder.Frame(const Value: TLdFrame;
  const Layout: TLdDisplayLayout; Epoch: QWord);
var
  Data: RawByteString;
  E, M: TLdRecordEvent;
  Stamp: QWord;
  Changed, Full: Boolean;
  S: TLdStatus;
begin
  if fFinished or (fStatus <> lsOk) then
    Exit;
  try
    Data := PackDisplayLayout(Layout);
    if not ValidFrame(Value) or (Value.Info.Sequence = 0) or (Data = '') or
       (Layout.Width <> Value.Info.Width) or (Layout.Height <> Value.Info.Height) then
    begin
      fStatus := lsInvalid;
      Exit;
    end;
    if ValidFrame(fPrevious) and (Value.Info.Sequence <= fPrevious.Info.Sequence) then
    begin
      fStatus := lsInvalid;
      Exit;
    end;
    Stamp := StampMs;
    Changed := not ValidFrame(fPrevious) or (Data <> fLayout) or
      (Epoch <> fSourceEpoch) or (Value.Info.Format <> fPrevious.Info.Format) or
      (Value.Info.Stride <> fPrevious.Info.Stride);
    Full := Changed or (fDetector = nil) or (Stamp - fLastFull >= 2000);
    E := Default(TLdRecordEvent);
    E.TimeMs := Stamp;
    if not Full then
    begin
      E.Kind := rkDelta;
      S := EncodeDelta(Value, fPrevious, fDetector, fEncoder,
        LDMaxPayload - 8, E.Delta);
      case S of
        lsOk: ;
        lsAgain: Exit;
        lsFull, lsInvalid: Full := True;
      else
        fStatus := S;
        Exit;
      end;
    end;
    if Full then
    begin
      E.Kind := rkFrame;
      fStatus := fEncoder.Encode(Value, E.Encoded);
      if fStatus <> lsOk then
        Exit;
    end;
    if Changed then
    begin
      Inc(fEpoch);
      M := Default(TLdRecordEvent);
      M.TimeMs := Stamp;
      M.Kind := rkEpoch;
      M.Epoch := fEpoch;
      if not Write(M) then Exit;
      M.Kind := rkLayout;
      M.Layout := Layout;
      if not Write(M) then Exit;
      fLayout := Data;
      fSourceEpoch := Epoch;
      fCursor := '';
    end;
    if Write(E) then
    begin
      fPrevious := Value;
      if Full then
        fLastFull := Stamp;
    end;
  except
    fStatus := lsFailed;
  end;
end;

procedure TLdSessionRecorder.Cursor(const Value: TLdCursor);
var
  E: TLdRecordEvent;
  Data: RawByteString;
begin
  if fFinished or (fStatus <> lsOk) or not ValidFrame(fPrevious) then
    Exit;
  try
    Data := PackCursor(Value);
    if (Data = '') or (Data = fCursor) then
      Exit;
    E := Default(TLdRecordEvent);
    E.Kind := rkCursor;
    E.TimeMs := StampMs;
    E.Cursor := Value;
    if Write(E) then
      fCursor := Data;
  except
    fStatus := lsFailed;
  end;
end;

procedure TLdSessionRecorder.Input(Peer: QWord; const Value: TLdInputEvent;
  Status: TLdStatus);
var
  E: TLdRecordEvent;
begin
  if fFinished or (fStatus <> lsOk) then
    Exit;
  case Value.Kind of
    ikMove, ikButton, ikWheel: if not (rtMouse in fTracks) then Exit;
    ikKey: if not (rtKeyboard in fTracks) then Exit;
    ikText: if not (rtText in fTracks) then Exit;
  end;
  try
    E := Default(TLdRecordEvent);
    E.Kind := rkInput;
    E.TimeMs := StampMs;
    E.Input := Value;
    if Peer = 0 then
    begin
      if Marker(Peer, E.TimeMs, 'input queued (native result unknown)') then
        Write(E);
    end
    else if Marker(Peer, E.TimeMs, RawByteString('input result=' + StatusText(Status))) then
      Write(E);
  except
    fStatus := lsFailed;
  end;
end;

procedure TLdSessionRecorder.Receipt(Peer: QWord; const Value: TLdTextReceipt);
var
  E: TLdRecordEvent;
begin
  if fFinished or (fStatus <> lsOk) or not (rtText in fTracks) then
    Exit;
  try
    E := Default(TLdRecordEvent);
    E.Kind := rkTextReceipt;
    E.TimeMs := StampMs;
    E.Receipt := Value;
    if Marker(Peer, E.TimeMs, 'text receipt') then
      Write(E);
  except
    fStatus := lsFailed;
  end;
end;

procedure TLdSessionRecorder.Notice(Peer: QWord; const Value: RawByteString);
begin
  if fFinished or (fStatus <> lsOk) then
    Exit;
  try
    Marker(Peer, StampMs, Value);
  except
    fStatus := lsFailed;
  end;
end;

function TLdSessionRecorder.LastStatus: TLdStatus;
begin
  Result := fStatus;
end;

function TLdSessionRecorder.Finish: TLdStatus;
var
  Exact: ILdRecordingFinishAt;
begin
  if not fFinished then
  begin
    fFinished := True;
    if fStatus = lsOk then
      try
        if fTimed and Supports(fWriter, ILdRecordingFinishAt, Exact) then
          fStatus := Exact.FinishAt(fStamp)
        else
          fStatus := fWriter.Finish;
      except
        fStatus := lsFailed;
      end;
    fWriter := nil;
    fEncoder := nil;
    fDetector := nil;
    fPrevious := Default(TLdFrame);
    fCursor := '';
    fLayout := '';
  end;
  Result := fStatus;
end;

function CreateSessionRecorder(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks;
  Differential: Boolean): ILdSessionRecorder;
begin
  Result := TLdSessionRecorder.Create(Writer, Encoder, Tracks, Differential);
end;

constructor TLdRecorderThread.Create(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks; Differential: Boolean;
  MaxJobs: Integer; MaxBytes: Int64);
begin
  inherited Create(True);
  InitCriticalSection(fLock);
  FreeOnTerminate := False;
  if (MaxJobs < 1) or (MaxJobs > 4096) or (MaxBytes < 1) or
     (MaxBytes > Int64(1024) * 1024 * 1024) then
    raise ELazDesk.Create('Invalid recording queue limits');
  fWake := TEvent.Create(nil, False, False, '');
  SetLength(fJobs, MaxJobs);
  fMaxBytes := MaxBytes;
  fRecorder := TLdSessionRecorder.Create(Writer, Encoder, Tracks, Differential);
  fRecorder.fTimed := True;
  fClock := GetTickCount64;
  fOffset := Writer.ElapsedMs;
  fStatus := lsOk;
  Start;
  fRecorderStarted := True;
end;

destructor TLdRecorderThread.Destroy;
begin
  if fRecorderStarted then
    Stop(False);
  inherited Destroy;
  fRecorder.Free;
  fWake.Free;
  DoneCriticalSection(fLock);
end;

function TLdRecorderThread.ClockMs: QWord;
begin
  Result := fOffset + (GetTickCount64 - fClock);
end;

procedure TLdRecorderThread.Submit(var Job: TLdRecorderJob);
var
  Tail: Integer;
begin
  EnterCriticalSection(fLock);
  try
    if fClosing or (fStatus <> lsOk) then Exit;
    // Pending includes the in-flight job, not just the ring buffer.
    if (fStats.PendingJobs >= Length(fJobs)) or
       (Job.Bytes > fMaxBytes - fStats.PendingBytes) then
    begin
      fStatus := lsFull;
      fWake.SetEvent;
      Exit;
    end;
    Job.Stamp := ClockMs;
    Tail := (fHead + fCount) mod Length(fJobs);
    fJobs[Tail] := Job;
    Inc(fCount);
    Inc(fStats.PendingJobs);
    Inc(fStats.PendingBytes, Job.Bytes);
    if fStats.PendingJobs > fStats.PeakJobs then
      fStats.PeakJobs := fStats.PendingJobs;
    if fStats.PendingBytes > fStats.PeakBytes then
      fStats.PeakBytes := fStats.PendingBytes;
    fWake.SetEvent;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

procedure TLdRecorderThread.Execute;
var
  Job: TLdRecorderJob;
  HaveJob, Done, Commit: Boolean;
  S: TLdStatus;
  I: Integer;
begin
  try
    repeat
      HaveJob := False;
      Commit := False;
      EnterCriticalSection(fLock);
      try
        Done := (fStatus <> lsOk) or (fClosing and (not fCommit or (fCount = 0)));
        if Done then
          Commit := (fStatus = lsOk) and fClosing and fCommit
        else if fCount > 0 then
        begin
          Job := fJobs[fHead];
          fJobs[fHead] := Default(TLdRecorderJob);
          fHead := (fHead + 1) mod Length(fJobs);
          Dec(fCount);
          HaveJob := True;
        end;
      finally
        LeaveCriticalSection(fLock);
      end;
      if Done then Break;
      if not HaveJob then
      begin
        fWake.WaitFor(100);
        Continue;
      end;
      fRecorder.fStamp := Job.Stamp;
      case Job.Kind of
        rjFrame: fRecorder.Frame(Job.Frame, Job.Layout, Job.Epoch);
        rjCursor: fRecorder.Cursor(Job.Cursor);
        rjInput: fRecorder.Input(Job.Peer, Job.Input, Job.Status);
        rjReceipt: fRecorder.Receipt(Job.Peer, Job.Receipt);
        rjNotice: fRecorder.Notice(Job.Peer, Job.Notice);
      end;
      S := fRecorder.LastStatus;
      EnterCriticalSection(fLock);
      try
        Dec(fStats.PendingJobs);
        Dec(fStats.PendingBytes, Job.Bytes);
        Inc(fStats.ProcessedJobs);
        if fStatus = lsOk then fStatus := S;
      finally
        LeaveCriticalSection(fLock);
      end;
      Job := Default(TLdRecorderJob);
    until False;
    if Commit then
    begin
      fRecorder.fStamp := fStopStamp;
      S := fRecorder.Finish;
      EnterCriticalSection(fLock);
      try
        if fStatus = lsOk then fStatus := S;
      finally
        LeaveCriticalSection(fLock);
      end;
    end;
  except
    EnterCriticalSection(fLock);
    try
      if fStatus = lsOk then fStatus := lsFailed;
    finally
      LeaveCriticalSection(fLock);
    end;
  end;
  // Free all resources on the worker, even after overflow or cancellation.
  FreeAndNil(fRecorder);
  EnterCriticalSection(fLock);
  try
    for I := 0 to High(fJobs) do fJobs[I] := Default(TLdRecorderJob);
    fCount := 0;
    fStats.PendingJobs := 0;
    fStats.PendingBytes := 0;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

procedure TLdRecorderThread.Stop(Commit: Boolean);
begin
  EnterCriticalSection(fLock);
  try
    if not fClosing then
    begin
      fClosing := True;
      fCommit := Commit;
      fStopStamp := ClockMs;
    end;
    fWake.SetEvent;
  finally
    LeaveCriticalSection(fLock);
  end;
  if fRecorderStarted then WaitFor;
end;

function TLdRecorderThread.LastStatus: TLdStatus;
begin
  EnterCriticalSection(fLock);
  try
    Result := fStatus;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

function TLdRecorderThread.QueueStats: TLdRecorderQueueStats;
begin
  EnterCriticalSection(fLock);
  try
    Result := fStats;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

constructor TLdAsyncSessionRecorder.Create(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks; Differential: Boolean;
  MaxJobs: Integer; MaxBytes: Int64);
begin
  inherited Create;
  fTracks := Tracks;
  fWorker := TLdRecorderThread.Create(Writer, Encoder, Tracks, Differential, MaxJobs, MaxBytes);
end;

destructor TLdAsyncSessionRecorder.Destroy;
begin
  fWorker.Free;
  inherited Destroy;
end;

procedure TLdAsyncSessionRecorder.Frame(const Value: TLdFrame;
  const Layout: TLdDisplayLayout; Epoch: QWord);
var
  J: TLdRecorderJob;
  I: Integer;
begin
  J := Default(TLdRecorderJob);
  J.Kind := rjFrame;
  J.Frame := Value;
  J.Layout := Layout;
  // Layout.Items is mutable, unlike the published immutable pixel string.
  J.Layout.Items := Copy(Layout.Items, 0, Length(Layout.Items));
  J.Epoch := Epoch;
  J.Bytes := SizeOf(J) + Int64(Length(Value.Pixels));
  for I := 0 to High(J.Layout.Items) do
    Inc(J.Bytes, SizeOf(TLdDisplay) + Length(J.Layout.Items[I].Name));
  fWorker.Submit(J);
end;

procedure TLdAsyncSessionRecorder.Cursor(const Value: TLdCursor);
var
  J: TLdRecorderJob;
begin
  J := Default(TLdRecorderJob);
  J.Kind := rjCursor;
  J.Cursor := Value;
  J.Bytes := SizeOf(J) + Int64(Length(Value.PremultipliedBGRA));
  fWorker.Submit(J);
end;

procedure TLdAsyncSessionRecorder.Input(Peer: QWord; const Value: TLdInputEvent;
  Status: TLdStatus);
var
  J: TLdRecorderJob;
begin
  case Value.Kind of
    ikMove, ikButton, ikWheel: if not (rtMouse in fTracks) then Exit;
    ikKey: if not (rtKeyboard in fTracks) then Exit;
    ikText: if not (rtText in fTracks) then Exit;
  end;
  J := Default(TLdRecorderJob);
  J.Kind := rjInput;
  J.Peer := Peer;
  J.Input := Value;
  J.Status := Status;
  J.Bytes := SizeOf(J);
  fWorker.Submit(J);
end;

procedure TLdAsyncSessionRecorder.Receipt(Peer: QWord; const Value: TLdTextReceipt);
var
  J: TLdRecorderJob;
begin
  if not (rtText in fTracks) then Exit;
  J := Default(TLdRecorderJob);
  J.Kind := rjReceipt;
  J.Peer := Peer;
  J.Receipt := Value;
  J.Bytes := SizeOf(J);
  fWorker.Submit(J);
end;

procedure TLdAsyncSessionRecorder.Notice(Peer: QWord; const Value: RawByteString);
var
  J: TLdRecorderJob;
begin
  J := Default(TLdRecorderJob);
  J.Kind := rjNotice;
  J.Peer := Peer;
  J.Notice := Value;
  J.Bytes := SizeOf(J) + Int64(Length(Value));
  fWorker.Submit(J);
end;

function TLdAsyncSessionRecorder.LastStatus: TLdStatus;
begin
  Result := fWorker.LastStatus;
end;

function TLdAsyncSessionRecorder.QueueStats: TLdRecorderQueueStats;
begin
  Result := fWorker.QueueStats;
end;

function TLdAsyncSessionRecorder.Finish: TLdStatus;
begin
  fWorker.Stop(True);
  Result := fWorker.LastStatus;
end;

function CreateAsyncSessionRecorder(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks;
  Differential: Boolean; MaxJobs: Integer; MaxBytes: Int64): ILdSessionRecorder;
begin
  Result := TLdAsyncSessionRecorder.Create(Writer, Encoder, Tracks, Differential, MaxJobs, MaxBytes);
end;

end.
