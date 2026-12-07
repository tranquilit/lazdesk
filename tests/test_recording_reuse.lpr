program test_recording_reuse;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.codec, lazdesk.recording,
  lazdesk.recording.session, lazdesk.transport;

type
  TCountingEncoder = class(TInterfacedObject, ILdEncoder)
  private
    FDelegate: ILdEncoder;
  public
    Calls: Integer;
    constructor Create;
    function Codec: TLdCodec;
    procedure Reset;
    function Encode(const Frame: TLdFrame; out Encoded: TLdEncoded): TLdStatus;
  end;

constructor TCountingEncoder.Create;
begin
  inherited Create;
  FDelegate := CreateEncoder(lcRaw);
end;

function TCountingEncoder.Codec: TLdCodec;
begin
  Result := FDelegate.Codec;
end;

procedure TCountingEncoder.Reset;
begin
  FDelegate.Reset;
end;

function TCountingEncoder.Encode(const Frame: TLdFrame; out Encoded: TLdEncoded): TLdStatus;
begin
  Inc(Calls);
  Result := FDelegate.Encode(Frame, Encoded);
end;

procedure Check(Value: Boolean; const Msg: string);
begin
  if not Value then
    raise ELazDesk.Create(Msg);
end;

procedure RunReuse(Async, Reuse: Boolean);
var
  Name: string;
  Recorder: ILdSessionRecorder;
  Observer: ILdSessionEncodedRecorder;
  Counting: TCountingEncoder;
  Encoder, Network: ILdEncoder;
  Reader: ILdSessionRecordingReader;
  Decoder: ILdDecoder;
  F, Decoded: TLdFrame;
  Full: TLdEncoded;
  Layout: TLdDisplayLayout;
  Event: TLdRecordEvent;
  S: TLdStatus;
  N: Integer;
  Budget: ILdQueueBudget;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldr');
  try
    Counting := TCountingEncoder.Create;
    Encoder := Counting;
    Network := CreateEncoder(lcRaw);
    F := NewFrame(8, 8, pfRGB24, 1, 1);
    F.Pixels[1] := #23;
    Layout := SurfaceLayout(8, 8);
    Require(Network.Encode(F, Full), 'Network encode');
    Budget := CreateQueueBudget(1048576);
    if Async then
      Recorder := CreateAsyncSessionRecorder(CreateSessionRecordingWriter(Name),
      Encoder, [], False, 4, 1048576, Reuse, Budget)
    else
      Recorder := CreateSessionRecorder(CreateSessionRecordingWriter(Name), Encoder, [], False, Reuse);
    Observer := Recorder as ILdSessionEncodedRecorder;
    Check(Observer.ReuseNetworkFullFrames = Reuse, 'Opt-in flag');
    Observer.FrameWithFull(F, Layout, 1, Full);
    // Wrong sequence cannot be reused even if its codec and dimensions match.
    F.Info.Sequence := 2;
    F.Info.TimeMs := 2;
    UniqueString(F.Pixels);
    F.Pixels[1] := #42;
    Observer.FrameWithFull(F, Layout, 1, Full);
    Require(Recorder.Finish, 'Finish recording');
    if Reuse then
      Check(Counting.Calls = 1, 'Reuse only matching independent image')
    else
      Check(Counting.Calls = 2, 'Opt-out retains independent encoder');
    Check(Budget.Stats.Used = 0, 'Recording queue drained');
    Observer := nil;
    Recorder := nil;
    Reader := OpenSessionRecording(Name);
    Require(Reader.BuildIndex, 'Index reused recording');
    Reader.Rewind;
    Decoder := CreateDecoder(lcRaw);
    N := 0;
    repeat
      S := Reader.NextEvent(Event);
      if S = lsClosed then
        Break;
      Require(S, 'Read recording');
      if Event.Kind = rkFrame then
      begin
        Inc(N);
        Require(Decoder.Decode(Event.Encoded, Decoded), 'Decode recording frame');
        Check(Decoded.Info.Sequence = QWord(N), 'Frame sequence');
        if N = 1 then
          Check(Decoded.Pixels[1] = #23, 'First frame')
        else
          Check(Decoded.Pixels[1] = #42, 'Second frame');
      end;
      if Event.Kind = rkEnd then
        Break;
    until False;
    Check(N = 2, 'Independent frames');
  finally
    Reader := nil;
    Observer := nil;
    Recorder := nil;
    DeleteFile(Name);
  end;
end;

procedure TestOverflow;
var
  Name: string;
  Recorder: ILdSessionRecorder;
  Budget: ILdQueueBudget;
  F: TLdFrame;
begin
  Name := GetTempFileName(GetTempDir(False), 'ldr');
  try
    Budget := CreateQueueBudget(1);
    Recorder := CreateAsyncSessionRecorder(CreateSessionRecordingWriter(Name),
      CreateEncoder(lcRaw), [], False, 4, 1048576, False, Budget);
    F := NewFrame(8, 8, pfRGB24, 1, 1);
    Recorder.Frame(F, SurfaceLayout(8, 8), 1);
    Check(Recorder.Finish = lsFull, 'Shared budget overflow fails recording');
    Check(Budget.Stats.Used = 0, 'No leaked budget on overflow');
  finally
    Recorder := nil;
    DeleteFile(Name);
  end;
end;

begin
  try
    RunReuse(False, True);
    RunReuse(False, False);
    RunReuse(True, True);
    TestOverflow;
    WriteLn('PASS: recording reuse, fallback, opt-out and budget');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.
