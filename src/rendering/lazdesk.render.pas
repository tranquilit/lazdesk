unit lazdesk.render;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core;

type
  /// Consumer of complete portable frame values.
  ILdFrameSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1A}']
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  /// Optional invalidation of locally retained pixels, owner thread unless the
  // sink documents otherwise. Clear is used on revocation and epoch changes.
  ILdFrameClearSink = interface
    ['{EFAD7E24-72BC-46E8-AFB7-E9ACDFB9A244}']
    /// Discard retained or displayed frame state.
    procedure ClearFrame;
  end;

  /// Consumer of encoded frame values.
  ILdEncodedSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1B}']
    /// Deliver an encoded frame to the consumer.
    function ConsumeEncoded(const Encoded: TLdEncoded):
      TLdStatus;
  end;

  /// Thread-safe latest-frame holder for a producer and snapshot reader.
  TLdLatestFrame = class(TInterfacedObject, ILdFrameSink, ILdFrameClearSink)
  private
    FLock: TRTLCriticalSection;
    FFrame: TLdFrame;
  public
    /// Initialize the latest-frame holder and its lock.
    constructor Create;
    /// Release the retained frame and synchronization resources.
    destructor Destroy; override;
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
    /// Discard retained or displayed frame state.
    procedure ClearFrame;
    /// Read the currently retained immutable frame, if available.
    function Snapshot(out Frame: TLdFrame): Boolean;
  end;

implementation

constructor TLdLatestFrame.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TLdLatestFrame.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TLdLatestFrame.Consume(const Frame: TLdFrame): TLdStatus;
begin
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  EnterCriticalSection(FLock);
  try
    FFrame := Frame;
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := lsOk;
end;

procedure TLdLatestFrame.ClearFrame;
begin
  EnterCriticalSection(FLock);
  try
    FFrame := Default(TLdFrame);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdLatestFrame.Snapshot(out Frame: TLdFrame): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Frame := FFrame;
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := ValidFrame(Frame);
end;

end.
