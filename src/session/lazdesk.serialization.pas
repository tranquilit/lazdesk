unit lazdesk.serialization;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.cursor,
  lazdesk.input;

const
  /// Upper bound for serialized encoded-frame payloads.
  LdMaxEncoded = LDMaxEncodedBytes;  // raw/RLE record bound, separate from network
/// Write a 32-bit little-endian value at a one-based buffer position; caller checks capacity.
procedure Put32(var S: RawByteString; P: Integer; V: Cardinal);
/// Write a 64-bit little-endian value at a one-based buffer position; caller checks capacity.
procedure Put64(var S: RawByteString; P: Integer; V: QWord);
/// Read a 32-bit little-endian value at a one-based buffer position; caller checks bounds.
function Get32(const S: RawByteString; P: Integer): Cardinal;
/// Read a 64-bit little-endian value at a one-based buffer position; caller checks bounds.
function Get64(const S: RawByteString; P: Integer): QWord;
/// Serialize frame metadata and encoded frame bytes.
function PackEncoded(const E: TLdEncoded): RawByteString;
/// Parse and validate an encoded frame representation.
function UnpackEncoded(const S: RawByteString; out E: TLdEncoded): Boolean;
/// Serialize a differential update including its base and encoded regions.
function PackDelta(const U: TLdEncodedUpdate; Absolute: Boolean = False): RawByteString;
/// Parse and validate the regions and metadata of a differential update.
function UnpackDelta(const S: RawByteString; out U: TLdEncodedUpdate;
  Absolute: Boolean = False): Boolean;
/// Serialize a differential update whose moves precede its regions, if any.
function PackMoveDelta(const U: TLdEncodedUpdate): RawByteString;
/// Parse and validate an update with moves; there is at least one.
function UnpackMoveDelta(const S: RawByteString; out U: TLdEncodedUpdate): Boolean;
/// Serialize a validated cursor state and optional shape.
function PackCursor(const C: TLdCursor): RawByteString;
/// Parse and validate serialized cursor metadata and shape bytes.
function UnpackCursor(const S: RawByteString; out C: TLdCursor): Boolean;

/// Serialize a validated input event.
function PackInput(const E: TLdInputEvent): RawByteString;
/// Parse and validate a serialized input event.
function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
/// Serialize a text input receipt.
function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
/// Parse and validate a text input receipt.
function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;

/// Serialize a validated display layout.
function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
/// Parse and validate a serialized display layout.
function UnpackDisplayLayout(const S: RawByteString;
  out L: TLdDisplayLayout): Boolean;

implementation

procedure Put32(var S: RawByteString; P: Integer; V: Cardinal);
var
  I: Integer;
begin
  for I := 0 to 3 do
    S[P + I] := AnsiChar((V shr (8 * I)) and 255);
end;

procedure Put64(var S: RawByteString; P: Integer; V: QWord);
var
  I: Integer;
begin
  for I := 0 to 7 do
    S[P + I] := AnsiChar((V shr (8 * I)) and 255);
end;

function Get32(const S: RawByteString; P: Integer): Cardinal;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to 3 do
    Result := Result or (Cardinal(Ord(S[P + I])) shl (I * 8));
end;

function Get64(const S: RawByteString; P: Integer): QWord;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to 7 do
    Result := Result or (QWord(Ord(S[P + I])) shl (I * 8));
end;

const
  Header = 35;

function EncodedSize(const E: TLdEncoded): Integer;
begin
  Result := 0;
  if (FrameSize(E.Info) = 0) or (Length(E.Data) < 1) or (Length(E.Data) > LdMaxEncoded) then
    Exit;
  Result := Header + Length(E.Data);
end;

procedure WriteEncoded(var S: RawByteString; P: Integer; const E: TLdEncoded);
begin
  S[P] := AnsiChar(Ord(E.Codec));
  S[P + 1] := AnsiChar(Ord(E.Info.Format));
  S[P + 2] := AnsiChar(Ord(E.KeyFrame));
  Put32(S, P + 3, E.Info.Width);
  Put32(S, P + 7, E.Info.Height);
  Put32(S, P + 11, E.Info.Stride);
  Put64(S, P + 15, E.Info.Sequence);
  Put64(S, P + 23, E.Info.TimeMs);
  Put32(S, P + 31, Length(E.Data));
  Move(E.Data[1], S[P + Header], Length(E.Data));
end;

function PackEncoded(const E: TLdEncoded): RawByteString;
var
  N: Integer;
begin
  Result := '';
  N := EncodedSize(E);
  if N = 0 then
    Exit;
  SetLength(Result, N);
  WriteEncoded(Result, 1, E);
end;

function ReadEncoded(const S: RawByteString; P, Size: Integer; out E: TLdEncoded): Boolean;
var
  W, H, B, N: Cardinal;
  I: TLdFrameInfo;
begin
  E := Default(TLdEncoded);
  Result := False;
  if (P < 1) or (Size <= Header) or (Size > Header + LdMaxEncoded) or
    (P > Length(S)) or (Size > Length(S) - P + 1) then
      Exit;
  if (Ord(S[P]) > Ord(High(TLdCodec))) or (Ord(S[P + 1]) > Ord(High(TLdPixelFormat))) or
    (Ord(S[P + 2]) > 1) then
      Exit;
  W := Get32(S, P + 3);
  H := Get32(S, P + 7);
  B := Get32(S, P + 11);
  N := Get32(S, P + 31);
  if (W > LDMaxSide) or (H > LDMaxSide) or (B > LDMaxSide * 4) or
    (N <> Cardinal(Size - Header)) then
      Exit;
  I.Width := W;
  I.Height := H;
  I.Stride := B;
  I.Format := TLdPixelFormat(Ord(S[P + 1]));
  I.Sequence := Get64(S, P + 15);
  I.TimeMs := Get64(S, P + 23);
  if FrameSize(I) = 0 then
    Exit;
  E.Info := I;
  E.Codec := TLdCodec(Ord(S[P]));
  E.KeyFrame := Ord(S[P + 2]) = 1;
  E.Data := Copy(S, P + Header, N);
  Result := True;
end;

function UnpackEncoded(const S: RawByteString; out E: TLdEncoded): Boolean;
begin
  Result := ReadEncoded(S, 1, Length(S), E);
end;
// Body: base/new/time u64, count u32, then x/y/w/h/length u32 and encoded frame.

function PackPatches(const U: TLdEncodedUpdate; Absolute: Boolean; MinPatches: Integer):
  RawByteString;
var
  I, P, N: Integer;
  Total, TotalArea: Int64;
begin
  Result := '';
  if ((U.BaseSequence = 0) <> Absolute) or (U.Sequence <= U.BaseSequence) or
    (Length(U.Patches) < MinPatches) or
    (Length(U.Patches) > LDMaxPatches) then
    Exit;
  Total := 28;
  TotalArea := 0;
  for I := 0 to High(U.Patches) do
    with U.Patches[I] do
    begin
      if not ValidRect(U.Patches[I].Area, LDMaxSide, LDMaxSide) or (Encoded.Info.Width <>
        U.Patches[I].Area.W) or (Encoded.Info.Height <> U.Patches[I].Area.H) or
        (Encoded.Info.Sequence <> U.Sequence) or (Encoded.Info.TimeMs <> U.TimeMs) or
        (Encoded.Codec = lcH264) or not Encoded.KeyFrame then
        Exit;
      Inc(TotalArea, Int64(U.Patches[I].Area.W) * U.Patches[I].Area.H);
      if TotalArea > LDMaxPixels then
        Exit;
      N := EncodedSize(Encoded);
      if N = 0 then
        Exit;
      Inc(Total, 20 + Int64(N));
      if Total > LDMaxPayload - 8 then
        Exit;
    end;
  SetLength(Result, Total);
  Put64(Result, 1, U.BaseSequence);
  Put64(Result, 9, U.Sequence);
  Put64(Result, 17, U.TimeMs);
  Put32(Result, 25, Length(U.Patches));
  P := 29;
  for I := 0 to High(U.Patches) do
    with U.Patches[I].Area do
    begin
      Put32(Result, P, X);
      Put32(Result, P + 4, Y);
      Put32(Result, P + 8, W);
      Put32(Result, P + 12, H);
      N := EncodedSize(U.Patches[I].Encoded);
      Put32(Result, P + 16, N);
      Inc(P, 20);
      WriteEncoded(Result, P, U.Patches[I].Encoded);
      Inc(P, N);
    end;
end;

function PackDelta(const U: TLdEncodedUpdate; Absolute: Boolean): RawByteString;
begin
  Result := '';
  if Length(U.Moves) = 0 then
    Result := PackPatches(U, Absolute, 1);
end;

function UnpackPatches(const S: RawByteString; Absolute: Boolean; MinPatches: Cardinal;
  out U: TLdEncodedUpdate; out Next: Integer): Boolean;
var
  Work: TLdEncodedUpdate;
  Count, X, Y, W, H, N: Cardinal;
  I, P: Integer;
  TotalArea: Int64;
begin
  U := Default(TLdEncodedUpdate);
  Next := 0;
  Result := False;
  if (Length(S) < 28) or (Length(S) > LDMaxPayload - 8) then
    Exit;
  Work.BaseSequence := Get64(S, 1);
  Work.Sequence := Get64(S, 9);
  Work.TimeMs := Get64(S, 17);
  Count := Get32(S, 25);
  if ((Work.BaseSequence = 0) <> Absolute) or (Work.Sequence <= Work.BaseSequence) or
    (Count < MinPatches) or
    (Count > LDMaxPatches) then
    Exit;
  SetLength(Work.Patches, Count);
  P := 29;
  TotalArea := 0;
  for I := 0 to Integer(Count) - 1 do
  begin
    if Length(S) - P + 1 < 20 then
      Exit;
    X := Get32(S, P);
    Y := Get32(S, P + 4);
    W := Get32(S, P + 8);
    H := Get32(S, P + 12);
    N := Get32(S, P + 16);
    Inc(P, 20);
    if (X >= LDMaxSide) or (Y >= LDMaxSide) or (W = 0) or (H = 0) or (W > LDMaxSide) or
      (H > LDMaxSide) or (Int64(X) + W > LDMaxSide) or (Int64(Y) + H > LDMaxSide) or (N <= 35) or
      (N > Cardinal(Length(S) - P + 1)) then
      Exit;
    Inc(TotalArea, Int64(W) * H);
    if TotalArea > LDMaxPixels then
      Exit;
    Work.Patches[I].Area.X := X;
    Work.Patches[I].Area.Y := Y;
    Work.Patches[I].Area.W := W;
    Work.Patches[I].Area.H := H;
    if not ReadEncoded(S, P, Integer(N), Work.Patches[I].Encoded) then
      Exit;
    with Work.Patches[I].Encoded do
      if (Info.Width <> Work.Patches[I].Area.W) or (Info.Height <> Work.Patches[I].Area.H) or
        (Info.Sequence <> Work.Sequence) or (Info.TimeMs <> Work.TimeMs) or (Codec = lcH264) or
        not KeyFrame then
        Exit;
    Inc(P, N);
  end;
  U := Work;
  Next := P;
  Result := True;
end;

function UnpackDelta(const S: RawByteString; out U: TLdEncodedUpdate; Absolute: Boolean): Boolean;
var
  Next: Integer;
begin
  Result := UnpackPatches(S, Absolute, 1, U, Next) and (Next = Length(S) + 1);
  if not Result then
    U := Default(TLdEncodedUpdate);
end;

// Body: a delta body, possibly without patches, then the moves: count u32 and
// x/y/w/h/source x/source y u32.
const
  MoveBytes = 24;

function PackMoveDelta(const U: TLdEncodedUpdate): RawByteString;
var
  I, P: Integer;
  M: TLdMove;
  Body: RawByteString;
begin
  Result := '';
  if (Length(U.Moves) < 1) or (Length(U.Moves) > LDMaxPatches) then
    Exit;
  for M in U.Moves do
    if not ValidMove(M, LDMaxSide, LDMaxSide) then
      Exit;
  Body := PackPatches(U, False, 0);
  P := Length(Body) + 1;
  if (P = 1) or (P + 3 + Length(U.Moves) * MoveBytes > LDMaxPayload - 8) then
    Exit;
  SetLength(Body, P + 3 + Length(U.Moves) * MoveBytes);
  Put32(Body, P, Length(U.Moves));
  Inc(P, 4);
  for I := 0 to High(U.Moves) do
  begin
    M := U.Moves[I];
    Put32(Body, P, M.Area.X);
    Put32(Body, P + 4, M.Area.Y);
    Put32(Body, P + 8, M.Area.W);
    Put32(Body, P + 12, M.Area.H);
    Put32(Body, P + 16, M.SourceX);
    Put32(Body, P + 20, M.SourceY);
    Inc(P, MoveBytes);
  end;
  Result := Body;
end;

function UnpackMoveDelta(const S: RawByteString; out U: TLdEncodedUpdate): Boolean;
var
  Work: TLdEncodedUpdate;
  Values: array[0..5] of Cardinal;
  Count: Cardinal;
  I, J, P: Integer;
  TotalArea: Int64;
begin
  U := Default(TLdEncodedUpdate);
  Result := False;
  if not UnpackPatches(S, False, 0, Work, P) or (Length(S) - P + 1 < 4) then
    Exit;
  Count := Get32(S, P);
  Inc(P, 4);
  if (Count < 1) or (Count > LDMaxPatches) or
    (Length(S) - P + 1 <> Integer(Count) * MoveBytes) then
    Exit;
  SetLength(Work.Moves, Count);
  TotalArea := 0;
  for I := 0 to High(Work.Moves) do
  begin
    for J := 0 to 5 do
    begin
      Values[J] := Get32(S, P + 4 * J);
      if Values[J] > LDMaxSide then
        Exit;
    end;
    Inc(P, MoveBytes);
    Work.Moves[I].Area.X := Values[0];
    Work.Moves[I].Area.Y := Values[1];
    Work.Moves[I].Area.W := Values[2];
    Work.Moves[I].Area.H := Values[3];
    Work.Moves[I].SourceX := Values[4];
    Work.Moves[I].SourceY := Values[5];
    if not ValidMove(Work.Moves[I], LDMaxSide, LDMaxSide) then
      Exit;
    Inc(TotalArea, Int64(Values[2]) * Values[3]);
    if TotalArea > LDMaxPixels then
      Exit;
  end;
  U := Work;
  Result := True;
end;

function PackCursor(const C: TLdCursor): RawByteString;
var
  Flags: Byte;
  N: Integer;
begin
  Result := '';
  if not ValidCursor(C) then
    Exit;
  Flags := Ord(C.PositionKnown) or (Ord(C.Visible) shl 1) or (Ord(C.VisibilityKnown) shl 2);
  N := Length(C.PremultipliedBGRA);
  SetLength(Result, 29 + N);
  Result[1] := AnsiChar(Flags);
  Put32(Result, 2, C.X);
  Put32(Result, 6, C.Y);
  Put32(Result, 10, C.Width);
  Put32(Result, 14, C.Height);
  Put32(Result, 18, C.HotX);
  Put32(Result, 22, C.HotY);
  Put32(Result, 26, C.ShapeRevision);
  if N > 0 then
    Move(C.PremultipliedBGRA[1], Result[30], N);
end;

function UnpackCursor(const S: RawByteString; out C: TLdCursor): Boolean;
var
  W: TLdCursor;
  I: Integer;
begin
  C := Default(TLdCursor);
  Result := False;
  if (Length(S) < 29) or (Length(S) > 29 + LDMaxCursorSide * LDMaxCursorSide * 4) or
    (Ord(S[1]) > 7) then
    Exit;
  for I := 0 to 5 do
    if Get32(S, 2 + 4 * I) > 65535 then
      Exit;
  W := Default(TLdCursor);
  W.PositionKnown := (Ord(S[1]) and 1) <> 0;
  W.Visible := (Ord(S[1]) and 2) <> 0;
  W.VisibilityKnown := (Ord(S[1]) and 4) <> 0;
  W.X := Get32(S, 2);
  W.Y := Get32(S, 6);
  W.Width := Get32(S, 10);
  W.Height := Get32(S, 14);
  W.HotX := Get32(S, 18);
  W.HotY := Get32(S, 22);
  W.ShapeRevision := Get32(S, 26);
  W.PremultipliedBGRA := Copy(S, 30, Length(S) - 29);
  if not ValidCursor(W) then
    Exit;
  C := W;
  Result := True;
end;

function PackInput(const E: TLdInputEvent): RawByteString;
begin
  Result := '';
  if not ValidInput(E) then
    Exit;
  SetLength(Result, 14);
  Result[1] := AnsiChar(Ord(E.Kind));
  Result[2] := AnsiChar(Ord(E.Down));
  Put32(Result, 3, E.Code);
  Result[7] := AnsiChar(E.X and 255);
  Result[8] := AnsiChar(E.X shr 8);
  Result[9] := AnsiChar(E.Y and 255);
  Result[10] := AnsiChar(E.Y shr 8);
  if E.Wheel < 0 then
    Put32(Result, 11, Cardinal(Int64(E.Wheel) + 4294967296))
  else
    Put32(Result, 11, Cardinal(E.Wheel));
end;

function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
var
  V: Int64;
begin
  E := Default(TLdInputEvent);
  Result := False;
  if (Length(S) <> 14) or (Ord(S[1]) > Ord(High(TLdInputKind))) or (Ord(S[2]) > 1) then
    Exit;
  V := Get32(S, 11);
  if V > 2147483647 then
    V := V - 4294967296;
  if (V < -20) or (V > 20) then
    Exit;
  E.Kind := TLdInputKind(Ord(S[1]));
  E.Down := Ord(S[2]) = 1;
  E.Code := Get32(S, 3);
  E.X := Ord(S[7]) or (Word(Ord(S[8])) shl 8);
  E.Y := Ord(S[9]) or (Word(Ord(S[10])) shl 8);
  E.Wheel := V;
  Result := ValidInput(E);
end;

function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
begin
  Result := '';
  if (Receipt.RequestId = 0) or (Receipt.Requested = 0) or
     (Receipt.Requested > LDMaxInputText) or (Receipt.Injected > Receipt.Requested) or
     ((Receipt.Status = lsOk) <> (Receipt.Injected = Receipt.Requested)) then
    Exit;
  SetLength(Result, 11);
  Put64(Result, 1, Receipt.RequestId);
  Result[9] := AnsiChar(Receipt.Requested);
  Result[10] := AnsiChar(Receipt.Injected);
  Result[11] := AnsiChar(Ord(Receipt.Status));
end;

function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;
begin
  Receipt := Default(TLdTextReceipt);
  Result := False;
  if (Length(S) <> 11) or (Ord(S[11]) > Ord(High(TLdStatus))) then
    Exit;
  Receipt.RequestId := Get64(S, 1);
  Receipt.Requested := Ord(S[9]);
  Receipt.Injected := Ord(S[10]);
  Receipt.Status := TLdStatus(Ord(S[11]));
  Result := (Receipt.RequestId <> 0) and (Receipt.Requested > 0) and
    (Receipt.Requested <= LDMaxInputText) and (Receipt.Injected <= Receipt.Requested) and
    ((Receipt.Status = lsOk) = (Receipt.Injected = Receipt.Requested));
end;

const
  LayoutHeader = 25;
  LayoutItemHeader = 33;
  MaxLayoutBytes = LayoutHeader + LDMaxDisplays * (LayoutItemHeader + LDMaxDisplayName);

procedure PutLayoutRect(var S: RawByteString; P: Integer; const R: TLdRect);
begin
  Put32(S, P, Cardinal(R.X));
  Put32(S, P + 4, Cardinal(R.Y));
  Put32(S, P + 8, Cardinal(R.W));
  Put32(S, P + 12, Cardinal(R.H));
end;

function GetLayoutRect(const S: RawByteString; P: Integer): TLdRect;
begin
  Result.X := LongInt(Get32(S, P));
  Result.Y := LongInt(Get32(S, P + 4));
  Result.W := LongInt(Get32(S, P + 8));
  Result.H := LongInt(Get32(S, P + 12));
end;

function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
var
  P, I, N: Integer;
begin
  Result := '';
  if not ValidDisplayLayout(L) then
    Exit;
  SetLength(Result, MaxLayoutBytes);
  Put32(Result, 1, L.Width);
  Put32(Result, 5, L.Height);
  PutLayoutRect(Result, 9, L.Bounds);
  Result[25] := AnsiChar(Length(L.Items));
  P := LayoutHeader + 1;
  for I := 0 to High(L.Items) do
  begin
    N := Length(L.Items[I].Name);
    Put64(Result, P, L.Items[I].Id);
    PutLayoutRect(Result, P + 8, L.Items[I].Bounds);
    Put32(Result, P + 24, L.Items[I].PixelWidth);
    Put32(Result, P + 28, L.Items[I].PixelHeight);
    Result[P + 32] := AnsiChar(N);
    Move(L.Items[I].Name[1], Result[P + LayoutItemHeader], N);
    Inc(P, LayoutItemHeader + N);
  end;
  SetLength(Result, P - 1);
end;

function UnpackDisplayLayout(const S: RawByteString;
  out L: TLdDisplayLayout): Boolean;
var
  Temp: TLdDisplayLayout;
  P, I, Count, N: Integer;
begin
  Result := False;
  L := Default(TLdDisplayLayout);
  if (Length(S) < LayoutHeader) or (Length(S) > MaxLayoutBytes) then
    Exit;
  Count := Ord(S[25]);
  if Count > LDMaxDisplays then
    Exit;
  Temp := Default(TLdDisplayLayout);
  Temp.Width := LongInt(Get32(S, 1));
  Temp.Height := LongInt(Get32(S, 5));
  Temp.Bounds := GetLayoutRect(S, 9);
  SetLength(Temp.Items, Count);
  P := LayoutHeader + 1;
  for I := 0 to Count - 1 do
  begin
    if Length(S) - P + 1 < LayoutItemHeader then
      Exit;
    N := Ord(S[P + 32]);
    if (N < 1) or (N > LDMaxDisplayName) or
       (Length(S) - P + 1 < LayoutItemHeader + N) then
      Exit;
    Temp.Items[I].Id := Get64(S, P);
    Temp.Items[I].Bounds := GetLayoutRect(S, P + 8);
    Temp.Items[I].PixelWidth := LongInt(Get32(S, P + 24));
    Temp.Items[I].PixelHeight := LongInt(Get32(S, P + 28));
    Temp.Items[I].Name := Copy(S, P + LayoutItemHeader, N);
    Inc(P, LayoutItemHeader + N);
  end;
  if (P <> Length(S) + 1) or not ValidDisplayLayout(Temp) then
    Exit;
  L := Temp;
  Result := True;
end;

end.
