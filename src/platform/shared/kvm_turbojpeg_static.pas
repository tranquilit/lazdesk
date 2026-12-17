unit kvm_turbojpeg_static;

{$mode objfpc}
{$H+}
{$I kvm_build.inc}

interface

{$IFDEF KVM_TURBOJPEG_LINKED}

uses
  ctypes;

{$LINKLIB kvm_turbojpeg}
{$I kvm_turbojpeg_link.inc}
type
  /// Pointer to a native unsigned C long used by TurboJPEG.
  PKvmULong = ^culong;

  /// Pointer to a native byte-buffer pointer used by TurboJPEG.
  PPKvmByte = ^PByte;

/// Linked TurboJPEG binding creating a compression handle.
function KvmTjInitCompress: Pointer; cdecl; external name 'tjInitCompress';
/// Linked TurboJPEG binding creating a decompression handle.
function KvmTjInitDecompress: Pointer; cdecl; external name 'tjInitDecompress';
/// Linked TurboJPEG binding releasing a native handle.
function KvmTjDestroy(Handle: Pointer): cint; cdecl; external name 'tjDestroy';
/// Linked TurboJPEG binding computing maximum JPEG buffer size.
function KvmTjBufSize(W, H, Subsample: cint): culong; cdecl; external name 'tjBufSize';
/// Linked TurboJPEG binding compressing source pixels.
function KvmTjCompress(Handle: Pointer; Pixels: PByte; W, Pitch, H, PixelFormat: cint;
  Jpeg: PPKvmByte; Size: PKvmULong; Subsample, Quality, Flags: cint): cint; cdecl;
  external name 'tjCompress2';

/// Linked TurboJPEG binding retrieving an error string.
function KvmTjError(Handle: Pointer): PAnsiChar; cdecl; external name 'tjGetErrorStr2';
/// Linked TurboJPEG binding reading JPEG dimensions and format metadata.
function KvmTjHeader(Handle: Pointer; Buffer: PByte; Size: culong; out W, H, Subsample,
  ColorSpace: cint): cint; cdecl; external name 'tjDecompressHeader3';

/// Linked TurboJPEG binding decoding JPEG pixels.
function KvmTjDecompress(Handle: Pointer; Buffer: PByte; Size: culong; Pixels: PByte; W, Pitch, H,
  PixelFormat, Flags: cint): cint; cdecl; external name 'tjDecompress2';

{$ENDIF}

implementation

end.
