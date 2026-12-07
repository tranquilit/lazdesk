unit lazdesk.worker;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  Classes,
  SysUtils,
  lazdesk.core,
  lazdesk.pipeline;

type
  /// Factory is invoked ON worker thread. Owns/free pipeline on same thread.
  // Sink implementations must either be worker-safe or enqueue for UI.
  TLdPipelineFactory = function: TLdPipeline;

  /// Background worker which creates and drives its own capture pipeline.
  TLdPipelineWorker = class(TThread)
  private
    FFactory: TLdPipelineFactory;
    FInterval: Integer;
    FLock: TRTLCriticalSection;
    FError: string;
    FStats: TLdPipelineStats;
  protected
    /// Construct and step the pipeline within its owner worker thread.
    procedure Execute; override;
  public
    /// Create a suspended pipeline worker; the caller explicitly starts it after construction.
    constructor Create(Factory: TLdPipelineFactory;
      FPS: Integer);
    /// Terminate and join the worker before releasing its state.
    destructor Destroy; override;
    /// Return the worker's recorded failure diagnostic.
    function ErrorText: string;
    /// Return the most recently published pipeline statistics.
    function Stats: TLdPipelineStats;
  end;

implementation

constructor TLdPipelineWorker.Create(Factory: TLdPipelineFactory; FPS: Integer);
begin
  inherited Create(True);
  InitCriticalSection(FLock);
  FreeOnTerminate := False;
  // Must validate before Start; caller explicitly starts and joins.
  if not Assigned(Factory) or (FPS < 1) or (FPS > 60) then
    raise ELazDesk.Create('Worker settings');
  FFactory := Factory;
  FInterval := 1000 div FPS;
end;

destructor TLdPipelineWorker.Destroy;
begin
  Terminate;
  inherited Destroy;
  DoneCriticalSection(FLock);
end;

procedure TLdPipelineWorker.Execute;
var
  P: TLdPipeline;
  S: TLdStatus;
  T: QWord;
begin
  P := nil;
  try
    try
      if Terminated then
        Exit;
      P := FFactory();
      if P = nil then
        raise ELazDesk.Create('Missing pipeline');
      while not Terminated do
      begin
        T := GetTickCount64;
        S := P.Step;
        EnterCriticalSection(FLock);
        try
          FStats := P.Stats;
        finally
          LeaveCriticalSection(FLock);
        end;
        if not (S in [lsOk, lsAgain, lsFull]) then
          raise ELazDesk.Create(StatusText(S));
        while not Terminated and (GetTickCount64 - T < QWord(FInterval)) do
          Sleep(5);
      end;
    except
      on E: Exception do
      begin
        EnterCriticalSection(FLock);
        try
          FError := E.Message;
        finally
          LeaveCriticalSection(FLock);
        end;
      end;
    end;
  finally
    P.Free;
  end;
end;

function TLdPipelineWorker.ErrorText: string;
begin
  EnterCriticalSection(FLock);
  try
    Result := FError;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdPipelineWorker.Stats: TLdPipelineStats;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStats;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
