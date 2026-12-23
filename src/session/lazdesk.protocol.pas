unit lazdesk.protocol;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.input,
  lazdesk.serialization;

type
  /// Wire message identifiers for authentication, video, control and session metadata.
  TLdMessageKind = (mkHello, mkAccepted, mkFrame, mkInput, mkResetInput, mkHeartbeat,
    mkClipboardRead, mkClipboardWrite, mkClipboardReply, mkFrameAck, mkClose, mkDelta, mkCursor,
    mkTextRequest, mkTextReceipt, mkFrameNack, mkVideoFragment, mkVideoProgress,
    mkDesktopEpoch, mkDisplayLayout, mkControlRequest, mkControlState,
    mkShortcutRequest, mkShortcutReceipt, mkStreamState, mkPing, mkPong, mkFramePresented, mkFrameSet, mkDisplayFrame, mkDisplaySubscription,
    mkMoveDelta);

  /// Public stream settings only. No desktop identifiers, credentials or other peers.
  TLdStreamInfo = record
    Available, Adaptive, Delta, SeparateCursor, IncludeCursor: Boolean;
    ParallelFullFrames, IndependentDisplays, AsyncEncoding, AsyncCapture: Boolean;
    DeltaPolicy, DeltaEstimatePercent, VideoKbps, MaxVideoAgeMs: Integer;
    FPS, EffectiveFPS, Quality, JpegThreads, TileSize, MaxFramesInFlight: Integer;
  end;

  /// Decoded protocol envelope with its message kind and payload.
  TLdMessage = record
    Kind: TLdMessageKind;
    Data: RawByteString;
  end;

  /// Codec for LazDesk message envelopes, separate from transport and media codecs.
  ILdProtocol = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1F}']
    /// Build a protocol envelope for a message kind and bounded payload.
    function Pack(Kind: TLdMessageKind;
      const Data: RawByteString): RawByteString;
    /// Validate an envelope and extract the message kind and payload.
    function Unpack(const Data: RawByteString; out Msg: TLdMessage): Boolean;
  end;

/// Encode the video configuration reported by the host.
function PackStreamInfo(const V: TLdStreamInfo): RawByteString;
/// Validate the server's settings without using them to allocate buffers.
function UnpackStreamInfo(const S: RawByteString; out V: TLdStreamInfo): Boolean;
/// Create the default LazDesk wire-protocol implementation.
function CreateProtocol: ILdProtocol;
/// Serialize a validated input event.
function PackInput(const E: TLdInputEvent): RawByteString;
/// Parse and validate a serialized input event.
function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
/// Parse a fixed-size, nonzero ping/pong correlation ID. No remote clocks.
function UnpackProbe(const S: RawByteString; out ID: QWord): Boolean;
/// Serialize a frame sequence acknowledgement.
function PackAck(Seq: QWord): RawByteString;
/// Decode a frame sequence acknowledgement.
function UnpackAck(const S: RawByteString; out Seq: QWord): Boolean;
/// Serialize a text injection result and its request identifier.
function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
/// Parse and validate a text injection receipt.
function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;

/// Serialize a shortcut key sequence and request identifier.
function PackShortcutKeys(const Keys: array of Word): RawByteString;
/// Parse and validate the shortcut request and its key sequence.
function UnpackShortcutKeys(const Data: RawByteString; out Keys: TLdShortcutKeys): Boolean;
/// Serialize a shortcut result and request identifier.
function PackShortcutReceipt(const Receipt: TLdShortcutReceipt): RawByteString;
/// Parse and validate a shortcut receipt.
function UnpackShortcutReceipt(const Data: RawByteString; out Receipt: TLdShortcutReceipt): Boolean;

/// Serialize a validated display layout for protocol transmission.
function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
/// Parse and validate a received display layout.
function UnpackDisplayLayout(const S: RawByteString;
  out L: TLdDisplayLayout): Boolean;

implementation

type
  TLdProtocol = class(TInterfacedObject, ILdProtocol)
  public
    function Pack(Kind: TLdMessageKind; const Data: RawByteString): RawByteString;
    function Unpack(const Data: RawByteString; out Msg: TLdMessage): Boolean;
  end;

function PackStreamInfo(const V: TLdStreamInfo): RawByteString;
begin
  SetLength(Result,21);
  Result[1] := AnsiChar(Ord(V.Adaptive) or Ord(V.Delta) shl 1 or
    Ord(V.SeparateCursor) shl 2 or Ord(V.IncludeCursor) shl 3 or
    Ord(V.ParallelFullFrames) shl 4 or Ord(V.IndependentDisplays) shl 5 or
    Ord(V.AsyncEncoding) shl 6 or Ord(V.AsyncCapture) shl 7);
  Result[2] := AnsiChar(V.FPS);
  Result[3] := AnsiChar(V.EffectiveFPS);
  Result[4] := AnsiChar(V.Quality);
  Result[5] := AnsiChar(V.JpegThreads);
  Put32(Result,6,V.TileSize);
  Result[10] := AnsiChar(V.MaxFramesInFlight);
  Result[11] := AnsiChar(V.DeltaPolicy);
  Result[12] := AnsiChar(V.DeltaEstimatePercent);
  Put32(Result,13,V.VideoKbps);
  Put32(Result,17,V.MaxVideoAgeMs);
  Result[21] := #0; // reserved
end;

function UnpackStreamInfo(const S: RawByteString; out V: TLdStreamInfo): Boolean;
var
  Flags: Byte;
  Size: Cardinal;
begin
  V := Default(TLdStreamInfo);
  if (Length(S) <> 21) or (S[21] <> #0) then Exit(False);
  V.MaxFramesInFlight := Ord(S[10]);
  if not (V.MaxFramesInFlight in [1..LDMaxFramesInFlight]) then Exit(False);
  Flags := Ord(S[1]);
  Size := Get32(S,6);
  if (Size < 64) or (Size > 1024) then Exit(False);
  V.TileSize := Size;
  V.Adaptive := Flags and 1 <> 0;
  V.Delta := Flags and 2 <> 0;
  V.SeparateCursor := Flags and 4 <> 0;
  V.IncludeCursor := Flags and 8 <> 0;
  V.ParallelFullFrames := Flags and 16 <> 0;
  V.IndependentDisplays := Flags and 32 <> 0;
  V.AsyncEncoding := Flags and 64 <> 0;
  V.AsyncCapture := Flags and 128 <> 0;
  V.DeltaPolicy := Ord(S[11]);
  V.DeltaEstimatePercent := Ord(S[12]);
  if (V.DeltaPolicy > 2) or not (V.DeltaEstimatePercent in [1..100]) or
    (Get32(S,13) > 1000000) or (Get32(S,17) < 50) or (Get32(S,17) > 5000) then Exit(False);
  V.VideoKbps := Get32(S,13);
  V.MaxVideoAgeMs := Get32(S,17);
  V.FPS := Ord(S[2]);
  V.EffectiveFPS := Ord(S[3]);
  V.Quality := Ord(S[4]);
  V.JpegThreads := Ord(S[5]);
  Result := (V.FPS in [1..60]) and (V.EffectiveFPS >= 1) and
    (V.EffectiveFPS <= V.FPS) and (V.Quality in [1..100]) and
    (V.JpegThreads in [1..8]) and (not V.SeparateCursor or V.IncludeCursor);
  V.Available := Result;
end;

function TLdProtocol.Pack(Kind: TLdMessageKind; const Data: RawByteString): RawByteString;
begin
  Result := '';
  if Length(Data) > LDMaxPayload - 8 then
    Exit;
  SetLength(Result, 8 + Length(Data));
  Result[1] := 'L';
  Result[2] := 'D';
  Result[3] := AnsiChar(LDVersion);
  Result[4] := AnsiChar(Ord(Kind));
  Put32(Result, 5, Length(Data));
  if Data <> '' then
    Move(Data[1], Result[9], Length(Data));
end;

function TLdProtocol.Unpack(const Data: RawByteString; out Msg: TLdMessage): Boolean;
begin
  Msg := Default(TLdMessage);
  Result := False;
  if (Length(Data) < 8) or (Length(Data) > LDMaxPayload) then
    Exit;
  if (Data[1] <> 'L') or (Data[2] <> 'D') or (Ord(Data[3]) <> LDVersion) or
    (Ord(Data[4]) > Ord(High(TLdMessageKind))) or (Get32(Data, 5) <> Cardinal(Length(Data) -
    8)) then
    Exit;
  Msg.Kind := TLdMessageKind(Ord(Data[4]));
  Msg.Data := Copy(Data, 9, Length(Data) - 8);
  Result := True;
end;

function CreateProtocol: ILdProtocol;
begin
  Result := TLdProtocol.Create;
end;

function PackAck(Seq: QWord): RawByteString;
begin
  SetLength(Result, 8);
  Put64(Result, 1, Seq);
end;

function UnpackAck(const S: RawByteString; out Seq: QWord): Boolean;
begin
  Seq := 0;
  Result := Length(S) = 8;
  if Result then
    Seq := Get64(S, 1);
end;

function UnpackProbe(const S: RawByteString; out ID: QWord): Boolean;
begin
  Result := UnpackAck(S, ID) and (ID <> 0);
end;

function PackInput(const E: TLdInputEvent): RawByteString;
begin
  Result := lazdesk.serialization.PackInput(E);
end;

function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
begin
  Result := lazdesk.serialization.UnpackInput(S, E);
end;

function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
begin
  Result := lazdesk.serialization.PackTextReceipt(Receipt);
end;

function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;
begin
  Result := lazdesk.serialization.UnpackTextReceipt(S, Receipt);
end;

function PackShortcutKeys(const Keys: array of Word): RawByteString;
var
  Events: TLdInputEvents;
  I: Integer;
begin
  Result := '';
  if not BuildShortcut(Keys, Events) then
    Exit;
  SetLength(Result, Length(Keys));
  for I := 0 to High(Keys) do
    Result[I + 1] := AnsiChar(Keys[I]);
end;

function UnpackShortcutKeys(const Data: RawByteString; out Keys: TLdShortcutKeys): Boolean;
var
  I: Integer;
  Events: TLdInputEvents;
begin
  Keys := nil;
  if (Length(Data) < 1) or (Length(Data) > LDMaxShortcutKeys) then
    Exit(False);
  SetLength(Keys, Length(Data));
  for I := 0 to High(Keys) do
    Keys[I] := Ord(Data[I + 1]);
  Result := BuildShortcut(Keys, Events);
  if not Result then
    Keys := nil;
end;

function PackShortcutReceipt(const Receipt: TLdShortcutReceipt): RawByteString;
var
  R: TLdTextReceipt;
begin
  Result := '';
  if (Receipt.Requested < 2) or (Receipt.Requested > 2 * LDMaxShortcutKeys) or
     Odd(Receipt.Requested) then
       Exit;
  R.RequestId := Receipt.RequestId;
  R.Requested := Receipt.Requested;
  R.Injected := Receipt.Applied;
  R.Status := Receipt.Status;
  Result := lazdesk.serialization.PackTextReceipt(R);
end;

function UnpackShortcutReceipt(const Data: RawByteString; out Receipt: TLdShortcutReceipt): Boolean;
var
  R: TLdTextReceipt;
begin
  Receipt := Default(TLdShortcutReceipt);
  Result := lazdesk.serialization.UnpackTextReceipt(Data, R) and
    (R.Requested >= 2) and (R.Requested <= 2 * LDMaxShortcutKeys) and not Odd(R.Requested);
  if Result then
  begin
    Receipt.RequestId := R.RequestId;
    Receipt.Requested := R.Requested;
    Receipt.Applied := R.Injected;
    Receipt.Status := R.Status;
  end;
end;

function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
begin
  Result := lazdesk.serialization.PackDisplayLayout(L);
end;

function UnpackDisplayLayout(const S: RawByteString; out L: TLdDisplayLayout): Boolean;
begin
  Result := lazdesk.serialization.UnpackDisplayLayout(S, L);
end;

end.
