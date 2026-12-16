unit uHistoryRepo;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  SQLDB,
  uGameTypes,
  uDatabaseManager;

type
  { THistoryRepository
    Data Access Layer for recording completed game sessions, querying
    ranked leaderboards, retrieving player statistics, and managing history. }
  THistoryRepository = class
  private
    FLastError: string;
    procedure ReadRowIntoSession(AQuery: TSQLQuery; out ASession: TGameSessionRecord);
  public
    constructor Create;

    // Persists a game session record and assigns its generated SQLite ID
    function SaveSession(var ASession: TGameSessionRecord): Boolean;

    // Convenience wrapper to serialize lifeline state and store session in one call
    function RecordSession(const APlayerName: string; AGameMode: TGameMode;
      AHighestLevel: Integer; AFinalScore: Int64;
      const ALifelineState: TLifelineState): Boolean;

    // Retrieves top ranked sessions ordered by final_score DESC, highest_level DESC
    // AModeFilter: '' for all modes, or 'CLASSIC_10' / 'MARATHON_100' / 'CUSTOM_AI'
    function GetLeaderboard(ALimit: Integer = 20;
      const AModeFilter: string = ''): TGameSessionArray;

    // Retrieves most recently played sessions ordered by played_at DESC
    function GetRecentSessions(ALimit: Integer = 20): TGameSessionArray;

    // Aggregate statistics helpers
    function GetHighestScore(const APlayerName: string = ''): Int64;
    function GetTotalGamesPlayed(const APlayerName: string = ''): Integer;

    // History maintenance
    function DeleteSession(ASessionID: Int64): Boolean;
    function ClearAllHistory: Boolean;

    // Serializes used lifelines into a compact JSON array (e.g., ["50:50","PHONE_AI"])
    class function SerializeLifelinesUsed(const AState: TLifelineState): string;

    property LastError: string read FLastError;
  end;

// Global lazy-initialized singleton accessor
function HistoryRepo: THistoryRepository;

implementation

var
  GHistoryRepo: THistoryRepository = nil;

function HistoryRepo: THistoryRepository;
begin
  if GHistoryRepo = nil then
    GHistoryRepo := THistoryRepository.Create;
  Result := GHistoryRepo;
end;

{ THistoryRepository }

constructor THistoryRepository.Create;
begin
  inherited Create;
  FLastError := '';
end;

procedure THistoryRepository.ReadRowIntoSession(AQuery: TSQLQuery;
  out ASession: TGameSessionRecord);
begin
  ASession := Default(TGameSessionRecord);
  ASession.ID := AQuery.FieldByName('id').AsLargeInt;
  ASession.PlayerName := AQuery.FieldByName('player_name').AsString;
  ASession.GameMode := StrToGameMode(AQuery.FieldByName('game_mode').AsString);
  ASession.HighestLevel := AQuery.FieldByName('highest_level').AsInteger;
  ASession.FinalScore := AQuery.FieldByName('final_score').AsLargeInt;
  ASession.LifelinesUsed := AQuery.FieldByName('lifelines_used').AsString;
  ASession.PlayedAt := AQuery.FieldByName('played_at').AsString;
end;

class function THistoryRepository.SerializeLifelinesUsed(
  const AState: TLifelineState): string;
const
  LIFELINE_TOKENS: array[TLifelineType] of string = (
    '50:50',
    'ASK_AUDIENCE',
    'PHONE_AI',
    'SWITCH_QUESTION'
  );
var
  LT: TLifelineType;
  Items: string;
begin
  Items := '';
  for LT := Low(TLifelineType) to High(TLifelineType) do
  begin
    if AState.Used[LT] then
    begin
      if Items <> '' then
        Items := Items + ',';
      Items := Items + '"' + LIFELINE_TOKENS[LT] + '"';
    end;
  end;
  Result := '[' + Items + ']';
end;

function THistoryRepository.SaveSession(var ASession: TGameSessionRecord): Boolean;
var
  Q: TSQLQuery;
  ManageTrans: Boolean;
  CleanPlayer, CleanLifelines: string;
begin
  Result := False;
  FLastError := '';

  if not DB.IsConnected then
  begin
    FLastError := 'Database is not connected.';
    Exit;
  end;

  CleanPlayer := Trim(ASession.PlayerName);
  if CleanPlayer = '' then
    CleanPlayer := 'Player 1';

  CleanLifelines := Trim(ASession.LifelinesUsed);
  if CleanLifelines = '' then
    CleanLifelines := '[]';

  Q := DB.CreateQuery;
  ManageTrans := not DB.InTransaction;
  try
    if ManageTrans then
      DB.BeginTransaction;
    try
      Q.SQL.Text :=
        'INSERT INTO game_sessions ' +
        '(player_name, game_mode, highest_level, final_score, lifelines_used) ' +
        'VALUES (:pname, :gmode, :hlvl, :fscore, :llused);';
      Q.ParamByName('pname').AsString := CleanPlayer;
      Q.ParamByName('gmode').AsString := GameModeToStr(ASession.GameMode);
      Q.ParamByName('hlvl').AsInteger := ASession.HighestLevel;
      Q.ParamByName('fscore').AsLargeInt := ASession.FinalScore;
      Q.ParamByName('llused').AsString := CleanLifelines;
      Q.ExecSQL;

      Q.SQL.Text := 'SELECT last_insert_rowid();';
      Q.Open;
      if not Q.EOF then
        ASession.ID := Q.Fields[0].AsLargeInt;
      Q.Close;

      if ManageTrans then
        DB.CommitTransaction;
      Result := True;
    except
      on E: Exception do
      begin
        FLastError := E.Message;
        if ManageTrans then
          DB.RollbackTransaction;
        Result := False;
      end;
    end;
  finally
    Q.Free;
  end;
end;

function THistoryRepository.RecordSession(const APlayerName: string;
  AGameMode: TGameMode; AHighestLevel: Integer; AFinalScore: Int64;
  const ALifelineState: TLifelineState): Boolean;
var
  Rec: TGameSessionRecord;
begin
  Rec := Default(TGameSessionRecord);
  Rec.PlayerName := APlayerName;
  Rec.GameMode := AGameMode;
  Rec.HighestLevel := AHighestLevel;
  Rec.FinalScore := AFinalScore;
  Rec.LifelinesUsed := SerializeLifelinesUsed(ALifelineState);
  Result := SaveSession(Rec);
end;

function THistoryRepository.GetLeaderboard(ALimit: Integer;
  const AModeFilter: string): TGameSessionArray;
var
  Q: TSQLQuery;
  CleanMode: string;
  Count: Integer;
begin
  Result := nil;
  FLastError := '';

  if not DB.IsConnected then
    Exit;

  if ALimit <= 0 then
    ALimit := 20;

  CleanMode := UpperCase(Trim(AModeFilter));
  Q := DB.CreateQuery;
  try
    if CleanMode <> '' then
    begin
      Q.SQL.Text :=
        'SELECT id, player_name, game_mode, highest_level, final_score, ' +
        '       lifelines_used, COALESCE(played_at, '''') AS played_at ' +
        'FROM game_sessions ' +
        'WHERE game_mode = :gmode ' +
        'ORDER BY final_score DESC, highest_level DESC, played_at DESC ' +
        'LIMIT :lim;';
      Q.ParamByName('gmode').AsString := CleanMode;
    end
    else
    begin
      Q.SQL.Text :=
        'SELECT id, player_name, game_mode, highest_level, final_score, ' +
        '       lifelines_used, COALESCE(played_at, '''') AS played_at ' +
        'FROM game_sessions ' +
        'ORDER BY final_score DESC, highest_level DESC, played_at DESC ' +
        'LIMIT :lim;';
    end;

    Q.ParamByName('lim').AsInteger := ALimit;
    Q.Open;

    Count := 0;
    SetLength(Result, ALimit);
    while not Q.EOF do
    begin
      if Count >= Length(Result) then
        SetLength(Result, Length(Result) * 2);
      ReadRowIntoSession(Q, Result[Count]);
      Inc(Count);
      Q.Next;
    end;
    SetLength(Result, Count);
    Q.Close;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      Result := nil;
    end;
  end;
  Q.Free;
end;

function THistoryRepository.GetRecentSessions(ALimit: Integer): TGameSessionArray;
var
  Q: TSQLQuery;
  Count: Integer;
begin
  Result := nil;
  FLastError := '';

  if not DB.IsConnected then
    Exit;

  if ALimit <= 0 then
    ALimit := 20;

  Q := DB.CreateQuery;
  try
    Q.SQL.Text :=
      'SELECT id, player_name, game_mode, highest_level, final_score, ' +
      '       lifelines_used, COALESCE(played_at, '''') AS played_at ' +
      'FROM game_sessions ' +
      'ORDER BY played_at DESC, id DESC ' +
      'LIMIT :lim;';
    Q.ParamByName('lim').AsInteger := ALimit;
    Q.Open;

    Count := 0;
    SetLength(Result, ALimit);
    while not Q.EOF do
    begin
      if Count >= Length(Result) then
        SetLength(Result, Length(Result) * 2);
      ReadRowIntoSession(Q, Result[Count]);
      Inc(Count);
      Q.Next;
    end;
    SetLength(Result, Count);
    Q.Close;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      Result := nil;
    end;
  end;
  Q.Free;
end;

function THistoryRepository.GetHighestScore(const APlayerName: string): Int64;
var
  Q: TSQLQuery;
  CleanPlayer: string;
begin
  Result := 0;
  if not DB.IsConnected then
    Exit;

  CleanPlayer := Trim(APlayerName);
  Q := DB.CreateQuery;
  try
    if CleanPlayer <> '' then
    begin
      Q.SQL.Text :=
        'SELECT COALESCE(MAX(final_score), 0) FROM game_sessions ' +
        'WHERE LOWER(player_name) = LOWER(:pname);';
      Q.ParamByName('pname').AsString := CleanPlayer;
    end
    else
      Q.SQL.Text := 'SELECT COALESCE(MAX(final_score), 0) FROM game_sessions;';

    Q.Open;
    if not Q.EOF then
      Result := Q.Fields[0].AsLargeInt;
    Q.Close;
  finally
    Q.Free;
  end;
end;

function THistoryRepository.GetTotalGamesPlayed(const APlayerName: string): Integer;
var
  Q: TSQLQuery;
  CleanPlayer: string;
begin
  Result := 0;
  if not DB.IsConnected then
    Exit;

  CleanPlayer := Trim(APlayerName);
  Q := DB.CreateQuery;
  try
    if CleanPlayer <> '' then
    begin
      Q.SQL.Text :=
        'SELECT COUNT(*) FROM game_sessions ' +
        'WHERE LOWER(player_name) = LOWER(:pname);';
      Q.ParamByName('pname').AsString := CleanPlayer;
    end
    else
      Q.SQL.Text := 'SELECT COUNT(*) FROM game_sessions;';

    Q.Open;
    if not Q.EOF then
      Result := Q.Fields[0].AsInteger;
    Q.Close;
  finally
    Q.Free;
  end;
end;

function THistoryRepository.DeleteSession(ASessionID: Int64): Boolean;
var
  Q: TSQLQuery;
  ManageTrans: Boolean;
begin
  Result := False;
  FLastError := '';
  if (ASessionID <= 0) or (not DB.IsConnected) then
    Exit;

  Q := DB.CreateQuery;
  ManageTrans := not DB.InTransaction;
  try
    if ManageTrans then
      DB.BeginTransaction;
    try
      Q.SQL.Text := 'DELETE FROM game_sessions WHERE id = :id;';
      Q.ParamByName('id').AsLargeInt := ASessionID;
      Q.ExecSQL;

      if ManageTrans then
        DB.CommitTransaction;
      Result := True;
    except
      on E: Exception do
      begin
        FLastError := E.Message;
        if ManageTrans then
          DB.RollbackTransaction;
        Result := False;
      end;
    end;
  finally
    Q.Free;
  end;
end;

function THistoryRepository.ClearAllHistory: Boolean;
var
  Q: TSQLQuery;
  ManageTrans: Boolean;
begin
  Result := False;
  FLastError := '';
  if not DB.IsConnected then
    Exit;

  Q := DB.CreateQuery;
  ManageTrans := not DB.InTransaction;
  try
    if ManageTrans then
      DB.BeginTransaction;
    try
      Q.SQL.Text := 'DELETE FROM game_sessions;';
      Q.ExecSQL;

      if ManageTrans then
        DB.CommitTransaction;
      Result := True;
    except
      on E: Exception do
      begin
        FLastError := E.Message;
        if ManageTrans then
          DB.RollbackTransaction;
        Result := False;
      end;
    end;
  finally
    Q.Free;
  end;
end;

finalization
  FreeAndNil(GHistoryRepo);

end.

