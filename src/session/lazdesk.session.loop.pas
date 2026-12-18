unit lazdesk.session.loop;

{$mode objfpc}{$H+}{$B-}

interface

uses
  Classes, SyncObjs, SysUtils, lazdesk.core, lazdesk.sharing, lazdesk.viewer;

type
  TLdSharingCommand = procedure(Sharing: TLdSharing) of object;
  TLdViewerCommand = procedure(Viewer: TLdViewer) of object;

  /// Optional independent session owner. Transfers ownership of a not-yet-started
  // facade; every subsequent operation, including Start/Connect and freeing,
  // executes on this thread. Never pass an LCL sink directly: use the
  // TLdPresentationMailbox and present from the GUI thread.
  // Invoke serializes short commands and propagates exceptions. Callbacks
  // must not synchronize to the caller, retain the facade, or reenter Invoke.
  // The host must stop external callers before destroying the loop.
  TLdSessionLoop = class(TThread)
  private
    FSharing: TLdSharing;
    FViewer: TLdViewer;
    FWake,FDone: TEvent;
    FLock,FInvokeLock: TRTLCriticalSection;
    FShareCommand: TLdSharingCommand;
    FViewCommand: TLdViewerCommand;
    FError: string;
    FStopped, FIsSharing,FInitialized,FStarted: Boolean;
    FPollMs: Cardinal;
    procedure Initialize(PollMs: Cardinal);
    procedure RunCommand;
  protected
    procedure Execute; override;
  public
    constructor Create(Sharing: TLdSharing; PollMs: Cardinal = 2); overload;
    constructor Create(Viewer: TLdViewer; PollMs: Cardinal = 2); overload;
    destructor Destroy; override;
    procedure Invoke(Command: TLdSharingCommand); overload;
    procedure Invoke(Command: TLdViewerCommand); overload;
    /// Optional signal from an incoming-data callback. Polling remains the
    // fallback for transports without readiness notifications.
    procedure Wake;
  end;

implementation

procedure TLdSessionLoop.Initialize(PollMs: Cardinal);
begin
  FPollMs := PollMs;
  InitCriticalSection(FLock);
  InitCriticalSection(FInvokeLock);
  FInitialized := True;
  FWake := TEvent.Create(nil,False,False,'');
  FDone := TEvent.Create(nil,False,False,'');
  Start;
  FStarted := True;
end;

constructor TLdSessionLoop.Create(Sharing: TLdSharing; PollMs: Cardinal);
begin
  inherited Create(True);
  if (Sharing=nil) or (Sharing.Status<>lssCreated) or
    (PollMs<1) or (PollMs>20) then raise ELazDesk.Create('Invalid sharing loop');
  FSharing := Sharing;
  FIsSharing := True;
  Initialize(PollMs);
end;

constructor TLdSessionLoop.Create(Viewer: TLdViewer; PollMs: Cardinal);
begin
  inherited Create(True);
  if (Viewer=nil) or (Viewer.State<>vsDisconnected) or
    (PollMs<1) or (PollMs>20) then raise ELazDesk.Create('Invalid viewer loop');
  FViewer := Viewer;
  Initialize(PollMs);
end;

destructor TLdSessionLoop.Destroy;
begin
  if FStarted then
  begin
    Terminate;
    FWake.SetEvent;
    WaitFor;
  end;
  FDone.Free;
  FWake.Free;
  if FInitialized then
  begin
    DoneCriticalSection(FInvokeLock);
    DoneCriticalSection(FLock);
  end;
  inherited Destroy;
end;

procedure TLdSessionLoop.Wake;
begin
  FWake.SetEvent;
end;

procedure TLdSessionLoop.RunCommand;
var
  S: TLdSharingCommand;
  V: TLdViewerCommand;
  Error: string;
begin
  EnterCriticalSection(FLock);
  try
    S := FShareCommand;
    V := FViewCommand;
    FShareCommand := nil;
    FViewCommand := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
  if not Assigned(S) and not Assigned(V) then Exit;
  Error := '';
  try
    if Assigned(S) then S(FSharing) else V(FViewer);
  except
    on E: Exception do Error := E.ClassName+': '+E.Message;
  end;
  EnterCriticalSection(FLock);
  try
    FError := Error;
    FDone.SetEvent;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLdSessionLoop.Execute;
var Delay: Cardinal;
begin
  try
    while not Terminated do
    begin
      RunCommand;
      Delay := 20;
      if FIsSharing then
      begin
        if FSharing.Status in [lssRunning,lssPaused,lssSuspended] then
        begin
          FSharing.Step;
          Delay := FPollMs;
        end;
      end
      else if FViewer.State<>vsDisconnected then
      begin
        FViewer.Step;
        Delay := FPollMs;
      end;
      FWake.WaitFor(Delay);
    end;
  finally
    try
      FreeAndNil(FViewer);
      FreeAndNil(FSharing);
    finally
      EnterCriticalSection(FLock);
      try
        FStopped := True;
        FDone.SetEvent;
      finally
        LeaveCriticalSection(FLock);
      end;
    end;
  end;
end;

procedure TLdSessionLoop.Invoke(Command: TLdSharingCommand);
begin
  if not FIsSharing or not Assigned(Command) or (GetCurrentThreadID=ThreadID) then
    raise ELazDesk.Create('Invalid sharing command');
  EnterCriticalSection(FInvokeLock);
  try
    EnterCriticalSection(FLock);
    try
      if FStopped or Terminated then raise ELazDesk.Create('Session loop stopped');
      FShareCommand := Command;
      FError := '';
      FWake.SetEvent;
    finally
      LeaveCriticalSection(FLock);
    end;
    FDone.WaitFor(High(Cardinal));
    EnterCriticalSection(FLock);
    try
      if FStopped then raise ELazDesk.Create('Session loop stopped');
      if FError<>'' then raise ELazDesk.Create(FError);
    finally
      LeaveCriticalSection(FLock);
    end;
  finally
    LeaveCriticalSection(FInvokeLock);
  end;
end;

procedure TLdSessionLoop.Invoke(Command: TLdViewerCommand);
begin
  if FIsSharing or not Assigned(Command) or (GetCurrentThreadID=ThreadID) then
    raise ELazDesk.Create('Invalid viewer command');
  EnterCriticalSection(FInvokeLock);
  try
    EnterCriticalSection(FLock);
    try
      if FStopped or Terminated then raise ELazDesk.Create('Session loop stopped');
      FViewCommand := Command;
      FError := '';
      FWake.SetEvent;
    finally
      LeaveCriticalSection(FLock);
    end;
    FDone.WaitFor(High(Cardinal));
    EnterCriticalSection(FLock);
    try
      if FStopped then raise ELazDesk.Create('Session loop stopped');
      if FError<>'' then raise ELazDesk.Create(FError);
    finally
      LeaveCriticalSection(FLock);
    end;
  finally
    LeaveCriticalSection(FInvokeLock);
  end;
end;

end.
