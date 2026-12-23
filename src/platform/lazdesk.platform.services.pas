unit lazdesk.platform.services;

{$mode objfpc}
{$H+}
{$B-}

// Cursor, clipboard and display enumeration of the native platform.

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.clipboard,
  lazdesk.cursor,
  lazdesk.desktop,
  kvm_clipboard_base,
  lazdesk.platform.guard;

type
  /// Pointer position and shape inside one authorized native source.
  TLdNativeCursor = class(TInterfacedObject, ILdCursorProvider)
  private
    FContext: ILdNativeContext;
  public
    constructor Create(const Desktop: ILdDesktopContext);
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
  end;

  /// Bounded text exchange with the native clipboard.
  TLdNativeClipboard = class(TInterfacedObject, ILdClipboard, ILdClipboardCancel)
  private
    FBackend: TKvmClipboardBackend;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Pump;
    procedure CancelRead;
    function ReadText(out Text: RawByteString): TLdStatus;
    function WriteText(const Text: RawByteString): TLdStatus;
  end;

  /// Monitors reported by the operating system; grants no access to them.
  TLdNativeDisplays = class(TInterfacedObject, ILdDisplayProvider)
  public
    function Displays(out Items: TLdDisplays): TLdStatus;
  end;

implementation

uses
  SysUtils,
  kvm_clipboard_native,
  kvm_clipboard_wire,
  kvm_monitors;

constructor TLdNativeCursor.Create(const Desktop: ILdDesktopContext);
begin
  inherited Create;
  if not Supports(Desktop, ILdNativeContext, FContext) then
    raise ELazDesk.Create('Expected native desktop context');
end;

function TLdNativeCursor.ReadCursor(out Cursor: TLdCursor): TLdStatus;
begin
  Cursor := Default(TLdCursor);
  if not FContext.Guard.Allows(FContext.Guard.Check) then
    Exit(lsDenied);
  if (FContext.CursorMode = ncmHidden) or FContext.Source.CursorEmbedded then
  begin
    // Nothing to draw separately.
    Cursor.VisibilityKnown := True;
    Exit(lsOk);
  end;
  Result := FContext.Source.ReadCursor(FContext.Surface, Cursor);
end;

function ClipboardStatus(Value: TKvmClipResult): TLdStatus;
begin
  case Value of
    crOk:
      Result := lsOk;
    crSkip, crBusy, crUnchanged, crNoText:
      Result := lsAgain;
    crDenied:
      Result := lsDenied;
    crUnsupported:
      Result := lsUnsupported;
    crTooLarge, crInvalid:
      Result := lsInvalid;
  else
    Result := lsFailed;
  end;
end;

constructor TLdNativeClipboard.Create;
begin
  inherited Create;
  FBackend := CreateClipboardBackend;
  if (FBackend = nil) or not FBackend.Ready then
    raise ELazDesk.Create('Native clipboard unavailable');
end;

destructor TLdNativeClipboard.Destroy;
begin
  FBackend.Free;
  inherited Destroy;
end;

procedure TLdNativeClipboard.Pump;
begin
  FBackend.Pump;
end;

procedure TLdNativeClipboard.CancelRead;
begin
  FBackend.CancelRead;
end;

function TLdNativeClipboard.ReadText(out Text: RawByteString): TLdStatus;
begin
  Result := ClipboardStatus(FBackend.ReadText(Text));
  if (Result = lsOk) and not ValidText(Text) then
    Result := lsInvalid;
  if Result <> lsOk then
    Text := '';
end;

function TLdNativeClipboard.WriteText(const Text: RawByteString): TLdStatus;
begin
  if not ValidText(Text) then
    Exit(lsInvalid);
  Result := ClipboardStatus(FBackend.WriteText(Text));
end;

function TLdNativeDisplays.Displays(out Items: TLdDisplays): TLdStatus;
var
  Monitors: TKvmMonitors;
  I: Integer;
begin
  Items := nil;
  Monitors := EnumerateMonitors;
  if Length(Monitors) = 0 then
    Exit(lsUnsupported);
  SetLength(Items, Length(Monitors));
  for I := 0 to High(Monitors) do
  begin
    Items[I].Id := Monitors[I].NativeID;
    Items[I].Name := Monitors[I].Name;
    Items[I].Bounds.X := Monitors[I].Bounds.X;
    Items[I].Bounds.Y := Monitors[I].Bounds.Y;
    Items[I].Bounds.W := Monitors[I].Bounds.W;
    Items[I].Bounds.H := Monitors[I].Bounds.H;
    Items[I].PixelWidth := Monitors[I].PixelW;
    Items[I].PixelHeight := Monitors[I].PixelH;
  end;
  Result := lsOk;
end;

end.
