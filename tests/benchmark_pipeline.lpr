program benchmark_pipeline;
{$mode objfpc}{$H+}
{$pointermath on}

// Optional reproducible comparison, not a DXGI, GUI, or real WAN benchmark.
// One FHD virtual source with a changing 128x128 area; ordered message relay
// injects 30 ms delay in each direction. Both owner loops run at ~2 ms.
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.metrics, lazdesk.options, lazdesk.capture,
  lazdesk.sharing, lazdesk.viewer, lazdesk.render, lazdesk.transport,
  lazdesk.transport.memory;

type
  TSparse = class(TInterfacedObject,ILdCapture,ILdCaptureDamage)
    Image: TLdFrame;
    constructor Create;
    function Next(out Frame: TLdFrame): TLdStatus;
    function DescribeDamage(const Info: TLdFrameInfo; out Damage: TLdFrameDamage): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

constructor TSparse.Create;
var X,Y: Integer; P: PByte;
begin
  inherited Create;
  Image := NewFrame(1920,1080,pfRGB24,0,0);
  P := Pointer(Image.Pixels);
  for Y := 0 to 1079 do
    for X := 0 to 1919 do
    begin
      P[0] := ((X div 8)*13+(Y div 12)*31) and 255;
      P[1] := ((X div 5)*7+(Y div 12)*19) and 255;
      P[2] := ((X div 8)*17+(Y div 6)*23) and 255;
      Inc(P,3);
    end;
end;

function TSparse.Next(out Frame: TLdFrame): TLdStatus;
var Y: Integer;
begin
  Inc(Image.Info.Sequence);
  Image.Info.TimeMs := GetTickCount64;
  UniqueString(Image.Pixels);
  for Y := 0 to 127 do
    FillChar(Image.Pixels[1+Y*Image.Info.Stride],128*3,(Image.Info.Sequence*17) and 255);
  Frame := Image;
  Result := lsOk;
end;

function TSparse.DescribeDamage(const Info: TLdFrameInfo; out Damage: TLdFrameDamage): TLdStatus;
begin
  Damage := Default(TLdFrameDamage);
  if Info.Sequence<>Image.Info.Sequence then Exit(lsInvalid);
  Damage.Kind := dkRegions;
  Damage.BaseSequence := Info.Sequence-1;
  SetLength(Damage.Areas,1);
  Damage.Areas[0].W := 128;
  Damage.Areas[0].H := 128;
  Result := lsOk;
end;

function TSparse.Backend: string;
begin Result := 'sparse-fhd'; end;
function TSparse.Capabilities: TLdCapabilities;
begin Result := []; end;
procedure TSparse.Close;
begin end;

type
  TDelayPipe = record
    Items: array[0..255] of record
      Wire: RawByteString;
      Due: QWord;
    end;
    Head, Count: Integer;
  end;

procedure Relay(var Pipe: TDelayPipe; const Source, Dest: ILdTransport);
var I: Integer; W: RawByteString; S: TLdStatus; NowMs: QWord;
begin
  NowMs := GetTickCount64;
  while Pipe.Count<Length(Pipe.Items) do
  begin
    S := Source.Receive(W);
    if S=lsAgain then Break;
    Require(S,'relay receive');
    I := (Pipe.Head+Pipe.Count) mod Length(Pipe.Items);
    Pipe.Items[I].Wire := W;
    Pipe.Items[I].Due := NowMs+30;
    Inc(Pipe.Count);
  end;
  while (Pipe.Count>0) and (Pipe.Items[Pipe.Head].Due<=NowMs) do
  begin
    S := Dest.Send(Pipe.Items[Pipe.Head].Wire);
    if S in [lsAgain,lsFull] then Break;
    Require(S,'relay send');
    Pipe.Items[Pipe.Head].Wire := '';
    Pipe.Head := (Pipe.Head+1) mod Length(Pipe.Items);
    Dec(Pipe.Count);
  end;
end;

procedure Run(Policy: TLdDeltaPolicy);
const Key='benchmark-only-token-0123456789-abcdefgh';
var
  O: TLdOptions;
  S: TLdSharing;
  V: TLdViewer;
  A,B,U,D: ILdTransport;
  Up,Down: TDelayPipe;
  SM: TLdSharingMetrics;
  VM: TLdViewerMetrics;
  Started,Deadline,Elapsed,InitialFrames,InitialEncodes,InitialBytes,InitialAvoided: QWord;
  procedure Pump;
  begin
    Relay(Up,D,U);
    Require(S.Step,'sharing');
    Relay(Down,U,D);
    Require(V.Step,'viewer');
    Sleep(2);
  end;
begin
  O := DefaultOptions;
  O.FPS := 60;
  O.MaxFramesInFlight := 8;
  O.DeltaPolicy := Policy;
  O.KeyFrameInterval := 10000;
  S := TLdSharing.Create(TSparse.Create,O);
  V := TLdViewer.Create(TLdLatestFrame.Create);
  Up := Default(TDelayPipe);
  Down := Default(TDelayPipe);
  try
    S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,U,128);
    CreateMemoryPair(D,B,128);
    S.AddPeer(A,Key,'synthetic benchmark');
    V.Connect(B,Key);
    Deadline := GetTickCount64+1000;
    repeat Pump until GetTickCount64>=Deadline;
    InitialFrames := V.Metrics.PresentedFrames;
    InitialEncodes := S.Metrics.EncodeTime.Count;
    InitialBytes := V.NetworkMetrics.VideoReceivedBytes;
    InitialAvoided := S.Metrics.AvoidedFullEncodes;
    Started := GetTickCount64;
    Deadline := Started+4000;
    repeat Pump until GetTickCount64>=Deadline;
    Elapsed := GetTickCount64-Started;
    SM := S.Metrics;
    VM := V.Metrics;
    WriteLn('policy=',Ord(Policy),' jpeg=',S.JpegBackend,
      ' FPS=',(VM.PresentedFrames-InitialFrames)*1000.0/Elapsed:0:2,
      ' full encodes=',SM.EncodeTime.Count-InitialEncodes,
      ' avoided=',SM.AvoidedFullEncodes-InitialAvoided,
      ' Mbps=',(V.NetworkMetrics.VideoReceivedBytes-InitialBytes)*0.008/Elapsed:0:3,
      ' mean ACK ms=',MeanMs(SM.AckTime):0:1,
      ' RTT ms=',MeanMs(V.NetworkMetrics.RoundTripTime):0:1,
      ' superseded jobs=',SM.SupersededEncodingJobs);
  finally
    V.Free; S.Free;
  end;
end;

begin
  Run(ldpExact);
  Run(ldpEstimated);
end.
