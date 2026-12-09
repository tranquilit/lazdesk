unit lazdesk.audit;

{$mode objfpc}{$H+}{$B-}

interface

uses
  Classes,
  SysUtils,
  lazdesk.core;

type
  /// Local append-only JSONL journal. Each instance creates a new file exclusively.
  // Only the assisted host owns this object. Event details must not contain secrets.
  TLdAuditLog = class
  private
    fStream: THandleStream;
    fHandle: THandle;
    fFileName, fSession, fPeer: string;
    fStart, fSequence, fBytes: QWord;
    fHealthy: Boolean;
  public
    /// Create a restricted new file in the host-controlled directory.
    constructor Create(const Directory, Peer: string);
    /// Close the file; session.end must be explicitly appended by the owner.
    destructor Destroy; override;
    /// Append one event; false is terminal and must prevent further remote actions.
    function Append(const EventName, Actor, Detail, Outcome: string): Boolean;
    /// True until the first write failure.
    property Healthy: Boolean read fHealthy;
    /// Path of this session journal.
    property FileName: string read fFileName;
  end;

/// Quote a UTF-8 string for JSON without interpreting its contents.
function AuditQuote(const S: string): string;

implementation

uses
  DateUtils,
  lazdesk.clipboard
  {$IFDEF WINDOWS}, Windows{$ELSE}, BaseUnix{$ENDIF};

function AuditQuote(const S: string): string;
var
  I: Integer;
begin
  Result := '"';
  for I := 1 to Length(S) do
    case S[I] of
      '"', '\': Result := Result + '\' + S[I];
      #0..#31: Result := Result + '\u00' + IntToHex(Ord(S[I]), 2);
    else
      Result := Result + S[I];
    end;
  Result := Result + '"';
end;

constructor TLdAuditLog.Create(const Directory, Peer: string);
var
  ID: TGUID;
  {$IFDEF WINDOWS}
  Path: UnicodeString;
  {$ENDIF}
begin
  inherited Create;
  fHandle := THandle(-1);
  if (Directory = '') or (Peer = '') or (Length(Peer) > 256) or
     not ValidText(RawByteString(Peer)) then
    raise ELazDesk.Create('Invalid audit directory or authenticated peer');
  if not DirectoryExists(Directory) and not ForceDirectories(Directory) then
    raise ELazDesk.Create('Cannot create audit directory');
  if CreateGUID(ID) <> 0 then
    raise ELazDesk.Create('Cannot create session ID');
  fSession := GUIDToString(ID);
  fPeer := Peer;
  fFileName := IncludeTrailingPathDelimiter(Directory) + fSession + '.jsonl';
  {$IFDEF WINDOWS}
  Path := UTF8Decode(fFileName);
  // The host directory must have a private ACL; the new file inherits it.
  fHandle := Windows.CreateFileW(PWideChar(Path), GENERIC_WRITE, FILE_SHARE_READ,
    nil, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
  {$ELSE}
  fHandle := fpOpen(PChar(fFileName), O_WRONLY or O_CREAT or O_EXCL, &600);
  {$ENDIF}
  if fHandle = THandle(-1) then
    raise ELazDesk.Create('Cannot exclusively create audit file');
  fStream := THandleStream.Create(fHandle);
  fStart := GetTickCount64;
  fHealthy := True;
  if not Append('session.open', 'local', 'schema=1', 'created') then
    raise ELazDesk.Create('Cannot initialize audit file');
end;

destructor TLdAuditLog.Destroy;
begin
  FreeAndNil(fStream);
  if fHandle <> THandle(-1) then
  begin
    FileClose(fHandle);
    fHandle := THandle(-1);
  end;
  inherited Destroy;
end;

function TLdAuditLog.Append(const EventName, Actor, Detail, Outcome: string): Boolean;
var
  Line, Stamp: string;
begin
  Result := False;
  if not fHealthy then
    Exit;
  try
    Inc(fSequence);
    Stamp := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss.zzz"Z"', LocalTimeToUniversal(Now));
    Line := '{"seq":' + UIntToStr(fSequence) + ',"utc":' + AuditQuote(Stamp) +
      ',"elapsed_ms":' + UIntToStr(GetTickCount64 - fStart) +
      ',"session":' + AuditQuote(fSession) + ',"peer":' + AuditQuote(fPeer) +
      ',"event":' + AuditQuote(EventName) + ',"actor":' + AuditQuote(Actor) +
      ',"detail":' + AuditQuote(Detail) + ',"result":' + AuditQuote(Outcome) + '}' + #10;
    if fBytes + QWord(Length(Line)) > 128 * 1024 * 1024 then
      raise ELazDesk.Create('Audit size limit reached');
    fStream.WriteBuffer(Line[1], Length(Line));
    Inc(fBytes, Length(Line));
    Result := True;
  except
    fHealthy := False;
  end;
end;

end.
