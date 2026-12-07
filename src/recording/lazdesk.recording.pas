unit lazdesk.recording;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  Classes,
  lazdesk.core,
  lazdesk.pipeline,
  lazdesk.security,
  lazdesk.codec,
  lazdesk.capture,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.compositor;

type
  /// Values are stable file identifiers, NOT network message identifiers.
  TLdRecordKind = (rkEnd, rkFrame, rkDelta, rkCursor, rkInput,
    rkTextReceipt, rkLayout, rkEpoch, rkMarker);

  /// One timestamped recording event with its kind, sequence and data.
  TLdRecordEvent = record
    Kind: TLdRecordKind;
    TimeMs: QWord;  // milliseconds since start, not UTC or frame sequence
    Encoded: TLdEncoded;
    Delta: TLdEncodedUpdate;
    Cursor: TLdCursor;
    Input: TLdInputEvent;
    Receipt: TLdTextReceipt;
    Layout: TLdDisplayLayout;
    Epoch: QWord;
    Marker: RawByteString;  // application-supplied UTF-8 annotation
  end;

  /// Optional event track included in a session recording.
  TLdRecordTrack = (rtMouse, rtKeyboard, rtText);

  /// Set of enabled optional recording tracks.
  TLdRecordTracks = set of TLdRecordTrack;

  /// Portable writer for encoded recording frames and finalization.
  ILdRecordingWriter = interface
    (ILdEncodedSink)['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A23}']
    /// Finalize the recording writer and return its completion status.
    function Finish: TLdStatus;
  end;

  /// Extended writer supporting timestamped session events and tracks.
  ILdSessionRecordingWriter = interface
    (ILdRecordingWriter)['{CB44230E-3934-4BFC-9DD9-B77DF7D29301}']
    /// Return elapsed recording time in milliseconds.
    function ElapsedMs: QWord;
    /// Append a session event to the recording.
    function WriteEvent(const Event: TLdRecordEvent): TLdStatus;
  end;

  /// Optional exact stop timestamp for asynchronous writers.
  ILdRecordingFinishAt = interface
    ['{55158706-B73D-4C5F-9D91-0A16BA919110}']
    /// Finalize the recording with the supplied elapsed duration.
    function FinishAt(TimeMs: QWord): TLdStatus;
  end;

  /// Sequential reader of encoded frames from a recording.
  ILdRecordingReader = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A24}']
    /// Encoded-frame compatibility API. Rejects differential recordings.
    function Next(out Encoded: TLdEncoded): TLdStatus;
  end;

  /// Extended reader for session events, duration and indexed seeking.
  ILdSessionRecordingReader = interface
    (ILdRecordingReader)['{CB44230E-3934-4BFC-9DD9-B77DF7D29302}']
    /// Read the next validated recording event.
    function NextEvent(out Event: TLdRecordEvent): TLdStatus;
    /// Reset the reader to the beginning of the recording events.
    procedure Rewind;
    /// Scan the recording to construct seek checkpoints.
    function BuildIndex: TLdStatus;
    /// Return the recording duration currently known to the reader.
    function DurationMs: QWord;
    /// Return the detected recording format version.
    function FormatVersion: Integer;
    /// Restore metadata immediately preceding the nearest independent frame.
    // NextEvent starts at that frame; before the first frame, starts at zero.
    function SeekFrame(TimeMs: QWord; out Cursor: TLdCursor;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Optional owner-thread incremental indexer. StepIndex processes at most
  // MaxEvents validated blocks. No concurrent playback during a scan.
  TLdIndexProgress = record
    BytesRead, TotalBytes: Int64;
    Keyframes: Integer;
  end;

  /// Optional incremental indexing interface.
  ILdRecordingIndex = interface
    ['{E57F0CDC-029A-4E1A-A947-C87F820B3160}']
    /// Begin constructing an index and reset previous index progress.
    function BeginIndex: TLdStatus;
    /// Process up to MaxEvents recording events and report indexing progress.
    function StepIndex(MaxEvents: Integer; out Progress: TLdIndexProgress): TLdStatus;
    /// Cancel incremental indexing and discard its partial result.
    procedure CancelIndex;
  end;

  /// Optional authenticated export/import of a recording seek index.
  ILdRecordingIndexCache = interface
    ['{E57F0CDC-029A-4E1A-A947-C87F820B3162}']
    /// Export an authenticated cache bound to the exact recording digest.
    function ExportIndex(const Digest: ILdRecordingDigest; const Protector: ILdProtector;
      out Cache: RawByteString): TLdStatus;
    /// Authenticate and validate a cached index against the current recording.
    function ImportIndex(const Cache: RawByteString; const Digest: ILdRecordingDigest;
      const Protector: ILdProtector): TLdStatus;
  end;

  /// Optional diagnostics, preserved after a failed BuildIndex (including its
  // internal Rewind). No changes to the existing reader interface vtable.
  ILdRecordingDiagnostics = interface
    ['{FB6A6F70-7127-43C1-9CE2-01ED5EFB6C47}']
    /// Return the reader's last diagnostic, including indexing failure details.
    function LastError: string;
  end;

  /// Owner-thread callback receiving a recording event applied by playback.
  TLdRecordEventHandler = procedure(const Event: TLdRecordEvent) of object;

  /// Owner-thread playback state machine reconstructing frame, layout and cursor events.
  // - Never injects recorded input. The caller presents Frame and Cursor
  // and decides how to display optional events.
  TLdRecordingPlayback = class
  private
    fReader: ILdSessionRecordingReader;
    fDecoder: ILdDecoder;
    fCompositor: ILdCompositor;
    fFrame: TLdFrame;
    fCursor: TLdCursor;
    fLayout: TLdDisplayLayout;
    fPending, fLast: TLdRecordEvent;
    fHavePending, fEnded: Boolean;
    fError: TLdStatus;
    fPosition: QWord;
    fOnEvent: TLdRecordEventHandler;
    procedure ClearState;
    function Apply(const Event: TLdRecordEvent): TLdStatus;
    function Peek: TLdStatus;
  public
    /// Create playback state over a session recording reader.
    constructor Create(const Reader: ILdSessionRecordingReader);
    /// Apply the next recording event and expose it to the caller.
    function Step(out Event: TLdRecordEvent): TLdStatus;
    /// Apply events up to the specified recording time in milliseconds.
    function AdvanceTo(TimeMs: QWord): TLdStatus;
    /// Reposition playback using the recording's seek support and rebuild visible state.
    function Seek(TimeMs: QWord): TLdStatus;
    /// Current decoded playback frame.
    property Frame: TLdFrame read fFrame;
    /// Current recorded cursor state.
    property Cursor: TLdCursor read fCursor;
    /// Current recorded display layout.
    property Layout: TLdDisplayLayout read fLayout;
    /// Most recently applied recording event.
    property LastEvent: TLdRecordEvent read fLast;
    /// Current playback position in milliseconds.
    property PositionMs: QWord read fPosition;
    /// Optional callback for applied recording events.
    property OnEvent: TLdRecordEventHandler read fOnEvent write fOnEvent;
  end;

/// New writes default to LDREC002. Legacy output is explicit.
function CreateRecordingWriter(const FileName: string; const Protector: ILdProtector = nil;
  const FileContext: RawByteString = ''): ILdRecordingWriter;
/// Create a writer for the legacy LDREC001 format.
function CreateLegacyRecordingWriter(const FileName: string; const Protector: ILdProtector = nil;
  const FileContext: RawByteString = ''): ILdRecordingWriter;
/// Create an LDREC002 writer with optional event tracks and protection.
function CreateSessionRecordingWriter(const FileName: string; Tracks: TLdRecordTracks = [];
  const Protector: ILdProtector = nil; const FileContext: RawByteString = ''): ILdSessionRecordingWriter;
/// Open a recording for sequential encoded-frame reading.
function OpenRecording(const FileName: string; const Protector: ILdProtector = nil): ILdRecordingReader;
/// Open a recording for event-based reading and seeking.
function OpenSessionRecording(const FileName: string;
  const Protector: ILdProtector = nil): ILdSessionRecordingReader;
/// Adapt a recording reader to the portable capture interface.
function CreateRecordingCapture(const Reader: ILdRecordingReader): ILdCapture;

implementation

uses
  SysUtils,
  lazdesk.serialization,
  lazdesk.delta;

const
  /// File signature for the legacy LDREC001 format.
  Magic1 = 'LDREC001';
  /// File signature for the current LDREC002 format.
  Magic2 = 'LDREC002';
  /// Serialized recording header size in bytes.
  HeaderSize = 25;
  /// Maximum serialized recording block size in bytes.
  MaxBlock = LdMaxEncoded + 256;
  /// Maximum marker payload size in bytes.
  MaxMarker = 4096;
  /// Maximum number of retained seek checkpoints.
  MaxCheckpoints = 1000000;

type
  /// File offset and event ordinal used to restore metadata or seek state.
  TLdRecordPosition = record
    Offset: Int64;  // zero denotes absent metadata
    Ordinal: QWord;
  end;
  /// Indexed independent frame with preceding cursor and layout positions.
  TLdCheckpoint = record
    Pos, CursorPos, LayoutPos: TLdRecordPosition;
    TimeMs: QWord;
  end;
  /// Ordered seek checkpoints retained by the recording reader.
  TLdCheckpoints = array of TLdCheckpoint;

  TLdWriter = class(TInterfacedObject, ILdRecordingWriter, ILdEncodedSink,
    ILdSessionRecordingWriter, ILdCursorSink, ILdRecordingFinishAt)
  private
    fStream: TFileStream;
    fProtector: ILdProtector;
    fHeader: RawByteString;
    fIndex, fStart, fLastTime, fSequence: QWord;
    fVersion: Integer;
    fTracks: TLdRecordTracks;
    fFinished, fFailed: Boolean;
    function WriteBlock(const Block: RawByteString): TLdStatus;
  public
    constructor Create(const FileName: string; const Protector: ILdProtector;
      const FileContext: RawByteString; Version: Integer; Tracks: TLdRecordTracks);
    destructor Destroy; override;
    function ElapsedMs: QWord;
    function WriteEvent(const Event: TLdRecordEvent): TLdStatus;
    function ConsumeEncoded(const Encoded: TLdEncoded): TLdStatus;
    function ConsumeCursor(const Cursor: TLdCursor): TLdStatus;
    function Finish: TLdStatus;
    function FinishAt(TimeMs: QWord): TLdStatus;
  end;

  TLdReader = class(TInterfacedObject, ILdRecordingReader, ILdSessionRecordingReader,
    ILdRecordingDiagnostics, ILdRecordingIndex, ILdRecordingIndexCache)
  private
    fStream: TFileStream;
    fProtector: ILdProtector;
    fHeader: RawByteString;
    fIndex, fLastTime, fSequence, fDuration, fLegacyStart: QWord;
    fVersion, fCount: Integer;
    fDone, fFailed, fIndexed, fLegacyKnown: Boolean;
    fCheckpoints: TLdCheckpoints;
    fIndexing, fIndexStep: Boolean;
    fIndexCursor, fIndexLayout: TLdRecordPosition;
    fErrorText: string;
    fBlockOffset: Int64;
    fBlockOrdinal: QWord;
    function IndexContext(const Digest: ILdRecordingDigest; out C: RawByteString): TLdStatus;
    function Reject(const Reason: string; Status: TLdStatus = lsInvalid): TLdStatus;
    function ReadBlock(out Block: RawByteString): TLdStatus;
    function ReadAt(const Pos: TLdRecordPosition; out Event: TLdRecordEvent): TLdStatus;
    function CurrentPosition: TLdRecordPosition;
  public
    constructor Create(const FileName: string; const Protector: ILdProtector);
    destructor Destroy; override;
    function Next(out Encoded: TLdEncoded): TLdStatus;
    function NextEvent(out Event: TLdRecordEvent): TLdStatus;
    procedure Rewind;
    function BuildIndex: TLdStatus;
    function BeginIndex: TLdStatus;
    function StepIndex(MaxEvents: Integer; out Progress: TLdIndexProgress): TLdStatus;
    procedure CancelIndex;
    function ExportIndex(const Digest: ILdRecordingDigest; const Protector: ILdProtector;
      out Cache: RawByteString): TLdStatus;
    function ImportIndex(const Cache: RawByteString; const Digest: ILdRecordingDigest;
      const Protector: ILdProtector): TLdStatus;
    function DurationMs: QWord;
    function FormatVersion: Integer;
    function LastError: string;
    function SeekFrame(TimeMs: QWord; out Cursor: TLdCursor;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  TLdPlayer = class(TInterfacedObject, ILdCapture)
  private
    fReader: ILdRecordingReader;
    fPlayback: TLdRecordingPlayback;
    fDecoder: ILdDecoder;
  public
    constructor Create(const Reader: ILdRecordingReader);
    destructor Destroy; override;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

function Context(const Header: RawByteString; Index: QWord): RawByteString;
var
  N: Integer;
begin
  Result := Header;
  N := Length(Result);
  SetLength(Result, N + 8);
  Put64(Result, N + 1, Index);
end;

function PackEvent(const E: TLdRecordEvent): RawByteString;
var
  B: RawByteString;
begin
  Result := '';
  case E.Kind of
    rkEnd: B := '';
    rkFrame:
      if E.Encoded.KeyFrame then
        B := PackEncoded(E.Encoded);
    rkDelta: B := PackDelta(E.Delta);
    rkCursor: B := PackCursor(E.Cursor);
    rkInput: B := PackInput(E.Input);
    rkTextReceipt: B := PackTextReceipt(E.Receipt);
    rkLayout: B := PackDisplayLayout(E.Layout);
    rkEpoch:
      if E.Epoch <> 0 then
      begin
        SetLength(B, 8);
        Put64(B, 1, E.Epoch);
      end;
    rkMarker:
      if Length(E.Marker) <= MaxMarker then
        B := E.Marker;
  end;
  if (E.Kind <> rkEnd) and (B = '') then
    Exit;
  SetLength(Result, 9 + Length(B));
  Result[1] := AnsiChar(Ord(E.Kind));
  Put64(Result, 2, E.TimeMs);
  if B <> '' then
    Move(B[1], Result[10], Length(B));
end;

function UnpackEvent(const B: RawByteString; out E: TLdRecordEvent): Boolean;
var
  P: RawByteString;
begin
  E := Default(TLdRecordEvent);
  Result := False;
  if (Length(B) < 9) or (Ord(B[1]) > Ord(High(TLdRecordKind))) then
    Exit;
  E.Kind := TLdRecordKind(Ord(B[1]));
  E.TimeMs := Get64(B, 2);
  P := Copy(B, 10, MaxInt);
  case E.Kind of
    rkEnd: Result := P = '';
    rkFrame: Result := UnpackEncoded(P, E.Encoded) and E.Encoded.KeyFrame;
    rkDelta: Result := UnpackDelta(P, E.Delta);
    rkCursor: Result := UnpackCursor(P, E.Cursor);
    rkInput: Result := UnpackInput(P, E.Input);
    rkTextReceipt: Result := UnpackTextReceipt(P, E.Receipt);
    rkLayout: Result := UnpackDisplayLayout(P, E.Layout);
    rkEpoch:
      if Length(P) = 8 then
      begin
        E.Epoch := Get64(P, 1);
        Result := E.Epoch <> 0;
      end;
    rkMarker:
      if (Length(P) > 0) and (Length(P) <= MaxMarker) then
      begin
        E.Marker := P;
        Result := True;
      end;
  end;
end;

function AcceptSequence(const E: TLdRecordEvent; var Sequence: QWord): Boolean;
begin
  Result := True;
  case E.Kind of
    rkFrame: Sequence := E.Encoded.Info.Sequence;
    rkEpoch: Sequence := 0;
    rkDelta:
      begin
        Result := (Sequence <> 0) and (E.Delta.BaseSequence = Sequence);
        if Result then
          Sequence := E.Delta.Sequence;
      end;
  end;
end;

constructor TLdWriter.Create(const FileName: string; const Protector: ILdProtector;
  const FileContext: RawByteString; Version: Integer; Tracks: TLdRecordTracks);
begin
  inherited Create;
  fProtector := Protector;
  fVersion := Version;
  fTracks := Tracks;
  if (Protector <> nil) and (Length(FileContext) <> 16) then
    raise ELazDesk.Create('Encrypted recording requires unique 16-byte context');
  if Version = 1 then
    fHeader := Magic1
  else
    fHeader := Magic2;
  SetLength(fHeader, HeaderSize);
  FillChar(fHeader[9], 17, 0);
  if Protector <> nil then
  begin
    fHeader[9] := #1;
    Move(FileContext[1], fHeader[10], 16);
  end;
  fStream := TFileStream.Create(FileName, fmCreate);
  fStream.WriteBuffer(fHeader[1], Length(fHeader));
  fStart := GetTickCount64;
end;

destructor TLdWriter.Destroy;
begin
  fStream.Free;
  inherited Destroy;
end;

function TLdWriter.ElapsedMs: QWord;
begin
  Result := GetTickCount64 - fStart;
end;

function TLdWriter.WriteBlock(const Block: RawByteString): TLdStatus;
var
  B, L: RawByteString;
begin
  if fFinished or fFailed then
    Exit(lsClosed);
  if (Block = '') or (Length(Block) > MaxBlock) then
    Exit(lsInvalid);
  B := Block;
  try
    if fProtector <> nil then
    begin
      Result := fProtector.Seal(Block, Context(fHeader, fIndex), B);
      if Result <> lsOk then
      begin
        fFailed := True;
        Exit;
      end;
    end;
    if (B = '') or (Length(B) > MaxBlock) then
    begin
      fFailed := True;
      Exit(lsInvalid);
    end;
    SetLength(L, 4);
    Put32(L, 1, Length(B));
    fStream.WriteBuffer(L[1], 4);
    fStream.WriteBuffer(B[1], Length(B));
    Inc(fIndex);
    Result := lsOk;
  except
    fFailed := True;
    Result := lsFailed;
  end;
end;

function TLdWriter.WriteEvent(const Event: TLdRecordEvent): TLdStatus;
var
  B: RawByteString;
  Seq: QWord;
begin
  if fFinished or fFailed then
    Exit(lsClosed);
  if fVersion <> 2 then
    Exit(lsUnsupported);
  if (Event.Kind = rkEnd) or (Event.TimeMs < fLastTime) then
    Exit(lsInvalid);
  if Event.Kind = rkInput then
    case Event.Input.Kind of
      ikMove, ikButton, ikWheel:
        if not (rtMouse in fTracks) then
          Exit(lsDenied);
      ikKey:
        if not (rtKeyboard in fTracks) then
          Exit(lsDenied);
      ikText:
        if not (rtText in fTracks) then
          Exit(lsDenied);
    end;
  if (Event.Kind = rkTextReceipt) and not (rtText in fTracks) then
    Exit(lsDenied);
  Seq := fSequence;
  if not AcceptSequence(Event, Seq) then
    Exit(lsInvalid);
  B := PackEvent(Event);
  Result := WriteBlock(B);
  if Result = lsOk then
  begin
    fLastTime := Event.TimeMs;
    fSequence := Seq;
  end;
end;

function TLdWriter.ConsumeEncoded(const Encoded: TLdEncoded): TLdStatus;
var
  B: RawByteString;
  E: TLdRecordEvent;
begin
  if fVersion = 1 then
  begin
    B := PackEncoded(Encoded);
    if B = '' then
      Exit(lsInvalid);
    Exit(WriteBlock(#1 + B));
  end;
  E := Default(TLdRecordEvent);
  E.Kind := rkFrame;
  E.TimeMs := ElapsedMs;
  E.Encoded := Encoded;
  Result := WriteEvent(E);
end;

function TLdWriter.ConsumeCursor(const Cursor: TLdCursor): TLdStatus;
var
  E: TLdRecordEvent;
begin
  E := Default(TLdRecordEvent);
  E.Kind := rkCursor;
  E.TimeMs := ElapsedMs;
  E.Cursor := Cursor;
  Result := WriteEvent(E);
end;

function TLdWriter.Finish: TLdStatus;
begin
  Result := FinishAt(ElapsedMs);
end;

function TLdWriter.FinishAt(TimeMs: QWord): TLdStatus;
var
  E: TLdRecordEvent;
begin
  if fFinished then
    Exit(lsOk);
  if fVersion = 1 then
    Result := WriteBlock(#0)
  else
  begin
    E := Default(TLdRecordEvent);
    E.TimeMs := TimeMs;
    if E.TimeMs < fLastTime then
      E.TimeMs := fLastTime;
    Result := WriteBlock(PackEvent(E));
  end;
  if Result = lsOk then
    fFinished := True;
end;

constructor TLdReader.Create(const FileName: string; const Protector: ILdProtector);
begin
  inherited Create;
  fStream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  fProtector := Protector;
  SetLength(fHeader, HeaderSize);
  if fStream.Read(fHeader[1], HeaderSize) <> HeaderSize then
    raise ELazDesk.Create('Truncated recording header (expected 25 bytes)');
  if Copy(fHeader, 1, 8) = Magic1 then
    fVersion := 1
  else if Copy(fHeader, 1, 8) = Magic2 then
    fVersion := 2;
  if fVersion = 0 then
    raise ELazDesk.Create('Unknown recording signature (expected LDREC001 or LDREC002)');
  if Ord(fHeader[9]) > 1 then
    raise ELazDesk.Create('Invalid recording protection mode');
  if (fHeader[9] = #1) and (Protector = nil) then
    raise ELazDesk.Create('Encrypted recording requires a protector');
  if (fHeader[9] = #0) and (Protector <> nil) then
    raise ELazDesk.Create('Recording is not encrypted');
end;

destructor TLdReader.Destroy;
begin
  fStream.Free;
  inherited Destroy;
end;

function RecordKindName(Kind: TLdRecordKind): string;
const
  Names: array[TLdRecordKind] of string = ('rkEnd', 'rkFrame', 'rkDelta',
    'rkCursor', 'rkInput', 'rkTextReceipt', 'rkLayout', 'rkEpoch', 'rkMarker');
begin
  Result := Names[Kind];
end;

function TLdReader.Reject(const Reason: string; Status: TLdStatus): TLdStatus;
begin
  fErrorText := 'Block ' + UIntToStr(fBlockOrdinal) + ' at byte ' +
    IntToStr(fBlockOffset) + ': ' + Reason;
  Result := Status;
end;

function TLdReader.LastError: string;
begin
  Result := fErrorText;
end;

function TLdReader.ReadBlock(out Block: RawByteString): TLdStatus;
var
  L, B: RawByteString;
  N: Cardinal;
begin
  Block := '';
  fBlockOffset := fStream.Position;
  fBlockOrdinal := fIndex;
  try
    SetLength(L, 4);
    if fStream.Read(L[1], 4) <> 4 then
    begin
      if fBlockOffset = fStream.Size then
        Exit(Reject('Missing end marker (recording not finalized)'));
      Exit(Reject('Truncated block length'));
    end;
    N := Get32(L, 1);
    if (N = 0) or (N > MaxBlock) then
      Exit(Reject('Invalid block length: ' + UIntToStr(N)));
    if Int64(N) > fStream.Size - fStream.Position then
      Exit(Reject('Truncated block payload: expected ' + UIntToStr(N) +
        ' bytes, remaining ' + IntToStr(fStream.Size - fStream.Position)));
    SetLength(B, N);
    fStream.ReadBuffer(B[1], N);
    if fProtector <> nil then
    begin
      Result := fProtector.Open(B, Context(fHeader, fIndex), Block);
      if Result <> lsOk then
      begin
        // Only the parsed terminator may report a clean end.
        if Result = lsClosed then
          Result := lsInvalid;
        Exit(Reject('Protected block rejected: ' + StatusText(Result), Result));
      end;
    end
    else
      Block := B;
    if (Block = '') or (Length(Block) > MaxBlock) then
      Exit(Reject('Invalid decoded block length'));
    Inc(fIndex);
    Result := lsOk;
  except
    on E: Exception do
      Result := Reject('Read error: ' + E.ClassName + ': ' + E.Message);
  end;
end;

function TLdReader.NextEvent(out Event: TLdRecordEvent): TLdStatus;
var
  B: RawByteString;
begin
  Event := Default(TLdRecordEvent);
  if fIndexing and not fIndexStep then
    Exit(lsAgain);
  if fDone then
    Exit(lsClosed);
  if fFailed then
    Exit(lsInvalid);
  fErrorText := '';
  fFailed := True;
  Result := ReadBlock(B);
  if Result <> lsOk then
    Exit;
  try
    if fVersion = 1 then
    begin
      if B = #0 then
        Event.TimeMs := fLastTime
      else
      begin
        if (Length(B) < 2) or (B[1] <> #1) or
          not UnpackEncoded(Copy(B, 2, MaxInt), Event.Encoded) then
          Exit(Reject('Invalid LDREC001 frame or block type'));
        Event.Kind := rkFrame;
        if not fLegacyKnown then
        begin
          fLegacyStart := Event.Encoded.Info.TimeMs;
          fLegacyKnown := True;
        end;
        // Legacy producers did not guarantee monotonic timestamps.
        if Event.Encoded.Info.TimeMs >= fLegacyStart then
          Event.TimeMs := Event.Encoded.Info.TimeMs - fLegacyStart;
        if Event.TimeMs < fLastTime then
          Event.TimeMs := fLastTime;
      end;
    end
    else
    begin
      if Length(B) < 9 then
        Exit(Reject('Truncated LDREC002 event header'));
      if Ord(B[1]) > Ord(High(TLdRecordKind)) then
        Exit(Reject('Unknown record type: ' + IntToStr(Ord(B[1]))));
      if not UnpackEvent(B, Event) then
        Exit(Reject('Invalid payload for ' + RecordKindName(TLdRecordKind(Ord(B[1])))));
    end;
    if Event.TimeMs < fLastTime then
      Exit(Reject('Timestamp goes backwards: ' + UIntToStr(Event.TimeMs) +
        ' < ' + UIntToStr(fLastTime)));
    if not AcceptSequence(Event, fSequence) then
      Exit(Reject('Delta base sequence ' + UIntToStr(Event.Delta.BaseSequence) +
        ' does not match last frame ' + UIntToStr(fSequence)));
    fLastTime := Event.TimeMs;
    if Event.Kind = rkEnd then
    begin
      if fStream.Position <> fStream.Size then
        Exit(Reject('Unexpected bytes after end marker'));
      fDone := True;
      fDuration := Event.TimeMs;
      fFailed := False;
      Exit(lsClosed);
    end;
    fFailed := False;
    Result := lsOk;
  except
    on E: Exception do
    begin
      fFailed := True;
      Result := Reject('Invalid event: ' + E.ClassName + ': ' + E.Message);
    end;
  end;
end;

function TLdReader.Next(out Encoded: TLdEncoded): TLdStatus;
var
  E: TLdRecordEvent;
begin
  Encoded := Default(TLdEncoded);
  repeat
    Result := NextEvent(E);
    if Result <> lsOk then
      Exit;
    if E.Kind = rkDelta then
    begin
      fFailed := True;
      Exit(lsUnsupported);
    end;
  until E.Kind = rkFrame;
  Encoded := E.Encoded;
end;

procedure TLdReader.Rewind;
begin
  if fIndexing then
  begin
    fIndexing := False;
    fCheckpoints := nil;
    fCount := 0;
    fDuration := 0;
  end;
  fStream.Position := HeaderSize;
  fIndex := 0;
  fLastTime := 0;
  fSequence := 0;
  fDone := False;
  fFailed := False;
end;

function TLdReader.CurrentPosition: TLdRecordPosition;
begin
  Result.Offset := fStream.Position;
  Result.Ordinal := fIndex;
end;

function TLdReader.BeginIndex: TLdStatus;
begin
  if fIndexed then
    Exit(lsOk);
  if fIndexing then
    Exit(lsAgain);
  Rewind;
  fErrorText := '';
  fDuration := 0;
  fCheckpoints := nil;
  fCount := 0;
  fIndexCursor := Default(TLdRecordPosition);
  fIndexLayout := fIndexCursor;
  fIndexing := True;
  Result := lsAgain;
end;

procedure TLdReader.CancelIndex;
begin
  if fIndexing then
    Rewind;
end;

function TLdReader.StepIndex(MaxEvents: Integer; out Progress: TLdIndexProgress): TLdStatus;
var
  E: TLdRecordEvent;
  P: TLdRecordPosition;
  Capacity, I: Integer;
begin
  Progress := Default(TLdIndexProgress);
  Progress.TotalBytes := fStream.Size;
  if fIndexed then
  begin
    Progress.BytesRead := Progress.TotalBytes;
    Progress.Keyframes := fCount;
    Exit(lsOk);
  end;
  if not fIndexing or (MaxEvents < 1) then
    Exit(lsInvalid);
  Result := lsAgain;
  fIndexStep := True;
  try
    for I := 1 to MaxEvents do
    begin
      P := CurrentPosition;
      Result := NextEvent(E);
      if Result <> lsOk then
        Break;
      case E.Kind of
        rkEpoch:
        begin
          fIndexCursor := Default(TLdRecordPosition);
          fIndexLayout := fIndexCursor;
        end;
        rkCursor: fIndexCursor := P;
        rkLayout: fIndexLayout := P;
        rkFrame: if E.Encoded.KeyFrame then
          begin
            if fCount >= MaxCheckpoints then
            begin
              Result := Reject('Too many indexed keyframes', lsFull);
              Break;
            end;
            if fCount = Length(fCheckpoints) then
            begin
              Capacity := Length(fCheckpoints) * 2;
              if Capacity < 256 then
                Capacity := 256;
              if Capacity > MaxCheckpoints then
                Capacity := MaxCheckpoints;
              SetLength(fCheckpoints, Capacity);
            end;
            fCheckpoints[fCount].Pos := P;
            fCheckpoints[fCount].CursorPos := fIndexCursor;
            fCheckpoints[fCount].LayoutPos := fIndexLayout;
            fCheckpoints[fCount].TimeMs := E.TimeMs;
            Inc(fCount);
          end;
      end;
      Result := lsAgain;
    end;
    Progress.BytesRead := fStream.Position;
    Progress.Keyframes := fCount;
    if (Result = lsClosed) and fDone then
    begin
      SetLength(fCheckpoints, fCount);
      fIndexed := True;
      Result := lsOk;
    end;
  except
    on E1: Exception do
      Result := Reject('Index: ' + E1.ClassName + ': ' + E1.Message);
  end;
  fIndexStep := False;
  if Result <> lsAgain then
  begin
    fIndexing := False;
    Rewind;
    if not fIndexed then
    begin
      fCheckpoints := nil;
      fCount := 0;
      fDuration := 0;
    end;
  end;
end;

function TLdReader.BuildIndex: TLdStatus;
var
  P: TLdIndexProgress;
begin
  Result := BeginIndex;
  while Result = lsAgain do
    Result := StepIndex(256, P);
end;

function TLdReader.IndexContext(const Digest: ILdRecordingDigest; out C: RawByteString): TLdStatus;
var
  Save: Int64;
  Hash: RawByteString;
begin
  C := '';
  if (Digest = nil) or fIndexing or (fVersion <> 2) then
    Exit(lsUnsupported);
  Save := fStream.Position;
  try
    fStream.Position := 0;
    Result := Digest.HashStream(fStream, Hash);
    if Result <> lsOk then
      Exit;
    if (Length(Hash) <> 32) or (fStream.Position <> fStream.Size) then
      Exit(lsInvalid);
    C := 'LazDesk index v1:' + fHeader + Hash;
  finally
    fStream.Position := Save;
  end;
end;

function TLdReader.ExportIndex(const Digest: ILdRecordingDigest; const Protector: ILdProtector;
  out Cache: RawByteString): TLdStatus;
var
  C, B: RawByteString;
  I, At: Integer;
  procedure PutPosition(const P: TLdRecordPosition);
  begin
    Put64(B, At, QWord(P.Offset));
    Put64(B, At + 8, P.Ordinal);
    Inc(At, 16);
  end;
begin
  Cache := '';
  if (Protector = nil) or not fIndexed then
    Exit(lsInvalid);
  Result := IndexContext(Digest, C);
  if Result <> lsOk then
    Exit;
  SetLength(B, 16 + 56 * fCount);
  B[1] := 'L';
  B[2] := 'D';
  B[3] := 'I';
  B[4] := 'D';
  B[5] := 'X';
  B[6] := '0';
  B[7] := '0';
  B[8] := '1';
  Put64(B, 9, fDuration);
  At := 17;
  for I := 0 to fCount - 1 do
  begin
    PutPosition(fCheckpoints[I].Pos);
    PutPosition(fCheckpoints[I].CursorPos);
    PutPosition(fCheckpoints[I].LayoutPos);
    Put64(B, At, fCheckpoints[I].TimeMs);
    Inc(At, 8);
  end;
  Result := Protector.Seal(B, C, Cache);
end;

function TLdReader.ImportIndex(const Cache: RawByteString; const Digest: ILdRecordingDigest;
  const Protector: ILdProtector): TLdStatus;
var
  C, B: RawByteString;
  I, N, At: Integer;
  Duration: QWord;
  Work: TLdCheckpoints;
  function ReadPosition(out P: TLdRecordPosition): Boolean;
  var
    Offset: QWord;
  begin
    Offset := Get64(B, At);
    P.Ordinal := Get64(B, At + 8);
    Inc(At, 16);
    Result := (Offset <= QWord(High(Int64))) and
      (((Offset = 0) and (P.Ordinal = 0)) or
      ((Offset >= HeaderSize) and (Offset < QWord(fStream.Size)) and (P.Ordinal < QWord(fStream.Size))));
    if Result then
      P.Offset := Int64(Offset);
  end;
  function MetadataBefore(const P, Base: TLdRecordPosition): Boolean;
  begin
    Result := (P.Offset = 0) or ((P.Offset < Base.Offset) and (P.Ordinal < Base.Ordinal));
  end;
begin
  if (Protector = nil) or (Length(Cache) < 1) or
    (Length(Cache) > 16 + 56 * MaxCheckpoints + 4096) then
      Exit(lsInvalid);
  Result := IndexContext(Digest, C);
  if Result <> lsOk then
    Exit;
  Result := Protector.Open(Cache, C, B);
  if Result <> lsOk then
    Exit;
  if (Length(B) < 16) or (Copy(B, 1, 8) <> 'LDIDX001') or
    (((Length(B) - 16) mod 56) <> 0) then
      Exit(lsInvalid);
  N := (Length(B) - 16) div 56;
  if N > MaxCheckpoints then
    Exit(lsFull);
  Duration := Get64(B, 9);
  At := 17;
  SetLength(Work, N);
  for I := 0 to N - 1 do
  begin
    if not ReadPosition(Work[I].Pos) or not ReadPosition(Work[I].CursorPos) or
      not ReadPosition(Work[I].LayoutPos) or (Work[I].Pos.Offset = 0) or
      not MetadataBefore(Work[I].CursorPos, Work[I].Pos) or
      not MetadataBefore(Work[I].LayoutPos, Work[I].Pos) then
        Exit(lsInvalid);
    Work[I].TimeMs := Get64(B, At);
    Inc(At, 8);
    if (Work[I].TimeMs > Duration) or ((I > 0) and
      ((Work[I].TimeMs < Work[I - 1].TimeMs) or (Work[I].Pos.Offset <= Work[I - 1].Pos.Offset) or
       (Work[I].Pos.Ordinal <= Work[I - 1].Pos.Ordinal))) then Exit(lsInvalid);
  end;
  // Work is authenticated and bound to the exact file; commit atomically.
  fCheckpoints := Work;
  fCount := N;
  fDuration := Duration;
  fIndexed := True;
  Rewind;
  Result := lsOk;
end;

function TLdReader.DurationMs: QWord;
begin
  Result := fDuration;
end;

function TLdReader.FormatVersion: Integer;
begin
  Result := fVersion;
end;

function TLdReader.ReadAt(const Pos: TLdRecordPosition; out Event: TLdRecordEvent): TLdStatus;
var
  B: RawByteString;
begin
  Event := Default(TLdRecordEvent);
  try
    fStream.Position := Pos.Offset;
    fIndex := Pos.Ordinal;
    Result := ReadBlock(B);
    if (Result = lsOk) and not UnpackEvent(B, Event) then
      Result := lsInvalid;
  except
    Result := lsInvalid;
  end;
end;

function TLdReader.SeekFrame(TimeMs: QWord; out Cursor: TLdCursor;
  out Layout: TLdDisplayLayout): TLdStatus;
var
  L, H, M, Best: Integer;
  E: TLdRecordEvent;
  C: TLdCheckpoint;
begin
  Cursor := Default(TLdCursor);
  Layout := Default(TLdDisplayLayout);
  Result := BuildIndex;
  if Result <> lsOk then
    Exit;
  Rewind;
  L := 0;
  H := fCount - 1;
  Best := -1;
  while L <= H do
  begin
    M := L + (H - L) div 2;
    if fCheckpoints[M].TimeMs <= TimeMs then
    begin
      Best := M;
      L := M + 1;
    end
    else
      H := M - 1;
  end;
  if Best < 0 then
    Exit(lsOk);
  C := fCheckpoints[Best];
  if C.CursorPos.Offset <> 0 then
  begin
    Result := ReadAt(C.CursorPos, E);
    if (Result <> lsOk) or (E.Kind <> rkCursor) then
    begin
      fFailed := True;
      Exit(lsInvalid);
    end;
    Cursor := E.Cursor;
  end;
  if C.LayoutPos.Offset <> 0 then
  begin
    Result := ReadAt(C.LayoutPos, E);
    if (Result <> lsOk) or (E.Kind <> rkLayout) then
    begin
      fFailed := True;
      Exit(lsInvalid);
    end;
    Layout := E.Layout;
  end;
  fStream.Position := C.Pos.Offset;
  fIndex := C.Pos.Ordinal;
  fLastTime := C.TimeMs;
  Result := lsOk;
end;

constructor TLdRecordingPlayback.Create(const Reader: ILdSessionRecordingReader);
begin
  inherited Create;
  if Reader = nil then
    raise ELazDesk.Create('Missing recording reader');
  fReader := Reader;
  ClearState;
end;

procedure TLdRecordingPlayback.ClearState;
begin
  fDecoder := nil;
  fCompositor := nil;
  fFrame := Default(TLdFrame);
  fCursor := Default(TLdCursor);
  fLayout := Default(TLdDisplayLayout);
  fPending := Default(TLdRecordEvent);
  fLast := Default(TLdRecordEvent);
  fHavePending := False;
  fEnded := False;
  fPosition := 0;
  fError := lsOk;
end;

function TLdRecordingPlayback.Apply(const Event: TLdRecordEvent): TLdStatus;
begin
  Result := lsOk;
  try
    case Event.Kind of
      rkFrame:
        begin
          if (fDecoder = nil) or (fDecoder.Codec <> Event.Encoded.Codec) then
            fDecoder := CreateDecoder(Event.Encoded.Codec);
          Result := fDecoder.Decode(Event.Encoded, fFrame);
          fCompositor := nil;
          if (Result = lsOk) and (not ValidFrame(fFrame) or
             ((fLayout.Width <> 0) and ((fLayout.Width <> fFrame.Info.Width) or
               (fLayout.Height <> fFrame.Info.Height)))) then
            Result := lsInvalid;
        end;
      rkDelta:
        begin
          if (fDecoder = nil) or not ValidFrame(fFrame) then
            Exit(lsInvalid);
          if fCompositor = nil then
          begin
            fCompositor := CreatePooledCompositor;
            Result := fCompositor.Reset(fFrame);
          end;
          if Result = lsOk then
            Result := ApplyEncodedDelta(Event.Delta, fDecoder, fCompositor);
          if (Result = lsOk) and not fCompositor.Snapshot(fFrame) then
            Result := lsInvalid;
        end;
      rkCursor: fCursor := Event.Cursor;
      rkLayout:
        begin
          if ValidFrame(fFrame) and ((Event.Layout.Width <> fFrame.Info.Width) or
            (Event.Layout.Height <> fFrame.Info.Height)) then
            Exit(lsInvalid);
          fLayout := Event.Layout;
        end;
      rkEpoch:
        begin
          fDecoder := nil;
          fCompositor := nil;
          fFrame := Default(TLdFrame);
          fCursor := Default(TLdCursor);
          fLayout := Default(TLdDisplayLayout);
        end;
    end;
  except
    Result := lsFailed;
  end;
end;

function TLdRecordingPlayback.Peek: TLdStatus;
begin
  if fError <> lsOk then
    Exit(fError);
  if fEnded then
    Exit(lsClosed);
  if fHavePending then
    Exit(lsOk);
  Result := fReader.NextEvent(fPending);
  if Result = lsOk then
    fHavePending := True
  else if Result = lsClosed then
    fEnded := True
  else
    fError := Result;
end;

function TLdRecordingPlayback.Step(out Event: TLdRecordEvent): TLdStatus;
begin
  Event := Default(TLdRecordEvent);
  Result := Peek;
  if Result <> lsOk then
    Exit;
  Event := fPending;
  fHavePending := False;
  fPending := Default(TLdRecordEvent);
  Result := Apply(Event);
  if Result = lsOk then
  begin
    fLast := Event;
    fPosition := Event.TimeMs;
    if Assigned(fOnEvent) then
      fOnEvent(Event);
  end
  else
    fError := Result;
end;

function TLdRecordingPlayback.AdvanceTo(TimeMs: QWord): TLdStatus;
var
  E: TLdRecordEvent;
begin
  if TimeMs < fPosition then
    Exit(Seek(TimeMs));
  repeat
    Result := Peek;
    if Result = lsClosed then
    begin
      fPosition := TimeMs;
      if TimeMs < fReader.DurationMs then
        Exit(lsOk);
      fPosition := fReader.DurationMs;
      Exit;
    end;
    if Result <> lsOk then
      Exit;
    if fPending.TimeMs > TimeMs then
    begin
      fPosition := TimeMs;
      Exit(lsOk);
    end;
    Result := Step(E);
    if Result <> lsOk then
      Exit;
  until False;
end;

function TLdRecordingPlayback.Seek(TimeMs: QWord): TLdStatus;
begin
  ClearState;
  Result := fReader.SeekFrame(TimeMs, fCursor, fLayout);
  if Result <> lsOk then
  begin
    fError := Result;
    Exit;
  end;
  Result := AdvanceTo(TimeMs);
end;

constructor TLdPlayer.Create(const Reader: ILdRecordingReader);
var
  R: ILdSessionRecordingReader;
begin
  inherited Create;
  if Reader = nil then
    raise ELazDesk.Create('Missing recording');
  fReader := Reader;
  if Supports(Reader, ILdSessionRecordingReader, R) then
    fPlayback := TLdRecordingPlayback.Create(R);
end;

destructor TLdPlayer.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TLdPlayer.Next(out Frame: TLdFrame): TLdStatus;
var
  E: TLdEncoded;
  Event: TLdRecordEvent;
begin
  Frame := Default(TLdFrame);
  if fReader = nil then
    Exit(lsClosed);
  if fPlayback <> nil then
  begin
    repeat
      Result := fPlayback.Step(Event);
      if Result <> lsOk then
        Exit;
    until Event.Kind in [rkFrame, rkDelta];
    Frame := fPlayback.Frame;
    Exit(lsOk);
  end;
  Result := fReader.Next(E);
  if Result <> lsOk then
    Exit;
  if (fDecoder = nil) or (fDecoder.Codec <> E.Codec) then
    fDecoder := CreateDecoder(E.Codec);
  Result := fDecoder.Decode(E, Frame);
end;

function TLdPlayer.Backend: string;
begin
  Result := 'recording';
end;

function TLdPlayer.Capabilities: TLdCapabilities;
begin
  Result := [capCapture, capMultiInstance];
end;

procedure TLdPlayer.Close;
begin
  FreeAndNil(fPlayback);
  fDecoder := nil;
  fReader := nil;
end;

function CreateRecordingWriter(const FileName: string; const Protector: ILdProtector;
  const FileContext: RawByteString): ILdRecordingWriter;
begin
  Result := TLdWriter.Create(FileName, Protector, FileContext, 2, []);
end;

function CreateLegacyRecordingWriter(const FileName: string; const Protector: ILdProtector;
  const FileContext: RawByteString): ILdRecordingWriter;
begin
  Result := TLdWriter.Create(FileName, Protector, FileContext, 1, []);
end;

function CreateSessionRecordingWriter(const FileName: string; Tracks: TLdRecordTracks;
  const Protector: ILdProtector; const FileContext: RawByteString): ILdSessionRecordingWriter;
begin
  Result := TLdWriter.Create(FileName, Protector, FileContext, 2, Tracks);
end;

function OpenRecording(const FileName: string; const Protector: ILdProtector): ILdRecordingReader;
begin
  Result := TLdReader.Create(FileName, Protector);
end;

function OpenSessionRecording(const FileName: string;
  const Protector: ILdProtector): ILdSessionRecordingReader;
begin
  Result := TLdReader.Create(FileName, Protector);
end;

function CreateRecordingCapture(const Reader: ILdRecordingReader): ILdCapture;
begin
  Result := TLdPlayer.Create(Reader);
end;

end.
