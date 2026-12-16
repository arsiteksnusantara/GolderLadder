unit uLocalization;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  Contnrs,
  fpjson,
  jsonparser;

type
  { TLocalizationManager
    Loads nested JSON translation files (en.json / id.json) into a flattened
    O(1) hash table for fast 60-FPS UI rendering and instant language switching. }
  TLocalizationManager = class
  private
    FStrings: TFPStringHashTable;
    FConfigDir: string;
    FLangCode: string;
    FLangName: string;
    FCurrencySymbol: string;
    FOnLanguageChanged: TNotifyEvent;
    procedure FlattenJSONObject(const APrefix: string; AObj: TJSONObject);
    procedure SetStringValue(const AKey, AValue: string);
    function ResolveConfigPath(const ADir: string): string;
  public
    constructor Create(const AConfigDir: string = '');
    destructor Destroy; override;

    // Loads <lang_code>.json from ConfigDir and triggers OnLanguageChanged
    function LoadLanguage(const ALangCode: string): Boolean;

    // Instant toggle between English ('en') and Indonesian ('id')
    function ToggleLanguage: Boolean;

    // Fast O(1) lookup by dot-notated key (e.g., 'hud.level_header')
    function GetText(const AKey: string; const ADefault: string = ''): string;

    // Safe Format() wrapper using localized template string
    function GetFormatted(const AKey: string; const AArgs: array of const;
      const ADefault: string = ''): string;

    function HasKey(const AKey: string): Boolean; inline;
    procedure Clear;

    property ConfigDir: string read FConfigDir write FConfigDir;
    property LangCode: string read FLangCode;
    property LangName: string read FLangName;
    property CurrencySymbol: string read FCurrencySymbol;
    property OnLanguageChanged: TNotifyEvent read FOnLanguageChanged write FOnLanguageChanged;
    property Items[const AKey: string]: string read GetText; default;
  end;

// Global lazy-initialized singleton accessor and shorthand helpers
function Loc: TLocalizationManager;
function _T(const AKey: string; const ADefault: string = ''): string; inline;
function _TF(const AKey: string; const AArgs: array of const; const ADefault: string = ''): string;

implementation

var
  GLocManager: TLocalizationManager = nil;

function Loc: TLocalizationManager;
begin
  if GLocManager = nil then
    GLocManager := TLocalizationManager.Create;
  Result := GLocManager;
end;

function _T(const AKey: string; const ADefault: string): string;
begin
  Result := Loc.GetText(AKey, ADefault);
end;

function _TF(const AKey: string; const AArgs: array of const; const ADefault: string): string;
begin
  Result := Loc.GetFormatted(AKey, AArgs, ADefault);
end;

{ TLocalizationManager }

constructor TLocalizationManager.Create(const AConfigDir: string);
begin
  inherited Create;
  // Pre-size hash table to avoid rehashing during load
  FStrings := TFPStringHashTable.Create(197);
  FConfigDir := ResolveConfigPath(AConfigDir);
  FLangCode := 'en';
  FLangName := 'English';
  FCurrencySymbol := 'Rp';
end;

destructor TLocalizationManager.Destroy;
begin
  FreeAndNil(FStrings);
  inherited Destroy;
end;

function TLocalizationManager.ResolveConfigPath(const ADir: string): string;
var
  ExeDir: string;
begin
  ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  if Trim(ADir) = '' then
    Result := ExeDir + 'asset' + PathDelim + 'config' + PathDelim
  else if (Length(ADir) >= 2) and ((ADir[2] = ':') or (ADir[1] = PathDelim)) then
    Result := IncludeTrailingPathDelimiter(ADir)
  else
    Result := IncludeTrailingPathDelimiter(ExeDir + ADir);
end;

procedure TLocalizationManager.SetStringValue(const AKey, AValue: string);
begin
  if FStrings.Find(AKey) <> nil then
    FStrings.Items[AKey] := AValue
  else
    FStrings.Add(AKey, AValue);
end;

procedure TLocalizationManager.FlattenJSONObject(const APrefix: string; AObj: TJSONObject);
var
  I: Integer;
  ItemName, FullKey: string;
  ItemData: TJSONData;
begin
  if AObj = nil then
    Exit;

  for I := 0 to AObj.Count - 1 do
  begin
    ItemName := AObj.Names[I];
    ItemData := AObj.Items[I];

    if APrefix <> '' then
      FullKey := APrefix + '.' + ItemName
    else
      FullKey := ItemName;

    if ItemData is TJSONObject then
      FlattenJSONObject(FullKey, TJSONObject(ItemData))
    else if not (ItemData is TJSONNull) then
      SetStringValue(FullKey, ItemData.AsString);
  end;
end;

function TLocalizationManager.LoadLanguage(const ALangCode: string): Boolean;
var
  CleanCode, FilePath: string;
  Stream: TFileStream;
  BOM: array[0..2] of Byte;
  RootData: TJSONData;
begin
  Result := False;
  CleanCode := LowerCase(Trim(ALangCode));
  if CleanCode = '' then
    CleanCode := 'en';

  FilePath := IncludeTrailingPathDelimiter(FConfigDir) + CleanCode + '.json';
  if not FileExists(FilePath) then
  begin
    // Fallback to English if requested language file is missing
    if CleanCode <> 'en' then
    begin
      CleanCode := 'en';
      FilePath := IncludeTrailingPathDelimiter(FConfigDir) + 'en.json';
      if not FileExists(FilePath) then
        Exit;
    end
    else
      Exit;
  end;

  Stream := nil;
  RootData := nil;
  try
    Stream := TFileStream.Create(FilePath, fmOpenRead or fmShareDenyNone);

    // Skip UTF-8 BOM if present to prevent JSON parser errors
    if Stream.Size >= 3 then
    begin
      Stream.ReadBuffer(BOM[0], 3);
      if not ((BOM[0] = $EF) and (BOM[1] = $BB) and (BOM[2] = $BF)) then
        Stream.Position := 0;
    end;

    RootData := GetJSON(Stream, True);
    if (RootData = nil) or not (RootData is TJSONObject) then
      Exit;

    FStrings.Clear;
    FlattenJSONObject('', TJSONObject(RootData));

    FLangCode := GetText('meta.lang_code', CleanCode);
    FLangName := GetText('meta.lang_name', UpperCase(CleanCode));
    FCurrencySymbol := GetText('meta.currency_symbol', 'Rp');
    Result := True;

    if Assigned(FOnLanguageChanged) then
      FOnLanguageChanged(Self);
  finally
    RootData.Free;
    Stream.Free;
  end;
end;

function TLocalizationManager.ToggleLanguage: Boolean;
begin
  if SameText(FLangCode, 'en') then
    Result := LoadLanguage('id')
  else
    Result := LoadLanguage('en');
end;

function TLocalizationManager.GetText(const AKey: string; const ADefault: string): string;
begin
  if FStrings.Find(AKey) <> nil then
    Result := FStrings.Items[AKey]
  else if ADefault <> '' then
    Result := ADefault
  else
    Result := AKey;
end;

function TLocalizationManager.GetFormatted(const AKey: string;
  const AArgs: array of const; const ADefault: string): string;
var
  Template: string;
begin
  Template := GetText(AKey, ADefault);
  try
    Result := Format(Template, AArgs);
  except
    // Guard against mismatched format specifiers in external JSON files
    on EConvertError do
      Result := Template;
  end;
end;

function TLocalizationManager.HasKey(const AKey: string): Boolean;
begin
  Result := FStrings.Find(AKey) <> nil;
end;

procedure TLocalizationManager.Clear;
begin
  FStrings.Clear;
end;

finalization
  FreeAndNil(GLocManager);

end.
