unit lazdesk.renderer.ppm;

{$mode objfpc}
{$H+}

interface

uses
  lazdesk.core;

/// PPM P6 is a portable uncompressed image, no codec/LCL/transport.
procedure SavePpm(const FileName: string; const Frame: TLdFrame);

implementation

uses
  Classes,
  SysUtils,
  lazdesk.processing;

procedure SavePpm(const FileName: string; const Frame: TLdFrame);
var
  F: TLdFrame;
  S: TFileStream;
  H: RawByteString;
begin
  Require(ConvertFrame(Frame, pfRGB24, F), 'PPM conversion');
  H := 'P6' + #10 + IntToStr(F.Info.Width) + ' ' + IntToStr(F.Info.Height) + #10 + '255' + #10;
  S := TFileStream.Create(FileName, fmCreate);
  try
    S.WriteBuffer(H[1], Length(H));
    S.WriteBuffer(F.Pixels[1], Length(F.Pixels));
  finally
    S.Free;
  end;
end;

end.
