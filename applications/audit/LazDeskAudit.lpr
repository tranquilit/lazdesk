program LazDeskAudit;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, fpjson, jsonparser;

/// Escape terminal control characters in untrusted audit fields.
function SafeText(const Value: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(Value) do
    if Ord(Value[I]) in [0..31,127] then
      Result := Result + '\x' + IntToHex(Ord(Value[I]),2)
    else
      Result := Result + Value[I];
end;

/// Human-readable local audit report, independent of capture/network/codec.
procedure Inspect(const Name: string);
var
  F: TextFile;
  Line, Session, Peer, Event: string;
  J: TJSONData;
  O: TJSONObject;
  Seq, Elapsed, LastElapsed: Int64;
  Complete: Boolean;
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(Name,fmOpenRead or fmShareDenyWrite);
  try
    if Stream.Size > 128*1024*1024 then raise Exception.Create('Journal exceeds size bound');
  finally
    Stream.Free;
  end;
  AssignFile(F,Name);
  Reset(F);
  Seq := 0;
  LastElapsed := 0;
  Complete := False;
  try
    while not EOF(F) do
    begin
      ReadLn(F,Line);
      if Complete then raise Exception.Create('Events after session.end');
      if Length(Line) > 65536 then raise Exception.Create('Oversized audit line');
      J := GetJSON(Line);
      try
        if not (J is TJSONObject) then raise Exception.Create('Expected event object');
        O := TJSONObject(J);
        Event := O.Get('event','');
        Inc(Seq);
        Elapsed := O.Get('elapsed_ms',Int64(-1));
        if (O.Get('seq',Int64(-1)) <> Seq) or (Elapsed < LastElapsed) or (Event = '') then
          raise Exception.Create('Invalid sequence or event');
        LastElapsed := Elapsed;
        if Seq = 1 then
        begin
          Session := O.Get('session','');
          Peer := O.Get('peer','');
          if (Session = '') or (Peer = '') or (Event <> 'session.open') then
            raise Exception.Create('Missing session header');
          WriteLn('Session: ',SafeText(Session),'  Helper: ',SafeText(Peer));
        end;
        if (O.Get('session','') <> Session) or (O.Get('peer','') <> Peer) then
          raise Exception.Create('Session identity changed');
        WriteLn(SafeText(O.Get('utc','')), '  ', SafeText(O.Get('actor','')), '  ', SafeText(Event),
          '  ', SafeText(O.Get('detail','')), '  -> ', SafeText(O.Get('result','')));
        Complete := Event = 'session.end';
      finally
        J.Free;
      end;
    end;
  finally
    CloseFile(F);
  end;
  if Complete then WriteLn('Session has a closing event (not cryptographic proof).')
  else
  begin
    WriteLn('INCOMPLETE SESSION: closing event absent.');
    ExitCode := 2;
  end;
end;

begin
  try
    if ParamCount <> 1 then raise Exception.Create('Usage: LazDeskAudit session.jsonl');
    Inspect(ParamStr(1));
  except
    on E: Exception do
    begin
      WriteLn(StdErr,'Invalid or unreadable journal: ',E.Message);
      ExitCode := 1;
    end;
  end;
end.
