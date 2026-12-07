unit kvm_clipboard_base;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  kvm_clipboard_wire;

type
  /// Construct, pump and destroy on ONE owner thread. No LCL access here.
  TKvmClipboardBackend = class
  public
    /// Report whether the native clipboard backend is available.
    function Ready: Boolean; virtual; abstract;
    /// Return the platform clipboard change counter, or zero when unavailable.
    function ChangeStamp: QWord; virtual;  // 0 when the platform has no counter
    /// Advance pending platform clipboard work.
    procedure Pump; virtual;
    /// Cancel any outstanding clipboard read operation.
    procedure CancelRead; virtual;
    /// Read native clipboard text into a portable byte string.
    function ReadText(out Text: RawByteString): TKvmClipResult; virtual; abstract;
    /// Replace the native clipboard text with the supplied payload.
    function WriteText(const Text: RawByteString): TKvmClipResult; virtual; abstract;
  end;

  /// Factory callback returning an owner-thread native clipboard backend.
  TKvmClipboardFactory = function: TKvmClipboardBackend;

implementation

function TKvmClipboardBackend.ChangeStamp: QWord;
begin
  Result := 0;
end;

procedure TKvmClipboardBackend.Pump;
begin
end;

procedure TKvmClipboardBackend.CancelRead;
begin
end;

end.
