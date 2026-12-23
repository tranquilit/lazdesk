unit lazdesk.options;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core;

type
  /// Estimated comparison avoids a full JPEG encode for ordinary deltas.
  TLdDeltaPolicy = (ldpEstimated, ldpExact, ldpFullOnly);

  /// Initial and live configuration. Monitor 0 means primary/portal selection,
  // -1 means the entire authorized desktop, positive values are 1-based displays.
  TLdOptions = record
    Backend: string;
    Monitor, FPS, Quality, MaxWidth, MaxHeight: Integer;
    IncludeCursor, AllowControl, EnableDelta: Boolean;
    /// Explicit initial-only opt-in for unencrypted test channels; false by default.
    AllowUnprotected: Boolean;
    TileSize: Integer;
    DeltaPolicy: TLdDeltaPolicy;
    /// Estimated candidates must fit this percentage of the last real JPEG.
    DeltaEstimatePercent: Integer;
    /// Send a scrolled area as a copy of the viewer's image and what it reveals.
    ScrollCopy: Boolean;
    /// Per-peer video payload limit, in decimal kbit/s; zero is unlimited.
    VideoKbps: Integer;
    /// Maximum age of an unsent update (ms); repair frames may take longer.
    MaxVideoAgeMs: Integer;
    /// Native capture and JPEG planning run independently of Step when enabled.
    AsyncCapture, AsyncEncoding: Boolean;
    /// Optional parallel complete refresh (independently encoded JPEG strips).
    ParallelFullFrames: Boolean;
    /// Alternate mode: send absolute display JPEGs at individual cadences.
    IndependentDisplays: Boolean;
    /// Indexed by the current transmitted layout (1-based); zero inherits FPS.
    DisplayFPS: array[1..LDMaxDisplays] of Integer;
    /// Optional FPS regulation, with FPS as ceiling. Zero threads selects one.
    Adaptive, SeparateCursor: Boolean;
    JpegThreads: Integer;
    /// Per-peer window of ordered logical images, including the one decoding.
    MaxFramesInFlight: Integer;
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
  Result.DeltaPolicy := ldpEstimated;
  Result.DeltaEstimatePercent := 80;
  Result.ScrollCopy := True;
  Result.MaxVideoAgeMs := 250;
  Result.AsyncCapture := True;
  Result.AsyncEncoding := True;
  Result.JpegThreads := 3;
  Result.MaxFramesInFlight := 3;
  Result.KeyFrameInterval := 10000;
end;

function ValidOptions(const O: TLdOptions): Boolean;
var Rate: Integer;
begin
  Result := (O.Backend <> '') and (O.Monitor >= -1) and
    (O.Monitor <= LDMaxDisplays) and (O.FPS in [1..60]) and
    (O.Quality in [1..100]) and
    (O.DeltaEstimatePercent in [1..100]) and (O.VideoKbps >= 0) and
    (O.VideoKbps <= 1000000) and (O.MaxVideoAgeMs >= 50) and (O.MaxVideoAgeMs <= 5000) and (O.MaxWidth >= 0) and
    (O.MaxWidth <= LDMaxSide) and (O.MaxHeight >= 0) and
    (O.MaxHeight <= LDMaxSide) and (O.JpegThreads in [0..8]) and (O.TileSize >= 64) and
    (O.TileSize <= 1024) and (O.MaxFramesInFlight in [1..LDMaxFramesInFlight]) and (O.KeyFrameInterval >= 1000) and
    (O.KeyFrameInterval <= 60000);
  if Result then
    for Rate in O.DisplayFPS do
      if not (Rate in [0..60]) then Exit(False);
end;

end.
