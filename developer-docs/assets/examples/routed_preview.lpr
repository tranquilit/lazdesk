program routed_preview;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.capture.displays,
  lazdesk.capture.selection, lazdesk.platform.native, lazdesk.settings,
  lazdesk.sharing;

// Read-only local demonstration. List IDs with display_set first.
// Supply exactly two independently authorized physical display IDs (Windows).
// No recording, control, or network transport is enabled.
procedure Run;
var
  Options: TLdSharingOptions;
  Source, Preview: ILdCapture;
  Control: ILdDisplayCaptureSet;
  Selection: ILdCaptureSelection;
  Sharing: TLdSharing;
  IDs: TLdDisplayIDs;
  Value: TLdShareOptions;
  procedure CaptureNext;
  var
    Before, Deadline: QWord;
    S: TLdStatus;
  begin
    Before := Sharing.Acquisitions;
    Deadline := GetTickCount64 + 5000;
    repeat
      S := Sharing.Step;
      if not (S in [lsOk, lsAgain, lsFull]) then
        Require(S, 'Capture');
      if Sharing.Acquisitions > Before then
        Exit;
      Sleep(10);
    until GetTickCount64 >= Deadline;
    raise ELazDesk.Create('No fresh authorized capture within deadline');
  end;
  procedure PrintActive(const LabelText: string);
  var
    Active: TLdDisplayIDs;
    I: Integer;
  begin
    Active := Control.ActiveDisplays;
    Write(LabelText, ':');
    for I := 0 to High(Active) do
      Write(' ', Active[I]);
    WriteLn;
  end;
begin
  if ParamCount <> 3 then
    raise ELazDesk.Create('Usage: routed_preview gdi|dxgi|auto ID1 ID2 (see display_set)');
  SetLength(IDs, 2);
  IDs[0] := StrToQWord(ParamStr(2));
  IDs[1] := StrToQWord(ParamStr(3));
  Options := DefaultSharingOptions;
  Options.Capture.Backend := ParamStr(1);
  Options.Capture.AllowInput := False;
  Options.Capture.SeparateCursor := False;
  Options.Selection.Kind := skDisplay;
  Options.Selection.DisplayID := IDs[0];
  Options.Preview := Options.Selection;
  Source := CreateNativeDisplayCaptureSet(Options.Capture, IDs);
  Control := Source as ILdDisplayCaptureSet;
  Sharing := nil;
  try
    Sharing := TLdSharing.Create(Source, Options, True);
    Require(Sharing.EnableAutomaticDisplays, 'Enable authorized routing');
    Preview := Sharing.NewPreview;
    Selection := Preview as ILdCaptureSelection;
    CaptureNext;
    PrintActive('Initial authorized catalogue');
    CaptureNext;
    PrintActive('First preview');
    Require(Sharing.RequestDisplay(IDs[1]), 'Request second display');
    CaptureNext;
    // Apply while the requested display is still available in the sample.
    Value := Selection.Options;
    Value.DisplayID := IDs[1];
    Require(Selection.ApplyOptions(Value), 'Select second preview');
    CaptureNext;
    PrintActive('Second preview');
  finally
    if Preview <> nil then
      Preview.Close;
    Selection := nil;
    Preview := nil;
    Control := nil;
    if Sharing <> nil then
      Sharing.Free
    else
      Source.Close;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message);
      ExitCode := 1;
    end;
  end;
end.
