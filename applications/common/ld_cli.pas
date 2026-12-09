/// Shared command-line helpers for the reference programs, not a SDK dependency.
unit ld_cli;

{$mode objfpc}{$H+}{$B-}

interface

/// Reject unknown, duplicate, empty and incorrectly formed named options.
// Value options use --name=value; switches use --name. First skips positional arguments.
procedure CheckArguments(const Values, Switches: array of string; First: Integer = 1);
/// Return the supplied value or the default. Call CheckArguments first.
function CliValue(const Name: string; const DefaultValue: string = ''; First: Integer = 1): string;
/// Return a required nonempty command-line value.
function CliRequired(const Name: string; First: Integer = 1): string;
/// Return true when the named switch was supplied.
function CliSwitch(const Name: string; First: Integer = 1): Boolean;
/// Read and validate a decimal integer within inclusive bounds.
function CliInteger(const Name: string; DefaultValue, MinValue, MaxValue: Integer): Integer;

implementation

uses
  SysUtils;

procedure CheckArguments(const Values, Switches: array of string; First: Integer);
var
  I, J, P: Integer;
  Arg, Name, Previous: string;
  Valid: Boolean;
begin
  for I := First to ParamCount do
  begin
    Arg := ParamStr(I);
    if Copy(Arg, 1, 2) <> '--' then
      raise Exception.Create('Expected a named option (--name=value or --switch)');
    P := Pos('=', Arg);
    if P = 0 then
      Name := Copy(Arg, 3, MaxInt)
    else
      Name := Copy(Arg, 3, P - 3);
    Valid := False;
    if P = 0 then
    begin
      for J := 0 to High(Switches) do
        if Name = Switches[J] then
          Valid := True;
    end
    else if P < Length(Arg) then
      for J := 0 to High(Values) do
        if Name = Values[J] then
          Valid := True;
    if not Valid then
      raise Exception.Create('Unknown or invalid command-line option; see --help');
    for J := First to I - 1 do
    begin
      Previous := ParamStr(J);
      if (Previous = '--' + Name) or
        (Pos('--' + Name + '=', Previous) = 1) then
        raise Exception.Create('Duplicate command-line option; see --help');
    end;
  end;
end;

function CliValue(const Name, DefaultValue: string; First: Integer): string;
var
  I: Integer;
  Prefix, Arg: string;
begin
  Prefix := '--' + Name + '=';
  for I := First to ParamCount do
  begin
    Arg := ParamStr(I);
    if Pos(Prefix, Arg) = 1 then
      Exit(Copy(Arg, Length(Prefix) + 1, MaxInt));
  end;
  Result := DefaultValue;
end;

function CliRequired(const Name: string; First: Integer): string;
begin
  Result := CliValue(Name, '', First);
  if Result = '' then
    raise Exception.Create('Missing --' + Name + '=VALUE');
end;

function CliSwitch(const Name: string; First: Integer): Boolean;
var
  I: Integer;
begin
  for I := First to ParamCount do
    if ParamStr(I) = '--' + Name then
      Exit(True);
  Result := False;
end;

function CliInteger(const Name: string; DefaultValue, MinValue, MaxValue: Integer): Integer;
begin
  if not TryStrToInt(CliValue(Name, IntToStr(DefaultValue)), Result) or
    (Result < MinValue) or (Result > MaxValue) then
    raise Exception.Create('Invalid numeric option --' + Name);
end;

end.
