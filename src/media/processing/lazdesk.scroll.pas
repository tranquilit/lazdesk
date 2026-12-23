unit lazdesk.scroll;

{$mode objfpc}{$H+}{$B-}
{$pointermath on}

// Vertical scrolling between two images: what can be copied from the previous
// one, and what still has to be sent. No codec, session or viewer dependency.

interface

uses
  lazdesk.core;

/// Look for one vertical displacement shared by the changed columns.
// Columns are disjoint and cover every difference between the two images. When
// it returns true, applying Moves to Previous then drawing Rest from Current
// gives exactly Current, and Rest is at most half of Columns.
// Failures counts the unsuccessful calls just before this one: a film should
// not pay for a full search in every image.
function FindScroll(const Previous, Current: TLdFrame; const Columns: TLdRects;
  Failures: Integer; out Moves: TLdMoves; out Rest: TLdRects): Boolean;

implementation

uses
  Math;

const
  MaxProbes = 4;      // columns hashed before giving up
  MaxFailures = 8;    // then one column per image, each in turn
  MinVotes = 16;      // distinctive rows found again at the same distance
  MinGainRows = 16;   // rows saved in a column for its move to be useful
  JoinRows = 16;      // two bands closer than this are sent as one
  StripWidth = 4;     // precision of the sides of a scrolled pane
  MaxSampledRows = 256;
  JoinPixels = 4096;  // a separate JPEG header costs about as much

type
  THashes = array of QWord;

function RowOf(const F: TLdFrame; X, Y: Integer): PByte; inline;
begin
  Result := PByte(Pointer(F.Pixels)) + SizeInt(Y)*F.Info.Stride +
    X*BytesPerPixel(F.Info.Format);
end;

function HashRow(P: PByte; Bytes: Integer): QWord;
const
  Prime = QWord($9E3779B97F4A7C15);
var
  I: Integer;
begin
  Result := Prime;
  {$push}{$Q-}{$R-}
  I := 0;
  while I <= Bytes-8 do
  begin
    Result := (Result xor Unaligned(PQWord(P+I)^))*Prime;
    Result := Result xor (Result shr 29);
    Inc(I,8);
  end;
  while I < Bytes do
  begin
    Result := (Result xor P[I])*Prime;
    Inc(I);
  end;
  Result := Result xor (Result shr 32);
  {$pop}
end;

// Displacement of most rows of one column which occur only once in the
// previous image: blank or repeated rows say nothing about the distance.
function ProbeColumn(const Previous, Current: TLdFrame; const C: TLdRect;
  out Distance: Integer): Boolean;
const
  Free = -1;
  Ambiguous = -2;
var
  Old: THashes;
  Table, Votes: array of Integer;
  Size, Y, Slot, Found, Best, RowBytes: Integer;
  H: QWord;
begin
  Distance := 0;
  RowBytes := C.W*BytesPerPixel(Current.Info.Format);
  Size := 1024;
  while Size < C.H*4 do Size := Size*2;
  SetLength(Old,C.H);
  SetLength(Table,Size);
  FillDWord(Table[0],Size,Cardinal(Free));
  for Y := 0 to C.H-1 do
  begin
    Old[Y] := HashRow(RowOf(Previous,C.X,C.Y+Y),RowBytes);
    Slot := Old[Y] and (Size-1);
    if Table[Slot] = Free then Table[Slot] := Y else Table[Slot] := Ambiguous;
  end;
  SetLength(Votes,2*C.H);
  Found := 0;
  for Y := 0 to C.H-1 do
  begin
    H := HashRow(RowOf(Current,C.X,C.Y+Y),RowBytes);
    Slot := Table[H and (Size-1)];
    if (Slot < 0) or (Old[Slot] <> H) or (Slot = Y) then Continue;
    Inc(Found);
    Inc(Votes[C.H+Y-Slot]);
  end;
  Best := 0;
  for Y := 0 to High(Votes) do
    if Votes[Y] > Votes[Best] then Best := Y;
  Distance := Best-C.H;
  Result := (Votes[Best] >= MinVotes) and (Votes[Best]*2 >= Found);
end;

procedure AddRest(var Rest: TLdRects; R: TLdRect);
var
  I, J, Bottom: Integer;
  U, Hit: TLdRect;
  Clear: Boolean;
begin
  // A band extended below its own rows may already cover the top of this one.
  for I := 0 to High(Rest) do
    if IntersectArea(R,Rest[I],Hit) then
    begin
      Bottom := R.Y+R.H;
      R.Y := Rest[I].Y+Rest[I].H;
      R.H := Bottom-R.Y;
      if R.H <= 0 then Exit;
    end;
  // Extend a band of the column on the left when both nearly line up.
  for I := High(Rest) downto 0 do
    if (Rest[I].X+Rest[I].W = R.X) and (Rest[I].Y < R.Y+R.H+JoinRows) and
      (R.Y < Rest[I].Y+Rest[I].H+JoinRows) then
    begin
      U.X := Rest[I].X;
      U.Y := Min(Rest[I].Y,R.Y);
      U.W := Rest[I].W+R.W;
      U.H := Max(Rest[I].Y+Rest[I].H,R.Y+R.H)-U.Y;
      if Int64(U.W)*U.H > (Int64(Rest[I].W)*Rest[I].H+Int64(R.W)*R.H)*5 div 4+JoinPixels then
        Continue;
      Clear := True;
      for J := 0 to High(Rest) do
        if (J <> I) and IntersectArea(U,Rest[J],Hit) then Clear := False;
      if not Clear then Continue;
      Rest[I] := U;
      Exit;
    end;
  I := Length(Rest);
  SetLength(Rest,I+1);
  Rest[I] := R;
end;

// A pane rarely starts on a tile boundary. Find the part of a column which
// moves, from the rows where the other part does not.
function MovingPart(const Previous, Current: TLdFrame; const C: TLdRect;
  Distance: Integer; const Rows: array of Integer; Count: Integer): TLdRect;
var
  Votes: array of Integer;
  I, X, Y, W, Pixel, Step, First, Last: Integer;
  P: PByte;
  Moved, Still: Boolean;
begin
  Pixel := BytesPerPixel(Current.Info.Format);
  SetLength(Votes,(C.W+StripWidth-1) div StripWidth);
  Step := 1+Count div MaxSampledRows;
  I := 0;
  while I < Count do
  begin
    Y := C.Y+Rows[I];
    Inc(I,Step);
    if (Y-Distance < 0) or (Y-Distance >= Current.Info.Height) then Continue;
    for X := 0 to High(Votes) do
    begin
      W := Min(StripWidth,C.W-X*StripWidth)*Pixel;
      P := RowOf(Current,C.X+X*StripWidth,Y);
      Moved := SamePixels(P,RowOf(Previous,C.X+X*StripWidth,Y-Distance),W);
      Still := SamePixels(P,RowOf(Previous,C.X+X*StripWidth,Y),W);
      if Moved and not Still then Inc(Votes[X])
      else if Still and not Moved then Dec(Votes[X]);
    end;
  end;
  First := Length(Votes);
  Last := -1;
  for X := 0 to High(Votes) do
    if Votes[X] > 0 then
    begin
      First := Min(First,X);
      Last := X;
    end;
  Result := C;
  Result.W := 0;
  if Last < 0 then Exit;
  Result.X := C.X+First*StripWidth;
  Result.W := Min(C.X+C.W,C.X+(Last+1)*StripWidth)-Result.X;
end;

procedure SplitColumn(const Previous, Current: TLdFrame; const C: TLdRect;
  Distance: Integer; Narrow: Boolean; var Moves: TLdMoves; var Rest: TLdRects);
var
  Mixed: array of Integer;
  Changed, Count: Integer;
  Part, Side: TLdRect;
  Same, Found: array of Boolean;
  Y, Source, RowBytes, First, Last, Gain, Loss, Start, N: Integer;
  Row: PByte;
  R: TLdRect;
  function Missing(Y: Integer): Boolean;
  begin
    if (Y >= First) and (Y <= Last) then Result := not Found[Y]
    else Result := not Same[Y];
  end;
begin
  RowBytes := C.W*BytesPerPixel(Current.Info.Format);
  SetLength(Same,C.H);
  SetLength(Found,C.H);
  SetLength(Mixed,C.H);
  Changed := 0;
  Count := 0;
  First := C.H;
  Last := -1;
  for Y := 0 to C.H-1 do
  begin
    Row := RowOf(Current,C.X,C.Y+Y);
    Same[Y] := SamePixels(Row,RowOf(Previous,C.X,C.Y+Y),RowBytes);
    Source := C.Y+Y-Distance;
    Found[Y] := (Source >= 0) and (Source < Current.Info.Height) and
      SamePixels(Row,RowOf(Previous,C.X,Source),RowBytes);
    if not Same[Y] then
    begin
      Inc(Changed);
      if not Found[Y] then
      begin
        Mixed[Count] := Y;
        Inc(Count);
      end;
    end;
    // Static rows around the pane must not extend the copied area.
    if Found[Y] and not Same[Y] then
    begin
      First := Min(First,Y);
      Last := Y;
    end;
  end;
  if Narrow and (Count >= MinGainRows) and (Count*4 > Changed) then
  begin
    Part := MovingPart(Previous,Current,C,Distance,Mixed,Count);
    if (Part.W > 0) and (Part.W < C.W) then
    begin
      Side := C;
      Side.W := Part.X-C.X;
      if Side.W > 0 then
        SplitColumn(Previous,Current,Side,Distance,False,Moves,Rest);
      SplitColumn(Previous,Current,Part,Distance,False,Moves,Rest);
      Side.X := Part.X+Part.W;
      Side.W := C.X+C.W-Side.X;
      if Side.W > 0 then
        SplitColumn(Previous,Current,Side,Distance,False,Moves,Rest);
      Exit;
    end;
  end;
  Gain := 0;
  Loss := 0;
  for Y := First to Last do
    if Found[Y] and not Same[Y] then Inc(Gain)
    else if Same[Y] and not Found[Y] then Inc(Loss);
  if Gain < MinGainRows+2*Loss then
  begin
    First := C.H; // this column does not follow the others
    Last := -1;
  end
  else
  begin
    N := High(Moves);
    if (N >= 0) and (Moves[N].Area.X+Moves[N].Area.W = C.X) and
      (Moves[N].Area.Y = C.Y+First) and (Moves[N].Area.H = Last-First+1) then
      Inc(Moves[N].Area.W,C.W)
    else
    begin
      Inc(N);
      SetLength(Moves,N+1);
      Moves[N].Area.X := C.X;
      Moves[N].Area.Y := C.Y+First;
      Moves[N].Area.W := C.W;
      Moves[N].Area.H := Last-First+1;
      Moves[N].SourceX := C.X;
      Moves[N].SourceY := Moves[N].Area.Y-Distance;
    end;
  end;
  Start := -1;
  for Y := 0 to C.H-1 do
    if Missing(Y) then
    begin
      if Start < 0 then Start := Y;
      N := Y;
    end
    else if (Start >= 0) and (Y-N >= JoinRows) then
    begin
      R := C;
      R.Y := C.Y+Start;
      R.H := N-Start+1;
      AddRest(Rest,R);
      Start := -1;
    end;
  if Start >= 0 then
  begin
    R := C;
    R.Y := C.Y+Start;
    R.H := N-Start+1;
    AddRest(Rest,R);
  end;
end;

function FindScroll(const Previous, Current: TLdFrame; const Columns: TLdRects;
  Failures: Integer; out Moves: TLdMoves; out Rest: TLdRects): Boolean;
var
  Tried: array of Boolean;
  Probe, Probes, I, Best, Distance: Integer;
  Before, After: Int64;
  C: TLdRect;
begin
  Moves := nil;
  Rest := nil;
  Result := False;
  if (Length(Columns) = 0) or not ValidFrame(Previous) or not ValidFrame(Current) or
    (Previous.Info.Width <> Current.Info.Width) or
    (Previous.Info.Height <> Current.Info.Height) or
    (Previous.Info.Format <> Current.Info.Format) then Exit;
  SetLength(Tried,Length(Columns));
  Before := 0;
  for C in Columns do
  begin
    if not ValidRect(C,Current.Info.Width,Current.Info.Height) then Exit;
    Inc(Before,Int64(C.W)*C.H);
  end;
  Probes := Min(MaxProbes,Length(Columns));
  if Failures >= MaxFailures then Probes := 1;
  for Probe := 1 to Probes do
  begin
    // Tallest first: a scrolled pane is taller than what changes around it.
    Best := -1;
    for I := 0 to High(Columns) do
      if not Tried[I] then
        if (Best < 0) or (Columns[I].H > Columns[Best].H) then Best := I;
    if Failures >= MaxFailures then Best := Failures mod Length(Columns);
    Tried[Best] := True;
    if Columns[Best].H < 2*MinVotes then Exit;
    if not ProbeColumn(Previous,Current,Columns[Best],Distance) then Continue;
    for C in Columns do SplitColumn(Previous,Current,C,Distance,True,Moves,Rest);
    After := 0;
    for C in Rest do Inc(After,Int64(C.W)*C.H);
    Result := (Length(Moves) > 0) and (After*2 <= Before) and
      (Length(Moves)+Length(Rest) <= LDMaxPatches);
    if not Result then
    begin
      Moves := nil;
      Rest := nil;
    end;
    Exit;
  end;
end;

end.
