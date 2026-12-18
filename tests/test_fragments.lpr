program test_fragments;
{$mode objfpc}{$H+}
uses SysUtils, lazdesk.core, lazdesk.protocol, lazdesk.serialization, lazdesk.video.fragments;

procedure Check(OK: Boolean);
begin
  if not OK then
    raise Exception.Create('Invalid video fragment or progress');
end;

procedure RoundTrip(Size, MaxMessage: Integer);
var
  Transfer: TLdVideoTransfer;
  Assembly: TLdVideoAssembly;
  Msg: TLdMessage;
  Payload, Body, Progress: RawByteString;
  N, Expected, I: Integer;
  Status: TLdStatus;
begin
  Assembly := Default(TLdVideoAssembly);
  SetLength(Payload, Size);
  for I := 1 to Size do
    Payload[I] := AnsiChar(I mod 251);
  Put64(Payload, 16, 123);
  Check(BeginVideoTransfer(mkFrame, 123, Payload, MaxMessage, Transfer) = lsOk);
  while Transfer.Sent < Size do
  begin
    Expected := Size - Transfer.Sent;
    if Expected > Transfer.ChunkSize then
      Expected := Transfer.ChunkSize;
    Check(NextVideoFragment(Transfer, Body, N) = lsOk);
    Check((Length(Body) = Expected + LDVideoFragmentHeader) and
      (N = Transfer.Sent + Expected));
    Transfer.Sent := N;
    Status := ReceiveVideoFragment(Assembly, Body, Msg, Progress);
    if N < Size then Check(Status = lsAgain) else Check(Status = lsOk);
    Check(AcceptVideoProgress(Transfer, Progress));
  end;
  Check(VideoTransferComplete(Transfer) and (Msg.Data = Payload));
end;

begin
  RoundTrip(36, LDMaxPayload);
  RoundTrip(LDVideoChunk - 1, LDMaxPayload);
  RoundTrip(LDVideoChunk, LDMaxPayload);
  RoundTrip(LDVideoChunk + 1, LDMaxPayload);
  RoundTrip(4 * LDVideoChunk + 37, LDMaxPayload);
  RoundTrip(16384, 1024);
  RoundTrip(LDMaxVideoBody, LDMaxPayload);
  WriteLn('PASS: 7 video fragment round trips');
end.
