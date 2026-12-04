unit lazdesk.protocol;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.input,
  lazdesk.serialization;

type
  TLdMessageKind = (mkHello, mkAccepted, mkFrame, mkInput, mkResetInput, mkHeartbeat,
    mkClipboardRead, mkClipboardWrite, mkClipboardReply, mkFrameAck, mkClose, mkDelta, mkCursor,
    mkTextRequest, mkTextReceipt, mkFrameNack, mkVideoFragment, mkVideoProgress,
    mkDesktopEpoch, mkDisplayLayout, mkControlRequest, mkControlState,
    mkShortcutRequest, mkShortcutReceipt);
  TLdMessage = record
    Kind: TLdMessageKind;
    Data: RawByteString;
  end;

  ILdProtocol = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1F}']
    function Pack(Kind: TLdMessageKind;
      const Data: RawByteString): RawByteString;
    function Unpack(const Data: RawByteString; out Msg: TLdMessage): Boolean;
  end;

function CreateProtocol: ILdProtocol;
function PackInput(const E: TLdInputEvent): RawByteString;
function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
function PackAck(Seq: QWord): RawByteString;
function UnpackAck(const S: RawByteString; out Seq: QWord): Boolean;
function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;

function PackShortcutKeys(const Keys: array of Word): RawByteString;
function UnpackShortcutKeys(const Data: RawByteString; out Keys: TLdShortcutKeys): Boolean;
function PackShortcutReceipt(const Receipt: TLdShortcutReceipt): RawByteString;
function UnpackShortcutReceipt(const Data: RawByteString; out Receipt: TLdShortcutReceipt): Boolean;

function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
function UnpackDisplayLayout(const S: RawByteString;
  out L: TLdDisplayLayout): Boolean;

implementation

type
  TLdProtocol = class(TInterfacedObject, ILdProtocol)
  public
    function Pack(Kind: TLdMessageKind; const Data: RawByteString): RawByteString;
    function Unpack(const Data: RawByteString; out Msg: TLdMessage): Boolean;
  end;

function TLdProtocol.Pack(Kind: TLdMessageKind; const Data: RawByteString): RawByteString;
begin
  Result := '';
  if Length(Data) > LDMaxPayload - 8 then
    Exit;
  SetLength(Result, 8 + Length(Data));
  Result[1] := 'L';
  Result[2] := 'D';
  Result[3] := AnsiChar(LDVersion);
  Result[4] := AnsiChar(Ord(Kind));
  Put32(Result, 5, Length(Data));
  if Data <> '' then
    Move(Data[1], Result[9], Length(Data));
end;

function TLdProtocol.Unpack(const Data: RawByteString; out Msg: TLdMessage): Boolean;
begin
  Msg := Default(TLdMessage);
  Result := False;
  if (Length(Data) < 8) or (Length(Data) > LDMaxPayload) then
    Exit;
  if (Data[1] <> 'L') or (Data[2] <> 'D') or (Ord(Data[3]) <> LDVersion) or
    (Ord(Data[4]) > Ord(High(TLdMessageKind))) or (Get32(Data, 5) <> Cardinal(Length(Data) -
    8)) then
    Exit;
  Msg.Kind := TLdMessageKind(Ord(Data[4]));
  Msg.Data := Copy(Data, 9, Length(Data) - 8);
  Result := True;
end;

function CreateProtocol: ILdProtocol;
begin
  Result := TLdProtocol.Create;
end;

function PackAck(Seq: QWord): RawByteString;
begin
  SetLength(Result, 8);
  Put64(Result, 1, Seq);
end;

function UnpackAck(const S: RawByteString; out Seq: QWord): Boolean;
begin
  Seq := 0;
  Result := Length(S) = 8;
  if Result then
    Seq := Get64(S, 1);
end;

function PackInput(const E: TLdInputEvent): RawByteString;
begin
  Result := lazdesk.serialization.PackInput(E);
end;

function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
begin
  Result := lazdesk.serialization.UnpackInput(S, E);
end;

function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
begin
  Result := lazdesk.serialization.PackTextReceipt(Receipt);
end;

function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;
begin
  Result := lazdesk.serialization.UnpackTextReceipt(S, Receipt);
end;

function PackShortcutKeys(const Keys: array of Word): RawByteString;
var
  Events: TLdInputEvents;
  I: Integer;
begin
  Result := '';
  if not BuildShortcut(Keys, Events) then Exit;
  SetLength(Result, Length(Keys));
  for I := 0 to High(Keys) do Result[I + 1] := AnsiChar(Keys[I]);
end;

function UnpackShortcutKeys(const Data: RawByteString; out Keys: TLdShortcutKeys): Boolean;
var
  I: Integer;
  Events: TLdInputEvents;
begin
  Keys := nil;
  if (Length(Data) < 1) or (Length(Data) > LDMaxShortcutKeys) then Exit(False);
  SetLength(Keys, Length(Data));
  for I := 0 to High(Keys) do Keys[I] := Ord(Data[I + 1]);
  Result := BuildShortcut(Keys, Events);
  if not Result then Keys := nil;
end;

function PackShortcutReceipt(const Receipt: TLdShortcutReceipt): RawByteString;
var
  R: TLdTextReceipt;
begin
  Result := '';
  if (Receipt.Requested < 2) or (Receipt.Requested > 2 * LDMaxShortcutKeys) or
     Odd(Receipt.Requested) then Exit;
  R.RequestId := Receipt.RequestId;
  R.Requested := Receipt.Requested;
  R.Injected := Receipt.Applied;
  R.Status := Receipt.Status;
  Result := lazdesk.serialization.PackTextReceipt(R);
end;

function UnpackShortcutReceipt(const Data: RawByteString; out Receipt: TLdShortcutReceipt): Boolean;
var
  R: TLdTextReceipt;
begin
  Receipt := Default(TLdShortcutReceipt);
  Result := lazdesk.serialization.UnpackTextReceipt(Data, R) and
    (R.Requested >= 2) and (R.Requested <= 2 * LDMaxShortcutKeys) and not Odd(R.Requested);
  if Result then
  begin
    Receipt.RequestId := R.RequestId;
    Receipt.Requested := R.Requested;
    Receipt.Applied := R.Injected;
    Receipt.Status := R.Status;
  end;
end;

function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
begin
  Result := lazdesk.serialization.PackDisplayLayout(L);
end;

function UnpackDisplayLayout(const S: RawByteString; out L: TLdDisplayLayout): Boolean;
begin
  Result := lazdesk.serialization.UnpackDisplayLayout(S, L);
end;

end.
