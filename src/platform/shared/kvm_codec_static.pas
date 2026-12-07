unit kvm_codec_static;

{$mode objfpc}
{$H+}

interface

uses
  ctypes;

{$LINKLIB kvm_codec}
{$I kvm_codec_link.inc}
type
  /// Pointer to a native C size value used by the codec bridge ABI.
  PKvmSize = ^csize_t;

/// Return the linked native video codec bridge ABI version.
function KvmCodecAbi: cuint32; cdecl; external name 'lazdesk_codec_abi';
/// Open a native encoder with the supplied codec parameters.
function KvmEncoderOpen(Name, Device: PAnsiChar; W, H, FPS, Kbps: cint; Error: PAnsiChar;
  Cap: csize_t): Pointer; cdecl; external name 'lazdesk_encoder_open';

/// Encode source RGB pixels through the native bridge.
function KvmEncode(Handle, RGB: Pointer; RGBSize: csize_t; Dest: Pointer; Cap: csize_t;
  Written: PKvmSize; Error: PAnsiChar; ErrorCap: csize_t): cint; cdecl;
  external name 'lazdesk_encode';

/// Encode source BGR24 pixels through the native bridge.
function KvmEncodeBgr24(Handle, RGB: Pointer; RGBSize: csize_t; Dest: Pointer; Cap: csize_t;
  Written: PKvmSize; Error: PAnsiChar; ErrorCap: csize_t): cint; cdecl;
  external name 'lazdesk_encode_bgr24';

/// Decode a native access unit to BGRX32 pixels.
function KvmDecodeBgrx32(Handle, Data: Pointer; Size: csize_t; W, H: cint; Dest: Pointer;
  Cap: csize_t; Error: PAnsiChar; ErrorCap: csize_t): cint; cdecl; external name
  'lazdesk_decode_bgrx32';

/// Close the native encoder handle.
procedure KvmEncoderClose(Handle: Pointer); cdecl; external name 'lazdesk_encoder_close';
/// Open a native decoder handle.
function KvmDecoderOpen(Error: PAnsiChar; Cap: csize_t): Pointer; cdecl;
  external name 'lazdesk_decoder_open';

/// Decode a native access unit to packed RGB pixels.
function KvmDecode(Handle, Data: Pointer; Size: csize_t; W, H: cint; Dest: Pointer; Cap: csize_t;
  Error: PAnsiChar; ErrorCap: csize_t): cint; cdecl; external name 'lazdesk_decode';

/// Close the native decoder handle.
procedure KvmDecoderClose(Handle: Pointer); cdecl; external name 'lazdesk_decoder_close';

implementation

end.
