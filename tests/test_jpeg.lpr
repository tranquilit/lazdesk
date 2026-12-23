program test_jpeg;

{$mode objfpc}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.codec.jpeg;

var
  C: ILdCapture;
  E: ILdEncoder;
  D: ILdDecoder;
  A, B: TLdFrame;
  Data: TLdEncoded;
  Serial, Parallel: ILdEncoder;
  Regions: TLdRects;
  SP, PP: TLdEncodedPatches;
  I, Iteration: Integer;
  {$IFDEF LAZDESK_TURBOJPEG_STATIC}
  Info: ILdJpegEncoderInfo;
  {$ENDIF}
begin
  C := CreateSyntheticCapture(641, 479);
  E := CreateEncoder(lcJpeg, 90);
  {$IFDEF LAZDESK_TURBOJPEG_STATIC}
  if not Supports(E, ILdJpegEncoderInfo, Info) or
     (Info.ImplementationName <> 'turbojpeg') then
    raise ELazDesk.Create('Static JPEG unexpectedly fell back to Pascal');
  Info := nil;
  {$ENDIF}
  D := CreateDecoder(lcJpeg);
  Require(C.Next(A), 'capture');
  Require(E.Encode(A, Data), 'jpeg encode');
  Require(D.Decode(Data, B), 'jpeg decode');
  if not ValidFrame(B) or (B.Info.Stride <> 641 * 3) or (B.Info.Width <> 641) then
    raise ELazDesk.Create('JPEG packed stride');
  D := CreateJpegDecoder(True);
  Require(D.Decode(Data, B), 'FCL JPEG decode');
  if not ValidFrame(B) or (B.Info.Width <> 641) then
    raise ELazDesk.Create('FCL JPEG frame');
  Inc(Data.Info.Width);
  Data.Info.Stride := Data.Info.Width * 3;
  if D.Decode(Data, B) = lsOk then
    raise ELazDesk.Create('JPEG header dimension mismatch accepted');
  // Odd-sized rectangles, identical native settings, multiple pool cycles.
  A.Info.Sequence := 1;
  A.Info.TimeMs := 2;
  SetLength(Regions, 6);
  for I := 0 to High(Regions) do
  begin
    Regions[I].X := (I mod 3) * 101;
    Regions[I].Y := (I div 3) * 97;
    Regions[I].W := 101;
    Regions[I].H := 97;
  end;
  Serial := CreateJpegEncoder(90, 1);
  Parallel := CreateJpegEncoder(90, 3);
  for Iteration := 1 to 3 do
  begin
    Require(EncodeFrameRegions(Serial, A, Regions, SP), 'serial regions');
    Require(EncodeFrameRegions(Parallel, A, Regions, PP), 'parallel regions');
    if Length(SP) <> Length(PP) then
      raise ELazDesk.Create('batch count');
    for I := 0 to High(PP) do
    begin
      if SP[I].Encoded.Data <> PP[I].Encoded.Data then
        raise ELazDesk.Create('parallel output differs from serial');
      Require(D.Decode(PP[I].Encoded, B), 'decode parallel region');
      if not ValidFrame(B) or (B.Info.Width <> 101) or (B.Info.Height <> 97) then
        raise ELazDesk.Create('parallel region geometry');
    end;
  end;
  // Full-size strips: two or three regions are shared between the threads.
  for Iteration := 2 to 5 do
  begin
    SetLength(Regions, Iteration);
    for I := 0 to High(Regions) do
    begin
      Regions[I].X := 0;
      Regions[I].Y := I * 80;
      Regions[I].W := A.Info.Width;
      Regions[I].H := 80;
    end;
    Require(EncodeFrameRegions(Serial, A, Regions, SP), 'serial strips');
    Require(EncodeFrameRegions(Parallel, A, Regions, PP), 'parallel strips');
    for I := 0 to High(Regions) do
      if (SP[I].Encoded.Data <> PP[I].Encoded.Data) or (PP[I].Area.Y <> I * 80) then
        raise ELazDesk.Create('parallel strips differ from serial');
  end;
  Regions[0].W := A.Info.Width + 1;
  if (EncodeFrameRegions(Parallel, A, Regions, PP) <> lsInvalid) or (Length(PP) <> 0) then
    raise ELazDesk.Create('invalid region accepted or partial output');
  Parallel := nil;
  Serial := nil;
  WriteLn('PASS: persistent JPEG pool, sequential parity and rejected invalid region');
  WriteLn('PASS: JPEG full frame and odd-width stride');
end.
