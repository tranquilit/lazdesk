program test_p123_win_present;
{$mode objfpc}{$H+}{$pointermath on}
uses Windows, SysUtils, Types, kvm_surface, kvm_wire, kvm_present_win;
procedure Check(Value: Boolean; const MessageText: string);
begin if not Value then raise Exception.Create(MessageText); end;
var DC,Screen: HDC; DIB: HBITMAP; Old: HGDIOBJ; Bits: Pointer;
    BI: TBitmapInfo; S: TKvmSurface; P: PByte; I,X,Y: Integer;
    Presenter: TKvmWinPresenter;
    Shape: TKvmCursorShape;
    Background: Byte;
procedure CheckRGB(X,Y,B,G,R: Integer; const Msg: string);
var Pixel: PByte;
begin
  Pixel:=PByte(Bits)+(Y*16+X)*4;
  Check((Pixel[0]=B) and (Pixel[1]=G) and (Pixel[2]=R),Msg);
end;
begin
  DC:=0; DIB:=0; Old:=0; Screen:=GetDC(0);
  try
    Check(Screen<>0,'GetDC'); DC:=CreateCompatibleDC(Screen); Check(DC<>0,'CreateDC');
    FillChar(BI,SizeOf(BI),0); BI.bmiHeader.biSize:=SizeOf(TBitmapInfoHeader);
    BI.bmiHeader.biWidth:=16; BI.bmiHeader.biHeight:=-16;
    BI.bmiHeader.biPlanes:=1; BI.bmiHeader.biBitCount:=32;
    BI.bmiHeader.biCompression:=BI_RGB;
    DIB:=CreateDIBSection(Screen,BI,DIB_RGB_COLORS,Bits,0,0);
    Check((DIB<>0) and (Bits<>nil),'CreateDIBSection'); Old:=SelectObject(DC,DIB);
    Check(AllocateSurface(S,16,16),'Allocate');
    for I:=0 to 255 do
    begin
      S.Pixels[I*4+1]:=#30; S.Pixels[I*4+2]:=#110;
      S.Pixels[I*4+3]:=#210; S.Pixels[I*4+4]:=#255;
    end;
    Check(PaintWindowsSurface(DC,S,0,0,16,16),'Native presentation'); GdiFlush;
    P:=PByte(Bits);
    for I:=0 to 255 do
    begin
      Check((P[0]=30) and (P[1]=110) and (P[2]=210),'Native GDI channel mismatch'); Inc(P,4);
    end;
    Check(PaintWindowsSurface(DC,S,0,0,8,8),'HALFTONE presentation');

    Presenter:=TKvmWinPresenter.Create;
    try
      Check(Presenter.Update(S,Rect(0,0,16,16)),'Persistent full update');
      Check(Presenter.Paint(DC,0,0,16,16),'Persistent full paint'); GdiFlush;
      P:=PByte(Bits);
      Check((P[0]=30) and (P[1]=110) and (P[2]=210),'Persistent initial pixel');

      // Change one pixel outside the advertised damage and a 4x4 dirty area.
      // The outside pixel must remain unchanged in the persistent DIB.
      S.Pixels[1]:=#99; S.Pixels[2]:=#98; S.Pixels[3]:=#97;
      for Y:=4 to 7 do for X:=4 to 7 do
      begin
        I:=(Y*16+X)*4;
        S.Pixels[I+1]:=#7; S.Pixels[I+2]:=#8; S.Pixels[I+3]:=#9; S.Pixels[I+4]:=#255;
      end;
      Check(Presenter.Update(S,Rect(4,4,8,8)),'Persistent dirty update');
      Check(Presenter.Paint(DC,0,0,16,16),'Persistent dirty paint'); GdiFlush;
      P:=PByte(Bits);
      Check((P[0]=30) and (P[1]=110) and (P[2]=210),
        'Pixels outside dirty rectangle were recopied');
      P:=PByte(Bits)+(5*16+5)*4;
      Check((P[0]=7) and (P[1]=8) and (P[2]=9),'Dirty rectangle was not updated');

      // A cursor with all four monochrome AND/XOR operations. Asymmetric
      // placement checks row order and the hotspot as well as inversion.
      ClearCursorShape(Shape);
      Shape.Revision:=1; Shape.Width:=8; Shape.Height:=4;
      Shape.HotX:=1; Shape.HotY:=1;
      SetLength(Shape.Pixels,8*4*4);
      FillChar(Shape.Pixels[1],Length(Shape.Pixels),0);
      Shape.Pixels[1]:=#255; Shape.Pixels[2]:=#255;
      Shape.Pixels[3]:=#255; Shape.Pixels[4]:=#0;
      Shape.Pixels[12]:=#255; // black at source x=2
      Shape.Pixels[13]:=#255; Shape.Pixels[14]:=#255;
      Shape.Pixels[15]:=#255; Shape.Pixels[16]:=#255; // white at x=3
      Check(Presenter.UpdateCursor(Shape),'Install monochrome invert cursor');
      for Background in [0, 64, 255] do
      begin
        GdiFlush;
        P:=PByte(Bits);
        for I:=0 to 255 do
        begin
          P[0]:=Background; P[1]:=Background; P[2]:=Background; P[3]:=255;
          Inc(P,4);
        end;
        Check(Presenter.PaintCursor(DC,3,3,8,4),'Paint invert cursor');
        GdiFlush;
        CheckRGB(2,2,255-Background,255-Background,255-Background,'XOR pixel');
        CheckRGB(3,2,Background,Background,Background,'Transparent pixel');
        CheckRGB(4,2,0,0,0,'Black pixel');
        CheckRGB(5,2,255,255,255,'White pixel');
        CheckRGB(2,5,Background,Background,Background,'AND/XOR row order');
      end;
      Inc(Shape.Revision);
      Shape.Pixels[1]:=#0; Shape.Pixels[2]:=#0;
      Shape.Pixels[3]:=#255; Shape.Pixels[4]:=#255;
      Check(Presenter.UpdateCursor(Shape),'Return to alpha cursor');
      Check(Presenter.PaintCursor(DC,3,3,8,4),'Paint normal alpha cursor');
      GdiFlush;
      CheckRGB(2,2,0,0,255,'Normal cursor after inverted cursor');
    finally
      Presenter.Free;
    end;
    WriteLn('PASS: Windows persistent DIB, partial dirty updates and scaled GDI path');
  finally
    if (DC<>0) and (Old<>0) then SelectObject(DC,Old);
    if DIB<>0 then DeleteObject(DIB);
    if DC<>0 then DeleteDC(DC);
    if Screen<>0 then ReleaseDC(0,Screen);
  end;
end.
