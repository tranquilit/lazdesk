program advanced_sharing;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.options, lazdesk.capture, lazdesk.render,
  lazdesk.sharing, lazdesk.viewer, lazdesk.transport, lazdesk.transport.memory;

const
  /// Fixed credentials for process-local synthetic tests only.
  TokenA = 'local-demo-only-0123456789-abcdefgh';
  TokenB = 'local-demo-only-9876543210-abcdefgh';
var
  S: TLdSharing;
  V1,V2: TLdViewer;
  L1,L2,LP: TLdLatestFrame;
  Sink1,Sink2,Preview: ILdFrameSink;
  A,B: ILdTransport;
  O: TLdOptions;
  F1,F2,FP: TLdFrame;
  D: QWord;
  ID1,ID2: QWord;
  Layout: TLdDisplayLayout;
  Area: TLdRect;

procedure Pump(W: Integer);
begin
  D := GetTickCount64 + 10000;
  repeat
    Require(S.Step,'Share');
    Require(V1.Step,'View A');
    Require(V2.Step,'View B');
    if L1.Snapshot(F1) and L2.Snapshot(F2) and LP.Snapshot(FP) and
      (F1.Info.Width = W) and (F2.Info.Width = W) then Exit;
    Sleep(5);
  until GetTickCount64 >= D;
  raise ELazDesk.Create('Frames not delivered before deadline');
end;

begin
  O := DefaultOptions;
  O.Backend := 'synthetic-dual';
  O.Monitor := -1;
  O.MaxWidth := 640;
  O.MaxHeight := 360;
  L1 := TLdLatestFrame.Create;
  L2 := TLdLatestFrame.Create;
  LP := TLdLatestFrame.Create;
  Sink1 := L1;
  Sink2 := L2;
  Preview := LP;
  S := TLdSharing.Create(O);
  V1 := TLdViewer.Create(Sink1);
  V2 := TLdViewer.Create(Sink2);
  try
    if ParamStr(1) <> '' then S.AuditDirectory := ParamStr(1);
    S.Start;
    S.SetPreview(Preview,-1,160,90,5);
    CreateMemoryPair(A,B);
    ID1 := S.AddPeer(A,TokenA,'demo helper A');
    V1.Connect(B,TokenA);
    CreateMemoryPair(A,B);
    ID2 := S.AddPeer(A,TokenB,'demo helper B');
    V2.Connect(B,TokenB);
    Pump(640);
    Layout := V1.Layout;
    if (Length(Layout.Items) <> 2) or not SameDisplayLayout(Layout, V2.Layout) or
       not V1.DisplayBounds(2, Area) or (Area.X <> 320) then
      raise ELazDesk.Create('Both peers must receive the authorized two-display layout');
    O.Monitor := 1;
    O.MaxWidth := 320;
    O.MaxHeight := 180;
    O.Quality := 70;
    S.Configure(O);
    Pump(320);
    Layout := V1.Layout;
    if (Length(Layout.Items) <> 1) or (Layout.Items[0].Id <> 1) or
       V1.DisplayBounds(2, Area) or V2.DisplayBounds(2, Area) then
      raise ELazDesk.Create('Removed display must not be advertised after an epoch');
    WriteLn('Two clients: ',F1.Info.Width,'x',F1.Info.Height,
      '; independent preview: ',FP.Info.Width,'x',FP.Info.Height);
    S.RemovePeer(ID1);
    S.RemovePeer(ID2);
    S.Stop;
  finally
    V2.Free;
    V1.Free;
    S.Free;
    Preview := nil;
    Sink2 := nil;
    Sink1 := nil;
  end;
end.
