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
  LdMaxEncoded = LDMaxEncodedBytes; // raw/RLE record bound, separate from network
procedure Put32(var S: RawByteString; P: Integer; V: Cardinal);
procedure Put64(var S: RawByteString; P: Integer; V: QWord);
function Get32(const S: RawByteString; P: Integer): Cardinal;
function Get64(const S: RawByteString; P: Integer): QWord;
function PackEncoded(const E: TLdEncoded): RawByteString;
function UnpackEncoded(const S: RawByteString; out E: TLdEncoded): Boolean;
function PackDelta(const U: TLdEncodedUpdate): RawByteString;
function UnpackDelta(const S: RawByteString; out U: TLdEncodedUpdate): Boolean;
function PackCursor(const C: TLdCursor): RawByteString;
function UnpackCursor(const S: RawByteString; out C: TLdCursor): Boolean;

function PackInput(const E: TLdInputEvent): RawByteString;
function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;

function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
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

function PackEncoded(const E: TLdEncoded): RawByteString;
begin
  Result := '';
  if (FrameSize(E.Info) = 0) or (Length(E.Data) < 1) or (Length(E.Data) > LdMaxEncoded) then
    Exit;
  SetLength(Result, Header + Length(E.Data));
  Result[1] := AnsiChar(Ord(E.Codec));
  Result[2] := AnsiChar(Ord(E.Info.Format));
  Result[3] := AnsiChar(Ord(E.KeyFrame));
  Put32(Result, 4, E.Info.Width);
  Put32(Result, 8, E.Info.Height);
  Put32(Result, 12, E.Info.Stride);
  Put64(Result, 16, E.Info.Sequence);
  Put64(Result, 24, E.Info.TimeMs);
  Put32(Result, 32, Length(E.Data));
  Move(E.Data[1], Result[Header + 1], Length(E.Data));
end;

function UnpackEncoded(const S: RawByteString; out E: TLdEncoded): Boolean;
var
  W, H, B, N: Cardinal;
  I: TLdFrameInfo;
begin
  E := Default(TLdEncoded);
  Result := False;
  if (Length(S) <= Header) or (Length(S) > Header + LdMaxEncoded) then
    Exit;
  if (Ord(S[1]) > Ord(High(TLdCodec))) or (Ord(S[2]) > Ord(High(TLdPixelFormat))) or
    (Ord(S[3]) > 1) then
    Exit;
  W := Get32(S, 4);
  H := Get32(S, 8);
  B := Get32(S, 12);
  N := Get32(S, 32);
  if (W > LDMaxSide) or (H > LDMaxSide) or (B > LDMaxSide * 4) or (N <> Cardinal(Length(S) -
    Header)) then
    Exit;
  I.Width := W;
  I.Height := H;
  I.Stride := B;
  I.Format := TLdPixelFormat(Ord(S[2]));
  I.Sequence := Get64(S, 16);
  I.TimeMs := Get64(S, 24);
  if FrameSize(I) = 0 then
    Exit;
  E.Info := I;
  E.Codec := TLdCodec(Ord(S[1]));
  E.KeyFrame := Ord(S[3]) = 1;
  E.Data := Copy(S, Header + 1, N);
  Result := True;
end;
// Body: base/new/time u64, count u32, then x/y/w/h/length u32 and encoded frame.

function PackDelta(const U: TLdEncodedUpdate): RawByteString;
var
  Parts: array of RawByteString;
  I, P, N: Integer;
  Total, TotalArea: Int64;
begin
  Result := '';
  if (U.BaseSequence = 0) or (U.Sequence <= U.BaseSequence) or (Length(U.Patches) < 1) or
    (Length(U.Patches) > LDMaxPatches) then
    Exit;
  Total := 28;
  TotalArea := 0;
  SetLength(Parts, Length(U.Patches));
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
      Parts[I] := PackEncoded(Encoded);
      if Parts[I] = '' then
        Exit;
      Inc(Total, 20 + Int64(Length(Parts[I])));
      if Total > LDMaxPayload - 8 then
        Exit;
    end;
  SetLength(Result, Total);
  Put64(Result, 1, U.BaseSequence);
  Put64(Result, 9, U.Sequence);
  Put64(Result, 17, U.TimeMs);
  Put32(Result, 25, Length(Parts));
  P := 29;
  for I := 0 to High(Parts) do
    with U.Patches[I].Area do
    begin
      Put32(Result, P, X);
      Put32(Result, P + 4, Y);
      Put32(Result, P + 8, W);
      Put32(Result, P + 12, H);
      N := Length(Parts[I]);
      Put32(Result, P + 16, N);
      Inc(P, 20);
      Move(Parts[I][1], Result[P], N);
      Inc(P, N);
    end;
end;

function UnpackDelta(const S: RawByteString; out U: TLdEncodedUpdate): Boolean;
var
  Work: TLdEncodedUpdate;
  Count, X, Y, W, H, N: Cardinal;
  I, P: Integer;
  TotalArea: Int64;
begin
  U := Default(TLdEncodedUpdate);
  Result := False;
  if (Length(S) < 28) or (Length(S) > LDMaxPayload - 8) then
    Exit;
  Work.BaseSequence := Get64(S, 1);
  Work.Sequence := Get64(S, 9);
  Work.TimeMs := Get64(S, 17);
  Count := Get32(S, 25);
  if (Work.BaseSequence = 0) or (Work.Sequence <= Work.BaseSequence) or (Count < 1) or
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
    if not UnpackEncoded(Copy(S, P, N), Work.Patches[I].Encoded) then
      Exit;
    with Work.Patches[I].Encoded do
      if (Info.Width <> Work.Patches[I].Area.W) or (Info.Height <> Work.Patches[I].Area.H) or
        (Info.Sequence <> Work.Sequence) or (Info.TimeMs <> Work.TimeMs) or (Codec = lcH264) or
        not KeyFrame then
        Exit;
    Inc(P, N);
  end;
  if P <> Length(S) + 1 then
    Exit;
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
