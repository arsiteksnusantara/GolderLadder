unit uDatabaseManager;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  SQLDB,
  SQLite3Conn,
  sqlite3dyn,
  fpjson,
  jsonparser,
  uGameTypes,
  uSecurity;

type
  { TDatabaseManager
    Manages the SQLite3 connection lifecycle, Win32 DLL loading, PRAGMA tuning,
    automatic schema migration, atomic transactions, and default seed loading. }
  TDatabaseManager = class
  private
    FConn: TSQLite3Connection;
    FTrans: TSQLTransaction;
    FDatabasePath: string;
    FLastError: string;
    FCustomDllLoaded: Boolean;
    function ResolvePath(const APath, ADefaultRel: string): string;
    procedure ApplyConnectionPragmas;
    procedure InsertSeedTranslation(AQuery: TSQLQuery; AQuestionID: Int64;
      const ALangCode: string; ATransObj: TJSONObject);
  public
    constructor Create(const ADatabasePath: string = '');
    destructor Destroy; override;

    // Connects to SQLite database, ensures directories exist, and runs migrations
    function Connect(const ADatabasePath: string = ''): Boolean;
    procedure Disconnect;
    function IsConnected: Boolean; inline;

    // Creates a bound TSQLQuery ready for parameterized execution (caller frees)
    function CreateQuery: TSQLQuery;

    // Explicit atomic transaction controls
    procedure BeginTransaction;
    procedure CommitTransaction;
    procedure RollbackTransaction;
    function InTransaction: Boolean; inline;

    // Executes a DDL/DML SQL statement directly
    procedure ExecuteDirect(const ASQL: string);

    // Creates all required tables, indexes, and initial level_cycles rows
    function InitializeSchema: Boolean;

    // Populates database from seed_questions.mqpack.json if questions table is empty
    function SeedIfEmpty(const ASeedFilePath: string = ''): Integer;

    // Returns row count for a given table name
    function GetTableRowCount(const ATableName: string): Int64;

    property Connection: TSQLite3Connection read FConn;
    property Transaction: TSQLTransaction read FTrans;
    property DatabasePath: string read FDatabasePath;
    property LastError: string read FLastError;
  end;

// Global lazy-initialized singleton accessor
function DB: TDatabaseManager;

implementation

var
  GDBManager: TDatabaseManager = nil;

function DB: TDatabaseManager;
begin
  if GDBManager = nil then
    GDBManager := TDatabaseManager.Create;
  Result := GDBManager;
end;

{ TDatabaseManager }

constructor TDatabaseManager.Create(const ADatabasePath: string);
begin
  inherited Create;
  FCustomDllLoaded := False;
  FLastError := '';

  FConn := TSQLite3Connection.Create(nil);
  FTrans := TSQLTransaction.Create(nil);
  FConn.Transaction := FTrans;
  FTrans.Database := FConn;
  FConn.CharSet := 'UTF8';

  FDatabasePath := ResolvePath(ADatabasePath, 'asset' + PathDelim + 'data' + PathDelim + 'game_database.db');
end;

destructor TDatabaseManager.Destroy;
begin
  Disconnect;
  FreeAndNil(FTrans);
  FreeAndNil(FConn);
  if FCustomDllLoaded then
  begin
    ReleaseSQLite;
    FCustomDllLoaded := False;
  end;
  inherited Destroy;
end;

function TDatabaseManager.ResolvePath(const APath, ADefaultRel: string): string;
var
  ExeDir, CleanPath: string;
begin
  ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  CleanPath := Trim(APath);
  if CleanPath = '' then
    Result := ExeDir + ADefaultRel
  else if (Length(CleanPath) >= 2) and ((CleanPath[2] = ':') or (CleanPath[1] = PathDelim)) then
    Result := CleanPath
  else
    Result := ExeDir + CleanPath;
end;

procedure TDatabaseManager.ApplyConnectionPragmas;
var
  ImplicitTrans: TSQLTransaction;
begin
  // Use implicit transaction so PRAGMAs (especially WAL & foreign_keys) execute outside BEGIN
  ImplicitTrans := TSQLTransaction.Create(nil);
  try
    ImplicitTrans.Database := FConn;
    ImplicitTrans.Options := [stoUseImplicit];
    FConn.ExecuteDirect('PRAGMA foreign_keys = ON;', ImplicitTrans);
    FConn.ExecuteDirect('PRAGMA journal_mode = WAL;', ImplicitTrans);
    FConn.ExecuteDirect('PRAGMA synchronous = NORMAL;', ImplicitTrans);
    FConn.ExecuteDirect('PRAGMA temp_store = MEMORY;', ImplicitTrans);
    FConn.ExecuteDirect('PRAGMA busy_timeout = 5000;', ImplicitTrans);
  finally
    ImplicitTrans.Free;
  end;
end;

function TDatabaseManager.Connect(const ADatabasePath: string): Boolean;
var
  TargetDir, LocalDllPath: string;
begin
  Result := False;
  FLastError := '';

  if Trim(ADatabasePath) <> '' then
    FDatabasePath := ResolvePath(ADatabasePath, 'asset' + PathDelim + 'data' + PathDelim + 'game_database.db');

  try
    if FConn.Connected then
      Disconnect;

    // Ensure bin\asset\data directory exists before creating SQLite file
    TargetDir := ExtractFileDir(FDatabasePath);
    if (TargetDir <> '') and not DirectoryExists(TargetDir) then
      ForceDirectories(TargetDir);

    // Prefer local 32-bit sqlite3.dll bundled in bin\ directory on Windows
    {$IFDEF MSWINDOWS}
    if not FCustomDllLoaded then
    begin
      LocalDllPath := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'sqlite3.dll';
      if FileExists(LocalDllPath) then
      begin
        InitializeSQLite(UnicodeString(LocalDllPath));
        FCustomDllLoaded := True;
      end;
    end;
    {$ENDIF}

    FConn.DatabaseName := FDatabasePath;
    FConn.Connected := True;

    ApplyConnectionPragmas;
    Result := InitializeSchema;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      Disconnect;
      Result := False;
    end;
  end;
end;

procedure TDatabaseManager.Disconnect;
begin
  if Assigned(FTrans) and FTrans.Active then
  begin
    try
      FTrans.Rollback;
    except
      // Suppress rollback errors during shutdown
    end;
  end;

  if Assigned(FConn) and FConn.Connected then
  begin
    try
      FConn.Connected := False;
    except
      // Suppress disconnect errors during shutdown
    end;
  end;
end;

function TDatabaseManager.IsConnected: Boolean;
begin
  Result := Assigned(FConn) and FConn.Connected;
end;

function TDatabaseManager.CreateQuery: TSQLQuery;
begin
  Result := TSQLQuery.Create(nil);
  Result.Database := FConn;
  Result.Transaction := FTrans;
  Result.UsePrimaryKeyAsKey := False;
end;

procedure TDatabaseManager.BeginTransaction;
begin
  if not FTrans.Active then
    FTrans.StartTransaction;
end;

procedure TDatabaseManager.CommitTransaction;
begin
  if FTrans.Active then
    FTrans.Commit;
end;

procedure TDatabaseManager.RollbackTransaction;
begin
  if FTrans.Active then
    FTrans.Rollback;
end;

function TDatabaseManager.InTransaction: Boolean;
begin
  Result := Assigned(FTrans) and FTrans.Active;
end;

procedure TDatabaseManager.ExecuteDirect(const ASQL: string);
begin
  FConn.ExecuteDirect(ASQL);
end;

function TDatabaseManager.InitializeSchema: Boolean;
var
  Lvl: Integer;
begin
  Result := False;
  if not IsConnected then
    Exit;

  try
    BeginTransaction;

    // 1. Master questions table with Shuffle-Bag anti-repeat metadata
    ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS questions (' +
      '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  uuid TEXT NOT NULL UNIQUE,' +
      '  level INTEGER NOT NULL CHECK(level BETWEEN 1 AND 10),' +
      '  category TEXT NOT NULL DEFAULT ''General'',' +
      '  correct_option CHAR(1) NOT NULL CHECK(correct_option IN (''A'',''B'',''C'',''D'')),' +
      '  source TEXT NOT NULL DEFAULT ''MANUAL'' CHECK(source IN (''MANUAL'',''GEMINI_AI'')),' +
      '  is_active INTEGER NOT NULL DEFAULT 1,' +
      '  cycle_seen INTEGER NOT NULL DEFAULT 0,' +
      '  last_shown_at DATETIME NULL,' +
      '  times_shown INTEGER NOT NULL DEFAULT 0,' +
      '  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP' +
      ');'
    );

    // 2. Multi-language translations table (cascades on question deletion)
    ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS question_translations (' +
      '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  question_id INTEGER NOT NULL,' +
      '  lang_code TEXT NOT NULL,' +
      '  question_text TEXT NOT NULL,' +
      '  option_a TEXT NOT NULL,' +
      '  option_b TEXT NOT NULL,' +
      '  option_c TEXT NOT NULL,' +
      '  option_d TEXT NOT NULL,' +
      '  explanation TEXT NOT NULL DEFAULT '''',' +
      '  UNIQUE(question_id, lang_code),' +
      '  FOREIGN KEY(question_id) REFERENCES questions(id) ON DELETE CASCADE' +
      ');'
    );

    // 3. Per-level shuffle-bag deck cycle tracking
    ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS level_cycles (' +
      '  level INTEGER PRIMARY KEY CHECK(level BETWEEN 1 AND 10),' +
      '  current_cycle INTEGER NOT NULL DEFAULT 1' +
      ');'
    );

    // 4. Session history and leaderboard records
    ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS game_sessions (' +
      '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  player_name TEXT NOT NULL,' +
      '  game_mode TEXT NOT NULL DEFAULT ''CLASSIC_10'',' +
      '  highest_level INTEGER NOT NULL DEFAULT 0,' +
      '  final_score INTEGER NOT NULL DEFAULT 0,' +
      '  lifelines_used TEXT NOT NULL DEFAULT ''[]'',' +
      '  played_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP' +
      ');'
    );

    // 5. Gemini AI batch generation audit logs
    ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS ai_generation_logs (' +
      '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  prompt_topic TEXT NOT NULL,' +
      '  target_level INTEGER NOT NULL,' +
      '  questions_added INTEGER NOT NULL DEFAULT 0,' +
      '  generated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP' +
      ');'
    );

    // Performance indexes for shuffle-bag selection, translation joins, and leaderboard
    ExecuteDirect('CREATE INDEX IF NOT EXISTS idx_questions_level_active_cycle ON questions(level, is_active, cycle_seen, last_shown_at);');
    ExecuteDirect('CREATE INDEX IF NOT EXISTS idx_translations_qid_lang ON question_translations(question_id, lang_code);');
    ExecuteDirect('CREATE INDEX IF NOT EXISTS idx_sessions_score ON game_sessions(final_score DESC, highest_level DESC);');

    // Ensure level_cycles rows exist for Levels 1..10
    for Lvl := MIN_LEVEL to MAX_LEVELS do
      ExecuteDirect('INSERT OR IGNORE INTO level_cycles (level, current_cycle) VALUES (' + IntToStr(Lvl) + ', 1);');

    CommitTransaction;
    Result := True;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      RollbackTransaction;
      Result := False;
    end;
  end;
end;

procedure TDatabaseManager.InsertSeedTranslation(AQuery: TSQLQuery;
  AQuestionID: Int64; const ALangCode: string; ATransObj: TJSONObject);
begin
  if ATransObj = nil then
    Exit;

  AQuery.ParamByName('qid').AsLargeInt := AQuestionID;
  AQuery.ParamByName('lang').AsString := ALangCode;
  AQuery.ParamByName('qtext').AsString := Trim(ATransObj.Get('question_text', ''));
  AQuery.ParamByName('opta').AsString := Trim(ATransObj.Get('option_a', ''));
  AQuery.ParamByName('optb').AsString := Trim(ATransObj.Get('option_b', ''));
  AQuery.ParamByName('optc').AsString := Trim(ATransObj.Get('option_c', ''));
  AQuery.ParamByName('optd').AsString := Trim(ATransObj.Get('option_d', ''));
  AQuery.ParamByName('expl').AsString := Trim(ATransObj.Get('explanation', ''));

  if AQuery.ParamByName('qtext').AsString <> '' then
    AQuery.ExecSQL;
end;

function TDatabaseManager.SeedIfEmpty(const ASeedFilePath: string): Integer;
var
  FilePath, UuidStr, CorrectStr, SourceStr: string;
  Stream: TFileStream;
  BOM: array[0..2] of Byte;
  RootData: TJSONData;
  RootObj, QObj, TransMap, TransObj: TJSONObject;
  QArray: TJSONArray;
  QInsert, QLastId, TInsert: TSQLQuery;
  I, Lvl: Integer;
  NewID: Int64;
begin
  Result := 0;
  if not IsConnected then
    Exit;

  // Skip seeding if database already contains questions
  if GetTableRowCount('questions') > 0 then
    Exit;

  FilePath := ResolvePath(ASeedFilePath, 'asset' + PathDelim + 'config' + PathDelim + 'seed_questions.mqpack.json');
  if not FileExists(FilePath) then
    Exit;

  Stream := nil;
  RootData := nil;
  QInsert := nil;
  QLastId := nil;
  TInsert := nil;
  try
    Stream := TFileStream.Create(FilePath, fmOpenRead or fmShareDenyNone);
    if Stream.Size >= 3 then
    begin
      Stream.ReadBuffer(BOM[0], 3);
      if not ((BOM[0] = $EF) and (BOM[1] = $BB) and (BOM[2] = $BF)) then
        Stream.Position := 0;
    end;

    RootData := GetJSON(Stream, True);
    if (RootData = nil) or not (RootData is TJSONObject) then
      Exit;

    RootObj := TJSONObject(RootData);
    QArray := RootObj.Find('questions') as TJSONArray;
    if (QArray = nil) or (QArray.Count = 0) then
      Exit;

    QInsert := CreateQuery;
    QInsert.SQL.Text :=
      'INSERT OR IGNORE INTO questions (uuid, level, category, correct_option, source, is_active) ' +
      'VALUES (:uuid, :lvl, :cat, :corr, :src, :active);';

    QLastId := CreateQuery;
    QLastId.SQL.Text := 'SELECT last_insert_rowid() AS lid;';

    TInsert := CreateQuery;
    TInsert.SQL.Text :=
      'INSERT OR REPLACE INTO question_translations ' +
      '(question_id, lang_code, question_text, option_a, option_b, option_c, option_d, explanation) ' +
      'VALUES (:qid, :lang, :qtext, :opta, :optb, :optc, :optd, :expl);';

    BeginTransaction;
    try
      for I := 0 to QArray.Count - 1 do
      begin
        if not (QArray.Items[I] is TJSONObject) then
          Continue;

        QObj := TJSONObject(QArray.Items[I]);
        UuidStr := Trim(QObj.Get('uuid', ''));
        if UuidStr = '' then
          UuidStr := GenerateUUIDv4;

        Lvl := QObj.Get('level', 1);
        if Lvl < MIN_LEVEL then Lvl := MIN_LEVEL;
        if Lvl > MAX_LEVELS then Lvl := MAX_LEVELS;

        CorrectStr := UpperCase(Copy(Trim(QObj.Get('correct_option', 'A')), 1, 1));
        if not (CorrectStr[1] in ['A'..'D']) then
          CorrectStr := 'A';

        SourceStr := UpperCase(Trim(QObj.Get('source', 'MANUAL')));
        if (SourceStr <> 'MANUAL') and (SourceStr <> 'GEMINI_AI') then
          SourceStr := 'MANUAL';

        QInsert.ParamByName('uuid').AsString := UuidStr;
        QInsert.ParamByName('lvl').AsInteger := Lvl;
        QInsert.ParamByName('cat').AsString := Trim(QObj.Get('category', 'General'));
        QInsert.ParamByName('corr').AsString := CorrectStr;
        QInsert.ParamByName('src').AsString := SourceStr;
        if QObj.Get('is_active', True) then
          QInsert.ParamByName('active').AsInteger := 1
        else
          QInsert.ParamByName('active').AsInteger := 0;
        QInsert.ExecSQL;

        QLastId.Open;
        NewID := QLastId.Fields[0].AsLargeInt;
        QLastId.Close;

        TransMap := QObj.Find('translations') as TJSONObject;
        if (NewID > 0) and (TransMap <> nil) then
        begin
          TransObj := TransMap.Find('id') as TJSONObject;
          InsertSeedTranslation(TInsert, NewID, 'id', TransObj);

          TransObj := TransMap.Find('en') as TJSONObject;
          InsertSeedTranslation(TInsert, NewID, 'en', TransObj);
        end;

        Inc(Result);
      end;

      CommitTransaction;
    except
      on E: Exception do
      begin
        FLastError := E.Message;
        RollbackTransaction;
        Result := 0;
      end;
    end;
  finally
    TInsert.Free;
    QLastId.Free;
    QInsert.Free;
    RootData.Free;
    Stream.Free;
  end;
end;

function TDatabaseManager.GetTableRowCount(const ATableName: string): Int64;
var
  Q: TSQLQuery;
begin
  Result := 0;
  if not IsConnected then
    Exit;

  Q := CreateQuery;
  try
    Q.SQL.Text := 'SELECT COUNT(*) FROM ' + ATableName + ';';
    Q.Open;
    if not Q.EOF then
      Result := Q.Fields[0].AsLargeInt;
    Q.Close;
  finally
    Q.Free;
  end;
end;

finalization
  FreeAndNil(GDBManager);

end.

