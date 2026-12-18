unit lazdesk.options;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core;

type
  /// Initial and live configuration. Monitor 0 means primary/portal selection,
  // -1 means the entire authorized desktop, positive values are 1-based displays.
  TLdOptions = record
    Backend: string;
    Monitor, FPS, Quality, MaxWidth, MaxHeight: Integer;
    IncludeCursor, AllowControl, EnableDelta: Boolean;
    /// Explicit initial-only opt-in for unencrypted test channels; false by default.
    AllowUnprotected: Boolean;
    TileSize: Integer;
    /// Optional FPS regulation, with FPS as ceiling. Zero threads selects one.
    Adaptive, SeparateCursor: Boolean;
    JpegThreads: Integer;
    KeyFrameInterval: Cardinal; // milliseconds
  end;

/// Default viewing-only settings: auto, 15 FPS, JPEG 80, up to 1080p.
function DefaultOptions: TLdOptions;
/// Reject invalid options before any native operation.
function ValidOptions(const O: TLdOptions): Boolean;

implementation

function DefaultOptions: TLdOptions;
begin
  Result := Default(TLdOptions);
  Result.Backend := 'auto';
  Result.FPS := 15;
  Result.Quality := 80;
  Result.MaxWidth := 1920;
  Result.MaxHeight := 1080;
  Result.IncludeCursor := True;
  Result.EnableDelta := True;
  Result.TileSize := 128;
  Result.JpegThreads := 3;
  Result.KeyFrameInterval := 10000;
end;

function ValidOptions(const O: TLdOptions): Boolean;
begin
  Result := (O.Backend <> '') and (O.Monitor >= -1) and
    (O.Monitor <= LDMaxDisplays) and (O.FPS in [1..60]) and
    (O.Quality in [1..100]) and (O.MaxWidth >= 0) and
    (O.MaxWidth <= LDMaxSide) and (O.MaxHeight >= 0) and
    (O.MaxHeight <= LDMaxSide) and (O.JpegThreads in [0..8]) and (O.TileSize >= 64) and
    (O.TileSize <= 1024) and (O.KeyFrameInterval >= 1000) and
    (O.KeyFrameInterval <= 60000);
end;

end.
