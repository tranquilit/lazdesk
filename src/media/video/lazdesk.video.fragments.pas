unit lazdesk.video.fragments;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.protocol;

const
  /// Preferred maximum fragment payload size in bytes.
  LDVideoChunk = 512 * 1024;
  /// Maximum number of fragment-sized credits outstanding.
  LDVideoWindow = 3;
  /// Byte size of the video fragment metadata preceding its payload.
  LDVideoFragmentHeader = 17;
  /// Maximum logical video body size accepted by the fragment machinery.
  LDMaxVideoBody = 16 * 1024 * 1024;

type
  /// One entry in the ordered per-peer window. Credits are acknowledged
  // bytes copied into the reassembly buffer, NOT successfully decoded frames.
  TLdVideoTransfer = record
    Kind: TLdMessageKind;
    Sequence: QWord;
    Data: RawByteString;
    ChunkSize, Sent, Acked: Integer;
  end;

  /// Receive-side state for one logical video body and its received byte count.
  TLdVideoAssembly = record
    Kind: TLdMessageKind;
    Sequence: QWord;
    Data: RawByteString;
    Received: Integer;
  end;

/// Validate a logical frame/delta body and initialize bounded fragment transfer state.
function BeginVideoTransfer(Kind: TLdMessageKind; Sequence: QWord;
  const Data: RawByteString; MaxMessage: Integer; out T: TLdVideoTransfer): TLdStatus;
/// A retry is identical. Advance Sent only after transport acceptance.
function NextVideoFragment(const T: TLdVideoTransfer;
  out Body: RawByteString; out NextOffset: Integer): TLdStatus;
/// Validate a fragment-progress acknowledgement and advance acknowledged bytes.
function AcceptVideoProgress(var T: TLdVideoTransfer; const Body: RawByteString): Boolean;
/// Report whether the logical transfer has completed its fragment acknowledgements.
function VideoTransferComplete(const T: TLdVideoTransfer): Boolean;
/// The caller validates the sequence against its session before allocating.
function VideoFragmentSequence(const Body: RawByteString; out Sequence: QWord): Boolean;
/// Validate and append an ordered fragment, returning progress and any completed message.
function ReceiveVideoFragment(var A: TLdVideoAssembly; const Body: RawByteString;
  out Complete: TLdMessage; out Progress: RawByteString): TLdStatus;

implementation

uses
  Math,
  lazdesk.serialization;

function LogicalSequence(Kind: TLdMessageKind; const Data: RawByteString;
  out Sequence: QWord): Boolean;
begin
  Sequence := 0;
  Result := False;
  case Kind of
    mkFrame:
      if Length(Data) > 35 then
        Sequence := Get64(Data, 16);
    mkDelta, mkFrameSet, mkDisplayFrame, mkMoveDelta:
      if Length(Data) > 28 then
        Sequence := Get64(Data, 9);
  end;
  Result := Sequence <> 0;
end;

function BeginVideoTransfer(Kind: TLdMessageKind; Sequence: QWord;
  const Data: RawByteString; MaxMessage: Integer; out T: TLdVideoTransfer): TLdStatus;
var
  Actual: QWord;
begin
  T := Default(TLdVideoTransfer);
  if (MaxMessage <= LDVideoFragmentHeader + 8) or
     (Length(Data) > LDMaxVideoBody) or
     ((Kind in [mkDelta,mkFrameSet,mkDisplayFrame,mkMoveDelta]) and (Length(Data) > LDMaxPayload - 8)) or
     not LogicalSequence(Kind, Data, Actual) or (Actual <> Sequence) then
    Exit(lsInvalid);
  T.Kind := Kind;
  T.Sequence := Sequence;
  T.Data := Data;
  T.ChunkSize := Min(LDVideoChunk, Min(MaxMessage, LDMaxPayload) -
    8 - LDVideoFragmentHeader);
  Result := lsOk;
end;

function NextVideoFragment(const T: TLdVideoTransfer;
  out Body: RawByteString; out NextOffset: Integer): TLdStatus;
var
  N: Integer;
begin
  Body := '';
  NextOffset := T.Sent;
  if (T.Data = '') or (T.ChunkSize < 1) then
    Exit(lsInvalid);
  if (T.Sent >= Length(T.Data)) or
     (T.Sent - T.Acked >= LDVideoWindow * T.ChunkSize) then
    Exit(lsAgain);
  N := Integer(Length(T.Data)) - T.Sent;
  if N > T.ChunkSize then N := T.ChunkSize;
  SetLength(Body, LDVideoFragmentHeader + N);
  Body[1] := AnsiChar(Ord(T.Kind));
  Put64(Body, 2, T.Sequence);
  Put32(Body, 10, Length(T.Data));
  Put32(Body, 14, T.Sent);
  Move(T.Data[T.Sent + 1], Body[LDVideoFragmentHeader + 1], N);
  NextOffset := T.Sent + N;
  Result := lsOk;
end;

function AcceptVideoProgress(var T: TLdVideoTransfer; const Body: RawByteString): Boolean;
var
  NextOffset: Cardinal;
begin
  Result := False;
  if (T.Data = '') or (Length(Body) <> 12) or
     (Get64(Body, 1) <> T.Sequence) then
    Exit;
  NextOffset := Get32(Body, 9);
  // Exactly the next sent fragment boundary. Duplicates, future credits
  // and sequence mismatches cannot advance the sender's window.
  if (NextOffset <> Cardinal(Min(T.Acked + T.ChunkSize, Integer(Length(T.Data))))) or
     (NextOffset > Cardinal(T.Sent)) or (NextOffset <= Cardinal(T.Acked)) then
    Exit;
  T.Acked := NextOffset;
  Result := True;
end;

function VideoTransferComplete(const T: TLdVideoTransfer): Boolean;
begin
  Result := (T.Data <> '') and (T.Acked = Length(T.Data));
end;

function VideoFragmentSequence(const Body: RawByteString; out Sequence: QWord): Boolean;
begin
  Sequence := 0;
  if (Length(Body) <= LDVideoFragmentHeader) or
     (Length(Body) > LDVideoFragmentHeader + LDVideoChunk) then
    Exit(False);
  Sequence := Get64(Body, 2);
  Result := Sequence <> 0;
end;

function ReceiveVideoFragment(var A: TLdVideoAssembly; const Body: RawByteString;
  out Complete: TLdMessage; out Progress: RawByteString): TLdStatus;
var
  Seq, Actual: QWord;
  Total, Offset: Cardinal;
  N: Integer;
  Kind: TLdMessageKind;
begin
  Complete := Default(TLdMessage);
  Progress := '';
  if not VideoFragmentSequence(Body, Seq) or
     not (Ord(Body[1]) in [Ord(mkFrame), Ord(mkDelta), Ord(mkFrameSet), Ord(mkDisplayFrame),
       Ord(mkMoveDelta)]) then
    Exit(lsInvalid);
  Kind := TLdMessageKind(Ord(Body[1]));
  Total := Get32(Body, 10);
  Offset := Get32(Body, 14);
  N := Length(Body) - LDVideoFragmentHeader;
  if (Total < 29) or (Total > LDMaxVideoBody) or
     ((Kind = mkFrame) and (Total <= 35)) or
     ((Kind in [mkDelta,mkFrameSet,mkDisplayFrame,mkMoveDelta]) and (Total > LDMaxPayload - 8)) or
     (Offset >= Total) or (Cardinal(N) > Total - Offset) then
    Exit(lsInvalid);
  if A.Data = '' then
  begin
    if Offset <> 0 then
      Exit(lsInvalid);
    A.Kind := Kind;
    A.Sequence := Seq;
    A.Received := 0;
    SetLength(A.Data, Total);
  end;
  if (A.Sequence <> Seq) or (A.Kind <> Kind) or
     (Length(A.Data) <> Total) or (A.Received <> Offset) then
    Exit(lsInvalid);
  Move(Body[LDVideoFragmentHeader + 1], A.Data[A.Received + 1], N);
  Inc(A.Received, N);
  if A.Received = Length(A.Data) then
  begin
    if not LogicalSequence(A.Kind, A.Data, Actual) or (Actual <> Seq) then
      Exit(lsInvalid);
    Complete.Kind := A.Kind;
    Complete.Data := A.Data;
    A := Default(TLdVideoAssembly);
    Offset := Total;
    Result := lsOk;
  end
  else
  begin
    Offset := A.Received;
    Result := lsAgain;
  end;
  SetLength(Progress, 12);
  Put64(Progress, 1, Seq);
  Put32(Progress, 9, Offset);
end;

end.
