program processing_demo;

{$mode objfpc}
{$H+}

uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.processing,
  lazdesk.renderer.ppm;

// Capture -> crop -> resize -> pixel conversion. No codec or transport.
procedure Run;
var
  Capture: ILdCapture;
  Resize: ILdProcessor;
  Original, Cropped, Thumbnail, Converted: TLdFrame;
  Area: TLdRect;
begin
  Capture := CreateSyntheticCapture(640, 360);
  try
    Require(Capture.Next(Original), 'capture');
    SavePpm('processing-original.ppm', Original);

    Area.X := 160;
    Area.Y := 90;
    Area.W := 320;
    Area.H := 180;
    Require(CropFrame(Original, Area, Cropped), 'crop');
    SavePpm('processing-crop.ppm', Cropped);

    Resize := CreateResize(160, 90);
    Require(Resize.Process(Cropped, Thumbnail), 'resize');
    Require(ConvertFrame(Thumbnail, pfBGRX32, Converted), 'pixel conversion');
    SavePpm('processing-thumbnail.ppm', Converted);
    WriteLn('Original: ', Original.Info.Width, ' x ', Original.Info.Height);
    WriteLn('Crop: ', Cropped.Info.Width, ' x ', Cropped.Info.Height);
    WriteLn('Thumbnail: ', Converted.Info.Width, ' x ', Converted.Info.Height,
      ', stride = ', Converted.Info.Stride, ', BGRX32');
  finally
    Capture.Close;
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
