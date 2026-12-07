unit lazdesk.clipboard;

{$mode objfpc}
{$H+}

interface

uses
  lazdesk.core;

type
  /// Portable owner-thread interface for text clipboard operations.
  ILdClipboard = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A19}']
    /// Allow the backend to advance pending clipboard work.
    procedure Pump;
    /// Read text from the clipboard, or return an operation status.
    function ReadText(out Text: RawByteString): TLdStatus;
    /// Replace clipboard text with the supplied validated text payload.
    function WriteText(const Text: RawByteString): TLdStatus;
  end;

  /// Optional: cancel a native asynchronous read when the requester leaves
  // or the transaction deadline expires. Called on the clipboard owner thread.
  ILdClipboardCancel = interface
    ['{D2872853-01CD-48B9-88E1-B8EFB3376CC2}']
    /// Cancel an outstanding clipboard read when supported.
    procedure CancelRead;
  end;

/// Validate the UTF-8 clipboard payload against the supported limits.
function ValidText(const S: RawByteString): Boolean;
/// Create an in-memory clipboard implementation for tests and portable use.
function CreateMemoryClipboard: ILdClipboard;

implementation

type
  TLdClipboard = class(TInterfacedObject, ILdClipboard)
  private
    FText: RawByteString;
  public
    procedure Pump;
    function ReadText(out Text: RawByteString): TLdStatus;
    function WriteText(const Text: RawByteString): TLdStatus;
  end;

function ValidText(const S: RawByteString): Boolean;
var
  I, J, N: Integer;
  B: Byte;
  C, Min: Cardinal;
begin
  Result := False;
  if Length(S) > LDMaxText then
    Exit;
  I := 1;
  while I <= Length(S) do
  begin
    B := Ord(S[I]);
    Inc(I);
    if B = 0 then
      Exit;
    if B < 128 then
      Continue;
    if (B >= $c2) and (B <= $df) then
    begin
      N := 1;
      C := B and 31;
      Min := $80;
    end
    else if (B >= $e0) and (B <= $ef) then
    begin
      N := 2;
      C := B and 15;
      Min := $800;
    end
    else if (B >= $f0) and (B <= $f4) then
    begin
      N := 3;
      C := B and 7;
      Min := $10000;
    end
    else
      Exit;
    if Length(S) - I + 1 < N then
      Exit;
    for J := 1 to N do
    begin
      B := Ord(S[I]);
      Inc(I);
      if (B and $c0) <> $80 then
        Exit;
      C := (C shl 6) or (B and 63);
    end;
    if (C < Min) or (C > $10ffff) or ((C >= $d800) and (C <= $dfff)) then
      Exit;
  end;
  Result := True;
end;

procedure TLdClipboard.Pump;
begin
end;

function TLdClipboard.ReadText(out Text: RawByteString): TLdStatus;
begin
  Text := FText;
  Result := lsOk;
end;

function TLdClipboard.WriteText(const Text: RawByteString): TLdStatus;
begin
  if not ValidText(Text) then
    Exit(lsInvalid);
  FText := Text;
  Result := lsOk;
end;

function CreateMemoryClipboard: ILdClipboard;
begin
  Result := TLdClipboard.Create;
end;

end.
