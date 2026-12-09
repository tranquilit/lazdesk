unit lazdesk.transport.memory;

{$mode objfpc}
{$H+}

interface

uses
  lazdesk.transport;

/// Create two connected in-memory message transports for portable tests and local sessions.
procedure CreateMemoryPair(out A, B: ILdTransport; Capacity: Integer = 16);

implementation

uses
  lazdesk.core;

type
  TLdMemory = class(TInterfacedObject, ILdTransport, ILdTransportAbort)
  private
    FIn, FOut: ILdMailbox;
  public
    constructor Create(const I, O: ILdMailbox);
    destructor Destroy; override;
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Abort;
    procedure Close;
  end;

constructor TLdMemory.Create(const I, O: ILdMailbox);
begin
  inherited Create;
  FIn := I;
  FOut := O;
end;

destructor TLdMemory.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TLdMemory.Send(const Data: RawByteString): TLdStatus;
begin
  if not Connected then
    Exit(lsClosed);
  Result := FOut.Push(Data);
end;

function TLdMemory.Receive(out Data: RawByteString): TLdStatus;
begin
  Result := FIn.Pop(Data);
end;

function TLdMemory.Connected: Boolean;
begin
  Result := FIn.Open and FOut.Open;
end;

function TLdMemory.Security: TLdChannelSecurity;
begin
  Result := csLocalMemory;
end;

function TLdMemory.MaxMessage: Integer;
begin
  Result := LDMaxPayload;
end;

procedure TLdMemory.Abort;
begin
  Close;
end;

procedure TLdMemory.Close;
begin
  FIn.Close;
  FOut.Close;
end;

procedure CreateMemoryPair(out A, B: ILdTransport; Capacity: Integer);
var
  I, O: ILdMailbox;
begin
  I := CreateMailbox(Capacity);
  O := CreateMailbox(Capacity);
  A := TLdMemory.Create(I, O);
  B := TLdMemory.Create(O, I);
end;

end.
