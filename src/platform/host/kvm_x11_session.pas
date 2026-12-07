unit kvm_x11_session;

{$mode objfpc}
{$H+}

interface

uses
  Dynlibs;

/// All Xlib calls in the server are serialized, including temporary error
// traps around MIT-SHM. There is one persistent connection, not one/event.
function LockX11: Pointer;
/// Release the shared X11 session lock acquired by LockX11.
procedure UnlockX11;
/// Close the shared X11 session and release its display connection.
procedure CloseX11Session;
/// Call with the X11 lock held. The library stays loaded until finalization.
function X11ExtensionLibrary(const Name: string): TLibHandle;
/// Return the generation of the shared X11 connection.
function X11SessionGeneration: QWord;

implementation

uses
  SysUtils,
  kvm_x11_api;

type
  TX11Extension = record
    Name: string;
    Handle: TLibHandle;
  end;

var
  Guard: TRTLCriticalSection;
  Display: Pointer = nil;
  Generation: QWord;
  Extensions: array of TX11Extension;

function X11ExtensionLibrary(const Name: string): TLibHandle;
var
  I: Integer;
begin
  for I := 0 to High(Extensions) do
    if Extensions[I].Name = Name then
      Exit(Extensions[I].Handle);
  Result := LoadLibrary(Name);
  if Result = NilHandle then
    Exit;
  I := Length(Extensions);
  SetLength(Extensions, I + 1);
  Extensions[I].Name := Name;
  Extensions[I].Handle := Result;
end;

procedure ReleaseX11Extensions;
var
  I: Integer;
begin
  // Xlib may invoke extension close hooks from XCloseDisplay. Never dlclose
  // an extension while a display which used it is still alive.
  for I := High(Extensions) downto 0 do
    UnloadLibrary(Extensions[I].Handle);
  Extensions := nil;
end;

function X11SessionGeneration: QWord;
begin
  Result := Generation;
end;

function LockX11: Pointer;
begin
  EnterCriticalSection(Guard);
  if Display = nil then
  begin
    Display := XOpenDisplay(nil);
    if Display <> nil then
      Inc(Generation);
  end;
  Result := Display;
end;

procedure UnlockX11;
begin
  LeaveCriticalSection(Guard);
end;

procedure CloseX11Session;
begin
  EnterCriticalSection(Guard);
  try
    if Display <> nil then
      XCloseDisplay(Display);
    Display := nil;
  finally
    LeaveCriticalSection(Guard);
  end;
end;

initialization
  InitCriticalSection(Guard);

finalization
  CloseX11Session;
  ReleaseX11Extensions;
  DoneCriticalSection(Guard);
end.
