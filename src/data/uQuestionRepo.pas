unit uQuestionRepo;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  DateUtils,
  SQLDB,
  fpjson,
  jsonparser,
  uGameTypes,
  uDatabaseManager,
  uSecurity;

type
  { TQuestionRepository
    Data Access Layer for bilingual questions, 3-gate validation,
    Persisted Shuffle-Bag anti-repeat selection with Boundary Cooldown,
    10x10 quota reporting, and .mqpack.json import/export. }
  TQuestionRepository = class
  private
    FLastError: string;
    FLastDrawnByLevel: array[MIN_LEVEL..MAX_LEVELS] of Int64;
    procedure StirEntropy;
    procedure ShuffleInt64Array(var AArr: array of Int64; ACount: Integer);
    procedure ReadRowIntoQuestion(AQuery: TSQLQuery; out AQuestion: TQuestionRecord);
    function BaseSelectSQL: string;
    procedure UpsertTranslation(AQuery: TSQLQuery; AQuestionID: Int64;
      const ATrans: TQuestionTranslation);
    procedure DeleteTranslation(AQuery: TSQLQuery; AQuestionID: Int64;
      const ALangCode: string);
    function FindIDByUUID(const AUUID: string): Int64;
    function ContainsInt64(const AArr: array of Int64; AValue: Int64): Boolean;
  public
    constructor Create;

    // 3-Gate validation before saving or importing
    function ValidateQuestion(const AQuestion: TQuestionRecord; out AErrorMsg: string): Boolean;
    function IsDuplicateQuestion(const AQuestionText: string; AExcludeID: Int64 = 0): Boolean;

    // Atomic CRUD operations
    function SaveQuestion(var AQuestion: TQuestionRecord): Boolean;
    function DeleteQuestion(AQuestionID: Int64): Boolean;
    function SetQuestionActive(AQuestionID: Int64; AActive: Boolean): Boolean;
    function GetQuestionByID(AQuestionID: Int64; out AQuestion: TQuestionRecord): Boolean;
    function GetQuestionByUUID(const AUUID: string; out AQuestion: TQuestionRecord): Boolean;

    // Editor filtering, 10x10 quota dashboard, and metadata helpers
    function SearchQuestions(const AFilter: TQuestionFilter): TQuestionArray;
    function GetLevelQuotas: TLevelQuotaArray;
    function GetDistinctCategories: TGameStringArray;

    // Persisted Shuffle-Bag with Boundary Cooldown & true entropy shuffle
    function DrawNextQuestionForLevel(ALevel: Integer; const ALangCode: string;
      AExcludeID: Int64; out AQuestion: TQuestionRecord): Boolean;
    function DrawMarathonQuestions(const ALangCode: string): TQuestionArray;
    function ResetLevelCycle(ALevel: Integer = 0): Boolean;

    // .mqpack.json Import / Export & Staging support
    function ExportPackToJSON(const AFilePath, APackID, APackName, AAuthor,
      ADescription: string; ALevelFilter: Integer = 0): Integer;
    function LoadPackFromJSON(const AFilePath: string): TStagingQuestionArray;
    function ImportStagingQuestions(const AItems: TStagingQuestionArray;
      AConflictAction: TImportConflictAction): Integer;

    // AI generation audit log
    function LogAIGeneration(const APromptTopic: string; ATargetLevel,
      AQuestionsAdded: Integer): Boolean;

    property LastError: string read FLastError;
  end;

// Global lazy-initialized singleton accessor
function QuestionRepo: TQuestionRepository;

implementation

var
  GQuestionRepo: TQuestionRepository = nil;

function QuestionRepo: TQuestionRepository;
begin
  if GQuestionRepo = nil then
    GQuestionRepo := TQuestionRepository.Create;
  Result := GQuestionRepo;
end;

{ TQuestionRepository }

constructor TQuestionRepository.Create;
var
  Lvl: Integer;
begin
  inherited Create;
  FLastError := '';
  for Lvl := MIN_LEVEL to MAX_LEVELS do
    FLastDrawnByLevel[Lvl] := 0;
  StirEntropy;
end;

procedure TQuestionRepository.StirEntropy;
var
  G: TGUID;
  TickMix: Cardinal;
begin
  TickMix := Cardinal(GetTickCount64 and $FFFFFFFF);
  if CreateGUID(G) = 0 then
    RandSeed := LongInt(G.D1 xor (Cardinal(G.D2) shl 16) xor Cardinal(G.D3) xor TickMix)
  else
    RandSeed := RandSeed xor LongInt(TickMix xor Cardinal(Random(MaxInt)));
end;

procedure TQuestionRepository.ShuffleInt64Array(var AArr: array of Int64;
  ACount: Integer);
var
  I, J: Integer;
  Tmp: Int64;
begin
  if ACount <= 1 then
    Exit;

  StirEntropy;
  for I := ACount - 1 downto 1 do
  begin
    J := Random(I + 1);
    if I <> J then
    begin
      Tmp := AArr[I];
      AArr[I] := AArr[J];
      AArr[J] := Tmp;
    end;
  end;
end;

function TQuestionRepository.BaseSelectSQL: string;
begin
  // Single-pass LEFT JOIN fetches master row + both ID and EN translations without N+1 queries
  Result :=
    'SELECT q.id, q.uuid, q.level, q.category, q.correct_option, q.source, ' +
    '       q.is_active, q.cycle_seen, COALESCE(q.last_shown_at, '''') AS last_shown_at, ' +
    '       q.times_shown, COALESCE(q.created_at, '''') AS created_at, ' +
    '       COALESCE(tid.question_text, '''') AS id_q, ' +
    '       COALESCE(tid.option_a, '''') AS id_a, ' +
    '       COALESCE(tid.option_b, '''') AS id_b, ' +
    '       COALESCE(tid.option_c, '''') AS id_c, ' +
    '       COALESCE(tid.option_d, '''') AS id_d, ' +
    '       COALESCE(tid.explanation, '''') AS id_exp, ' +
    '       COALESCE(ten.question_text, '''') AS en_q, ' +
    '       COALESCE(ten.option_a, '''') AS en_a, ' +
    '       COALESCE(ten.option_b, '''') AS en_b, ' +
    '       COALESCE(ten.option_c, '''') AS en_c, ' +
    '       COALESCE(ten.option_d, '''') AS en_d, ' +
    '       COALESCE(ten.explanation, '''') AS en_exp ' +
    'FROM questions q ' +
    'LEFT JOIN question_translations tid ON tid.question_id = q.id AND tid.lang_code = ''id'' ' +
    'LEFT JOIN question_translations ten ON ten.question_id = q.id AND ten.lang_code = ''en'' ';
end;

procedure TQuestionRepository.ReadRowIntoQuestion(AQuery: TSQLQuery;
  out AQuestion: TQuestionRecord);
var
  CorrStr: string;
  ParsedOpt: TAnswerOption;
begin
  ClearQuestionRecord(AQuestion);
  AQuestion.ID := AQuery.FieldByName('id').AsLargeInt;
  AQuestion.UUID := AQuery.FieldByName('uuid').AsString;
  AQuestion.Level := AQuery.FieldByName('level').AsInteger;
  AQuestion.Category := AQuery.FieldByName('category').AsString;

  CorrStr := AQuery.FieldByName('correct_option').AsString;
  ParsedOpt := aoNone;
  if CorrStr <> '' then
    ParsedOpt := CharToAnswerOption(CorrStr[1]);
  if ParsedOpt in [aoA..aoD] then
    AQuestion.CorrectOption := TValidAnswerOption(ParsedOpt)
  else
    AQuestion.CorrectOption := aoA;

  AQuestion.Source := StrToQuestionSource(AQuery.FieldByName('source').AsString);
  AQuestion.IsActive := AQuery.FieldByName('is_active').AsInteger <> 0;
  AQuestion.CycleSeen := AQuery.FieldByName('cycle_seen').AsInteger;
  AQuestion.LastShownAt := AQuery.FieldByName('last_shown_at').AsString;
  AQuestion.TimesShown := AQuery.FieldByName('times_shown').AsInteger;
  AQuestion.CreatedAt := AQuery.FieldByName('created_at').AsString;

  // Indonesian translation
  AQuestion.TransID.LangCode := 'id';
  AQuestion.TransID.QuestionText := AQuery.FieldByName('id_q').AsString;
  AQuestion.TransID.Options[aoA] := AQuery.FieldByName('id_a').AsString;
  AQuestion.TransID.Options[aoB] := AQuery.FieldByName('id_b').AsString;
  AQuestion.TransID.Options[aoC] := AQuery.FieldByName('id_c').AsString;
  AQuestion.TransID.Options[aoD] := AQuery.FieldByName('id_d').AsString;
  AQuestion.TransID.Explanation := AQuery.FieldByName('id_exp').AsString;

  // English translation
  AQuestion.TransEN.LangCode := 'en';
  AQuestion.TransEN.QuestionText := AQuery.FieldByName('en_q').AsString;
  AQuestion.TransEN.Options[aoA] := AQuery.FieldByName('en_a').AsString;
  AQuestion.TransEN.Options[aoB] := AQuery.FieldByName('en_b').AsString;
  AQuestion.TransEN.Options[aoC] := AQuery.FieldByName('en_c').AsString;
  AQuestion.TransEN.Options[aoD] := AQuery.FieldByName('en_d').AsString;
  AQuestion.TransEN.Explanation := AQuery.FieldByName('en_exp').AsString;
end;

function TQuestionRepository.ContainsInt64(const AArr: array of Int64;
  AValue: Int64): Boolean;
var
  I: Integer;
begin
  for I := Low(AArr) to High(AArr) do
    if AArr[I] = AValue then
      Exit(True);
  Result := False;
end;

function TQuestionRepository.ValidateQuestion(const AQuestion: TQuestionRecord;
  out AErrorMsg: string): Boolean;

  function CheckSingleTranslation(const T: TQuestionTranslation;
    const ALangLabel: string; out Err: string): Boolean;
  var
    Opt1, Opt2: TValidAnswerOption;
  begin
    Result := False;
    if Length(Trim(T.QuestionText)) > MAX_QUESTION_LEN then
    begin
      Err := Format('[%s] Question exceeds %d characters.', [ALangLabel, MAX_QUESTION_LEN]);
      Exit;
    end;

    for Opt1 := aoA to aoD do
    begin
      if Trim(T.Options[Opt1]) = '' then
      begin
        Err := Format('[%s] Option %s cannot be empty.', [ALangLabel, AnswerOptionToChar(Opt1)]);
        Exit;
      end;
      if Length(Trim(T.Options[Opt1])) > MAX_OPTION_LEN then
      begin
        Err := Format('[%s] Option %s exceeds %d characters.', [ALangLabel, AnswerOptionToChar(Opt1), MAX_OPTION_LEN]);
        Exit;
      end;
    end;

    // Ensure all 4 options are distinct
    for Opt1 := aoA to aoC do
      for Opt2 := Succ(Opt1) to aoD do
        if SameText(Trim(T.Options[Opt1]), Trim(T.Options[Opt2])) then
        begin
          Err := Format('[%s] Options %s and %s must be distinct.',
            [ALangLabel, AnswerOptionToChar(Opt1), AnswerOptionToChar(Opt2)]);
          Exit;
        end;

    if Length(Trim(T.Explanation)) > MAX_EXPLANATION_LEN then
    begin
      Err := Format('[%s] Explanation exceeds %d characters.', [ALangLabel, MAX_EXPLANATION_LEN]);
      Exit;
    end;

    Result := True;
  end;

var
  HasID, HasEN: Boolean;
begin
  Result := False;
  AErrorMsg := '';

  if (AQuestion.Level < MIN_LEVEL) or (AQuestion.Level > MAX_LEVELS) then
  begin
    AErrorMsg := Format('Level must be between %d and %d.', [MIN_LEVEL, MAX_LEVELS]);
    Exit;
  end;

  if Trim(AQuestion.Category) = '' then
  begin
    AErrorMsg := 'Category cannot be empty.';
    Exit;
  end;

  HasID := Trim(AQuestion.TransID.QuestionText) <> '';
  HasEN := Trim(AQuestion.TransEN.QuestionText) <> '';

  if (not HasID) and (not HasEN) then
  begin
    AErrorMsg := 'At least one translation (Indonesian or English) is required.';
    Exit;
  end;

  if HasID and not CheckSingleTranslation(AQuestion.TransID, 'ID', AErrorMsg) then
    Exit;

  if HasEN and not CheckSingleTranslation(AQuestion.TransEN, 'EN', AErrorMsg) then
    Exit;

  Result := True;
end;

function TQuestionRepository.IsDuplicateQuestion(const AQuestionText: string;
  AExcludeID: Int64): Boolean;
var
  CleanText: string;
  Q: TSQLQuery;
begin
  Result := False;
  CleanText := LowerCase(Trim(AQuestionText));
  if (CleanText = '') or (not DB.IsConnected) then
    Exit;

  Q := DB.CreateQuery;
  try
    Q.SQL.Text :=
      'SELECT COUNT(*) FROM question_translations ' +
      'WHERE LOWER(TRIM(question_text)) = :qtext AND question_id <> :exid;';
    Q.ParamByName('qtext').AsString := CleanText;
    Q.ParamByName('exid').AsLargeInt := AExcludeID;
    Q.Open;
    if not Q.EOF then
      Result := Q.Fields[0].AsInteger > 0;
    Q.Close;
  finally
    Q.Free;
  end;
end;

function TQuestionRepository.FindIDByUUID(const AUUID: string): Int64;
var
  Q: TSQLQuery;
begin
  Result := 0;
  if (Trim(AUUID) = '') or (not DB.IsConnected) then
    Exit;

  Q := DB.CreateQuery;
  try
    Q.SQL.Text := 'SELECT id FROM questions WHERE uuid = :uuid LIMIT 1;';
    Q.ParamByName('uuid').AsString := Trim(AUUID);
    Q.Open;
    if not Q.EOF then
      Result := Q.Fields[0].AsLargeInt;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TQuestionRepository.UpsertTranslation(AQuery: TSQLQuery;
  AQuestionID: Int64; const ATrans: TQuestionTranslation);
begin
  AQuery.SQL.Text :=
    'INSERT OR REPLACE INTO question_translations ' +
    '(question_id, lang_code, question_text, option_a, option_b, option_c, option_d, explanation) ' +
    'VALUES (:qid, :lang, :qtext, :opta, :optb, :optc, :optd, :expl);';
  AQuery.ParamByName('qid').AsLargeInt := AQuestionID;
  AQuery.ParamByName('lang').AsString := LowerCase(Trim(ATrans.LangCode));
  AQuery.ParamByName('qtext').AsString := Trim(ATrans.QuestionText);
  AQuery.ParamByName('opta').AsString := Trim(ATrans.Options[aoA]);
  AQuery.ParamByName('optb').AsString := Trim(ATrans.Options[aoB]);
  AQuery.ParamByName('optc').AsString := Trim(ATrans.Options[aoC]);
  AQuery.ParamByName('optd').AsString := Trim(ATrans.Options[aoD]);
  AQuery.ParamByName('expl').AsString := Trim(ATrans.Explanation);
  AQuery.ExecSQL;
end;

procedure TQuestionRepository.DeleteTranslation(AQuery: TSQLQuery;
  AQuestionID: Int64; const ALangCode: string);
begin
  AQuery.SQL.Text :=
    'DELETE FROM question_translations WHERE question_id = :qid AND lang_code = :lang;';
  AQuery.ParamByName('qid').AsLargeInt := AQuestionID;
  AQuery.ParamByName('lang').AsString := LowerCase(Trim(ALangCode));
  AQuery.ExecSQL;
end;

function TQuestionRepository.SaveQuestion(var AQuestion: TQuestionRecord): Boolean;
var
  ErrMsg: string;
  QMaster, QTrans: TSQLQuery;
  ManageTrans: Boolean;
  ExistingID: Int64;
begin
  Result := False;
  FLastError := '';

  if not DB.IsConnected then
  begin
    FLastError := 'Database is not connected.';
    Exit;
  end;

  if not ValidateQuestion(AQuestion, ErrMsg) then
  begin
    FLastError := ErrMsg;
    Exit;
  end;

  if Trim(AQuestion.UUID) = '' then
    AQuestion.UUID := GenerateUUIDv4;

  if AQuestion.ID <= 0 then
  begin
    ExistingID := FindIDByUUID(AQuestion.UUID);
    if ExistingID > 0 then
      AQuestion.ID := ExistingID;
  end;

  QMaster := DB.CreateQuery;
  QTrans := DB.CreateQuery;
  ManageTrans := not DB.InTransaction;
  try
    if ManageTrans then
      DB.BeginTransaction;
    try
      if AQuestion.ID <= 0 then
      begin
        QMaster.SQL.Text :=
          'INSERT INTO questions (uuid, level, category, correct_option, source, is_active, cycle_seen) ' +
          'VALUES (:uuid, :lvl, :cat, :corr, :src, :active, 0);';
        QMaster.ParamByName('uuid').AsString := Trim(AQuestion.UUID);
        QMaster.ParamByName('lvl').AsInteger := AQuestion.Level;
        QMaster.ParamByName('cat').AsString := Trim(AQuestion.Category);
        QMaster.ParamByName('corr').AsString := AnswerOptionToChar(AQuestion.CorrectOption);
        QMaster.ParamByName('src').AsString := QuestionSourceToStr(AQuestion.Source);
        if AQuestion.IsActive then
          QMaster.ParamByName('active').AsInteger := 1
        else
          QMaster.ParamByName('active').AsInteger := 0;
        QMaster.ExecSQL;

        QMaster.SQL.Text := 'SELECT last_insert_rowid();';
        QMaster.Open;
        AQuestion.ID := QMaster.Fields[0].AsLargeInt;
        QMaster.Close;
      end
      else
      begin
        // Preserve shuffle-bag metadata (cycle_seen, last_shown_at, times_shown) on update
        QMaster.SQL.Text :=
          'UPDATE questions SET level = :lvl, category = :cat, correct_option = :corr, ' +
          'source = :src, is_active = :active WHERE id = :id;';
        QMaster.ParamByName('lvl').AsInteger := AQuestion.Level;
        QMaster.ParamByName('cat').AsString := Trim(AQuestion.Category);
        QMaster.ParamByName('corr').AsString := AnswerOptionToChar(AQuestion.CorrectOption);
        QMaster.ParamByName('src').AsString := QuestionSourceToStr(AQuestion.Source);
        if AQuestion.IsActive then
          QMaster.ParamByName('active').AsInteger := 1
        else
          QMaster.ParamByName('active').AsInteger := 0;
        QMaster.ParamByName('id').AsLargeInt := AQuestion.ID;
        QMaster.ExecSQL;
      end;

      AQuestion.TransID.LangCode := 'id';
      if HasValidTranslation(AQuestion.TransID) then
        UpsertTranslation(QTrans, AQuestion.ID, AQuestion.TransID)
      else
        DeleteTranslation(QTrans, AQuestion.ID, 'id');

      AQuestion.TransEN.LangCode := 'en';
      if HasValidTranslation(AQuestion.TransEN) then
        UpsertTranslation(QTrans, AQuestion.ID, AQuestion.TransEN)
      else
        DeleteTranslation(QTrans, AQuestion.ID, 'en');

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
    QTrans.Free;
    QMaster.Free;
  end;
end;

function TQuestionRepository.DeleteQuestion(AQuestionID: Int64): Boolean;
var
  Q: TSQLQuery;
  ManageTrans: Boolean;
begin
  Result := False;
  FLastError := '';
  if (AQuestionID <= 0) or (not DB.IsConnected) then
    Exit;

  Q := DB.CreateQuery;
  ManageTrans := not DB.InTransaction;
  try
    if ManageTrans then
      DB.BeginTransaction;
    try
      Q.SQL.Text := 'DELETE FROM questions WHERE id = :id;';
      Q.ParamByName('id').AsLargeInt := AQuestionID;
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

function TQuestionRepository.SetQuestionActive(AQuestionID: Int64;
  AActive: Boolean): Boolean;
var
  Q: TSQLQuery;
  ManageTrans: Boolean;
begin
  Result := False;
  FLastError := '';
  if (AQuestionID <= 0) or (not DB.IsConnected) then
    Exit;

  Q := DB.CreateQuery;
  ManageTrans := not DB.InTransaction;
  try
    if ManageTrans then
      DB.BeginTransaction;
    try
      Q.SQL.Text := 'UPDATE questions SET is_active = :active WHERE id = :id;';
      if AActive then
        Q.ParamByName('active').AsInteger := 1
      else
        Q.ParamByName('active').AsInteger := 0;
      Q.ParamByName('id').AsLargeInt := AQuestionID;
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

function TQuestionRepository.GetQuestionByID(AQuestionID: Int64;
  out AQuestion: TQuestionRecord): Boolean;
var
  Q: TSQLQuery;
begin
  Result := False;
  ClearQuestionRecord(AQuestion);
  if (AQuestionID <= 0) or (not DB.IsConnected) then
    Exit;

  Q := DB.CreateQuery;
  try
    Q.SQL.Text := BaseSelectSQL + 'WHERE q.id = :id LIMIT 1;';
    Q.ParamByName('id').AsLargeInt := AQuestionID;
    Q.Open;
    if not Q.EOF then
    begin
      ReadRowIntoQuestion(Q, AQuestion);
      Result := True;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

function TQuestionRepository.GetQuestionByUUID(const AUUID: string;
  out AQuestion: TQuestionRecord): Boolean;
var
  Q: TSQLQuery;
begin
  Result := False;
  ClearQuestionRecord(AQuestion);
  if (Trim(AUUID) = '') or (not DB.IsConnected) then
    Exit;

  Q := DB.CreateQuery;
  try
    Q.SQL.Text := BaseSelectSQL + 'WHERE q.uuid = :uuid LIMIT 1;';
    Q.ParamByName('uuid').AsString := Trim(AUUID);
    Q.Open;
    if not Q.EOF then
    begin
      ReadRowIntoQuestion(Q, AQuestion);
      Result := True;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

function TQuestionRepository.SearchQuestions(
  const AFilter: TQuestionFilter): TQuestionArray;
var
  Q: TSQLQuery;
  SQLWhere, LangFilter, SearchLike: string;
  Count: Integer;
begin
  Result := nil;
  if not DB.IsConnected then
    Exit;

  SQLWhere := 'WHERE 1=1 ';
  if (AFilter.Level >= MIN_LEVEL) and (AFilter.Level <= MAX_LEVELS) then
    SQLWhere := SQLWhere + 'AND q.level = :lvl ';
  if Trim(AFilter.Category) <> '' then
    SQLWhere := SQLWhere + 'AND q.category = :cat ';
  if Trim(AFilter.Source) <> '' then
    SQLWhere := SQLWhere + 'AND q.source = :src ';
  if AFilter.ActiveOnly then
    SQLWhere := SQLWhere + 'AND q.is_active = 1 ';

  LangFilter := UpperCase(Trim(AFilter.LangStatus));
  if LangFilter = 'BILINGUAL' then
    SQLWhere := SQLWhere + 'AND tid.id IS NOT NULL AND ten.id IS NOT NULL '
  else if LangFilter = 'ID_ONLY' then
    SQLWhere := SQLWhere + 'AND tid.id IS NOT NULL AND ten.id IS NULL '
  else if LangFilter = 'EN_ONLY' then
    SQLWhere := SQLWhere + 'AND ten.id IS NOT NULL AND tid.id IS NULL ';

  if Trim(AFilter.SearchText) <> '' then
    SQLWhere := SQLWhere +
      'AND (LOWER(COALESCE(tid.question_text, '''')) LIKE :qsearch ' +
      '  OR LOWER(COALESCE(ten.question_text, '''')) LIKE :qsearch ' +
      '  OR LOWER(q.category) LIKE :qsearch ' +
      '  OR LOWER(q.uuid) LIKE :qsearch) ';

  Q := DB.CreateQuery;
  try
    Q.SQL.Text := BaseSelectSQL + SQLWhere + 'ORDER BY q.level ASC, q.id ASC;';

    if (AFilter.Level >= MIN_LEVEL) and (AFilter.Level <= MAX_LEVELS) then
      Q.ParamByName('lvl').AsInteger := AFilter.Level;
    if Trim(AFilter.Category) <> '' then
      Q.ParamByName('cat').AsString := Trim(AFilter.Category);
    if Trim(AFilter.Source) <> '' then
      Q.ParamByName('src').AsString := UpperCase(Trim(AFilter.Source));
    if Trim(AFilter.SearchText) <> '' then
    begin
      SearchLike := '%' + LowerCase(Trim(AFilter.SearchText)) + '%';
      Q.ParamByName('qsearch').AsString := SearchLike;
    end;

    Q.Open;
    Count := 0;
    SetLength(Result, 64);
    while not Q.EOF do
    begin
      if Count >= Length(Result) then
        SetLength(Result, Length(Result) * 2);
      ReadRowIntoQuestion(Q, Result[Count]);
      Inc(Count);
      Q.Next;
    end;
    SetLength(Result, Count);
    Q.Close;
  finally
    Q.Free;
  end;
end;

function TQuestionRepository.GetLevelQuotas: TLevelQuotaArray;
var
  I, Lvl: Integer;
  Q: TSQLQuery;
begin
  for I := MIN_LEVEL to MAX_LEVELS do
  begin
    Result[I].Level := I;
    Result[I].TotalCount := 0;
    Result[I].ActiveCount := 0;
    Result[I].BilingualCount := 0;
  end;

  if not DB.IsConnected then
    Exit;

  Q := DB.CreateQuery;
  try
    Q.SQL.Text :=
      'SELECT q.level, ' +
      '       COUNT(q.id) AS total_cnt, ' +
      '       SUM(CASE WHEN q.is_active = 1 THEN 1 ELSE 0 END) AS active_cnt, ' +
      '       SUM(CASE WHEN ( ' +
      '         EXISTS(SELECT 1 FROM question_translations t1 WHERE t1.question_id = q.id AND t1.lang_code = ''id'' AND TRIM(t1.question_text) <> '''') AND ' +
      '         EXISTS(SELECT 1 FROM question_translations t2 WHERE t2.question_id = q.id AND t2.lang_code = ''en'' AND TRIM(t2.question_text) <> '''') ' +
      '       ) THEN 1 ELSE 0 END) AS bilingual_cnt ' +
      'FROM questions q ' +
      'GROUP BY q.level;';
    Q.Open;
    while not Q.EOF do
    begin
      Lvl := Q.FieldByName('level').AsInteger;
      if (Lvl >= MIN_LEVEL) and (Lvl <= MAX_LEVELS) then
      begin
        Result[Lvl].TotalCount := Q.FieldByName('total_cnt').AsInteger;
        Result[Lvl].ActiveCount := Q.FieldByName('active_cnt').AsInteger;
        Result[Lvl].BilingualCount := Q.FieldByName('bilingual_cnt').AsInteger;
      end;
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

function TQuestionRepository.GetDistinctCategories: TGameStringArray;
var
  Q: TSQLQuery;
  Count: Integer;
begin
  Result := nil;
  if not DB.IsConnected then
    Exit;

  Q := DB.CreateQuery;
  try
    Q.SQL.Text :=
      'SELECT DISTINCT category FROM questions ' +
      'WHERE TRIM(category) <> '''' ORDER BY category ASC;';
    Q.Open;
    Count := 0;
    SetLength(Result, 16);
    while not Q.EOF do
    begin
      if Count >= Length(Result) then
        SetLength(Result, Length(Result) * 2);
      Result[Count] := Q.Fields[0].AsString;
      Inc(Count);
      Q.Next;
    end;
    SetLength(Result, Count);
    Q.Close;
  finally
    Q.Free;
  end;
end;

function TQuestionRepository.DrawNextQuestionForLevel(ALevel: Integer;
  const ALangCode: string; AExcludeID: Int64;
  out AQuestion: TQuestionRecord): Boolean;
var
  Q: TSQLQuery;
  CurrentCycle, TotalActive, CooldownK, Cnt: Integer;
  AllActiveIDs, CooldownIDs, Candidates: array of Int64;
  ChosenID, ItemID, LastLevelID: Int64;
  I: Integer;
  ManageTrans: Boolean;
begin
  Result := False;
  ClearQuestionRecord(AQuestion);
  FLastError := '';

  if (ALevel < MIN_LEVEL) or (ALevel > MAX_LEVELS) or (not DB.IsConnected) then
    Exit;

  LastLevelID := FLastDrawnByLevel[ALevel];

  Q := DB.CreateQuery;
  try
    // 1. Collect all active questions for this level ordered by least times_shown
    Q.SQL.Text :=
      'SELECT q.id FROM questions q ' +
      'WHERE q.level = :lvl AND q.is_active = 1 ' +
      '  AND EXISTS (SELECT 1 FROM question_translations qt WHERE qt.question_id = q.id AND qt.lang_code = :lang AND TRIM(qt.question_text) <> '''') ' +
      'ORDER BY q.times_shown ASC, q.id ASC;';
    Q.ParamByName('lvl').AsInteger := ALevel;
    Q.ParamByName('lang').AsString := LowerCase(Trim(ALangCode));
    Q.Open;

    Cnt := 0;
    SetLength(AllActiveIDs, 16);
    while not Q.EOF do
    begin
      if Cnt >= Length(AllActiveIDs) then
        SetLength(AllActiveIDs, Length(AllActiveIDs) * 2);
      AllActiveIDs[Cnt] := Q.Fields[0].AsLargeInt;
      Inc(Cnt);
      Q.Next;
    end;
    SetLength(AllActiveIDs, Cnt);
    Q.Close;

    // Fallback to any active translation if none exist in requested language
    if Length(AllActiveIDs) = 0 then
    begin
      Q.SQL.Text :=
        'SELECT q.id FROM questions q ' +
        'WHERE q.level = :lvl AND q.is_active = 1 ' +
        '  AND EXISTS (SELECT 1 FROM question_translations qt WHERE qt.question_id = q.id AND TRIM(qt.question_text) <> '''') ' +
        'ORDER BY q.times_shown ASC, q.id ASC;';
      Q.ParamByName('lvl').AsInteger := ALevel;
      Q.Open;

      Cnt := 0;
      SetLength(AllActiveIDs, 16);
      while not Q.EOF do
      begin
        if Cnt >= Length(AllActiveIDs) then
          SetLength(AllActiveIDs, Length(AllActiveIDs) * 2);
        AllActiveIDs[Cnt] := Q.Fields[0].AsLargeInt;
        Inc(Cnt);
        Q.Next;
      end;
      SetLength(AllActiveIDs, Cnt);
      Q.Close;
    end;

    TotalActive := Length(AllActiveIDs);
    if TotalActive = 0 then
      Exit;

    // 2. Fetch current shuffle-bag cycle for this level
    Q.SQL.Text := 'SELECT current_cycle FROM level_cycles WHERE level = :lvl;';
    Q.ParamByName('lvl').AsInteger := ALevel;
    Q.Open;
    if not Q.EOF then
      CurrentCycle := Q.Fields[0].AsInteger
    else
      CurrentCycle := 1;
    Q.Close;

    // 3. Query unseen questions in the current cycle
    Q.SQL.Text :=
      'SELECT q.id FROM questions q ' +
      'WHERE q.level = :lvl AND q.is_active = 1 AND q.cycle_seen < :cyc ' +
      'ORDER BY q.times_shown ASC;';
    Q.ParamByName('lvl').AsInteger := ALevel;
    Q.ParamByName('cyc').AsInteger := CurrentCycle;
    Q.Open;

    Cnt := 0;
    SetLength(Candidates, TotalActive);
    while not Q.EOF do
    begin
      ItemID := Q.Fields[0].AsLargeInt;
      if (ItemID <> AExcludeID) and (ItemID <> LastLevelID) and ContainsInt64(AllActiveIDs, ItemID) then
      begin
        Candidates[Cnt] := ItemID;
        Inc(Cnt);
      end;
      Q.Next;
    end;
    SetLength(Candidates, Cnt);
    Q.Close;

    // 4. If deck is exhausted for this cycle, advance cycle +1 and apply Boundary Cooldown
    if Length(Candidates) = 0 then
    begin
      Inc(CurrentCycle);
      ManageTrans := not DB.InTransaction;
      if ManageTrans then
        DB.BeginTransaction;
      try
        Q.SQL.Text :=
          'INSERT OR REPLACE INTO level_cycles (level, current_cycle) VALUES (:lvl, :cyc);';
        Q.ParamByName('lvl').AsInteger := ALevel;
        Q.ParamByName('cyc').AsInteger := CurrentCycle;
        Q.ExecSQL;
        if ManageTrans then
          DB.CommitTransaction;
      except
        if ManageTrans then
          DB.RollbackTransaction;
        raise;
      end;

      // Boundary Cooldown: K = min(2, floor(N / 2)) most recently shown questions
      CooldownK := TotalActive div 2;
      if CooldownK > 2 then
        CooldownK := 2;

      CooldownIDs := nil;
      if CooldownK > 0 then
      begin
        Q.SQL.Text :=
          'SELECT id FROM questions ' +
          'WHERE level = :lvl AND is_active = 1 AND last_shown_at IS NOT NULL ' +
          'ORDER BY last_shown_at DESC, times_shown DESC LIMIT :k;';
        Q.ParamByName('lvl').AsInteger := ALevel;
        Q.ParamByName('k').AsInteger := CooldownK;
        Q.Open;

        Cnt := 0;
        SetLength(CooldownIDs, CooldownK);
        while not Q.EOF do
        begin
          CooldownIDs[Cnt] := Q.Fields[0].AsLargeInt;
          Inc(Cnt);
          Q.Next;
        end;
        SetLength(CooldownIDs, Cnt);
        Q.Close;
      end;

      // Filter out AExcludeID, LastLevelID, and CooldownIDs
      Cnt := 0;
      SetLength(Candidates, TotalActive);
      for I := 0 to TotalActive - 1 do
      begin
        ItemID := AllActiveIDs[I];
        if (ItemID <> AExcludeID) and (ItemID <> LastLevelID) and
           (not ContainsInt64(CooldownIDs, ItemID)) then
        begin
          Candidates[Cnt] := ItemID;
          Inc(Cnt);
        end;
      end;
      SetLength(Candidates, Cnt);

      // Relax cooldown while still strictly avoiding immediate repeat
      if Length(Candidates) = 0 then
      begin
        Cnt := 0;
        SetLength(Candidates, TotalActive);
        for I := 0 to TotalActive - 1 do
        begin
          ItemID := AllActiveIDs[I];
          if (ItemID <> AExcludeID) and (ItemID <> LastLevelID) then
          begin
            Candidates[Cnt] := ItemID;
            Inc(Cnt);
          end;
        end;
        SetLength(Candidates, Cnt);
      end;

      // Final fallback if pool has only 1 active question in total
      if Length(Candidates) = 0 then
      begin
        Cnt := 0;
        SetLength(Candidates, TotalActive);
        for I := 0 to TotalActive - 1 do
        begin
          ItemID := AllActiveIDs[I];
          if ItemID <> AExcludeID then
          begin
            Candidates[Cnt] := ItemID;
            Inc(Cnt);
          end;
        end;
        SetLength(Candidates, Cnt);
      end;
    end;

    // If AExcludeID was the sole question (e.g. Switch Question with 1 question in DB), abort
    if Length(Candidates) = 0 then
      Exit;

    // 5. Shuffle eligible candidates with Fisher-Yates & pick uniformly at random
    ShuffleInt64Array(Candidates, Length(Candidates));
    ChosenID := Candidates[Random(Length(Candidates))];
    FLastDrawnByLevel[ALevel] := ChosenID;

    ManageTrans := not DB.InTransaction;
    if ManageTrans then
      DB.BeginTransaction;
    try
      Q.SQL.Text :=
        'UPDATE questions SET cycle_seen = :cyc, last_shown_at = CURRENT_TIMESTAMP, ' +
        'times_shown = times_shown + 1 WHERE id = :id;';
      Q.ParamByName('cyc').AsInteger := CurrentCycle;
      Q.ParamByName('id').AsLargeInt := ChosenID;
      Q.ExecSQL;

      if ManageTrans then
        DB.CommitTransaction;
    except
      on E: Exception do
      begin
        FLastError := E.Message;
        if ManageTrans then
          DB.RollbackTransaction;
        Exit;
      end;
    end;

    Result := GetQuestionByID(ChosenID, AQuestion);
  finally
    Q.Free;
  end;
end;

function TQuestionRepository.DrawMarathonQuestions(
  const ALangCode: string): TQuestionArray;
var
  Lvl, Step, TotalCount: Integer;
  Item: TQuestionRecord;
begin
  Result := nil;
  SetLength(Result, MARATHON_TOTAL);
  TotalCount := 0;

  for Lvl := MIN_LEVEL to MAX_LEVELS do
  begin
    for Step := 1 to QUESTIONS_PER_LEVEL do
    begin
      if DrawNextQuestionForLevel(Lvl, ALangCode, 0, Item) then
      begin
        Result[TotalCount] := Item;
        Inc(TotalCount);
      end
      else
        Break;
    end;
  end;

  SetLength(Result, TotalCount);
end;

function TQuestionRepository.ResetLevelCycle(ALevel: Integer): Boolean;
var
  Q: TSQLQuery;
  ManageTrans: Boolean;
  Lvl: Integer;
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
      if (ALevel >= MIN_LEVEL) and (ALevel <= MAX_LEVELS) then
      begin
        FLastDrawnByLevel[ALevel] := 0;
        Q.SQL.Text := 'UPDATE questions SET cycle_seen = 0 WHERE level = :lvl;';
        Q.ParamByName('lvl').AsInteger := ALevel;
        Q.ExecSQL;

        Q.SQL.Text := 'UPDATE level_cycles SET current_cycle = 1 WHERE level = :lvl;';
        Q.ParamByName('lvl').AsInteger := ALevel;
        Q.ExecSQL;
      end
      else
      begin
        for Lvl := MIN_LEVEL to MAX_LEVELS do
          FLastDrawnByLevel[Lvl] := 0;
        Q.SQL.Text := 'UPDATE questions SET cycle_seen = 0;';
        Q.ExecSQL;

        Q.SQL.Text := 'UPDATE level_cycles SET current_cycle = 1;';
        Q.ExecSQL;
      end;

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

function TQuestionRepository.ExportPackToJSON(const AFilePath, APackID,
  APackName, AAuthor, ADescription: string; ALevelFilter: Integer): Integer;
var
  Filter: TQuestionFilter;
  Questions: TQuestionArray;
  RootObj, InfoObj, QObj, TransMapObj, LangObj: TJSONObject;
  LangArr, QArr: TJSONArray;
  I: Integer;
  JsonStr: string;
  Stream: TFileStream;
  TargetDir: string;
begin
  Result := 0;
  FLastError := '';

  Filter := Default(TQuestionFilter);
  Filter.Level := ALevelFilter;
  Questions := SearchQuestions(Filter);
  if Length(Questions) = 0 then
  begin
    FLastError := 'No questions available to export.';
    Exit;
  end;

  RootObj := TJSONObject.Create;
  try
    InfoObj := TJSONObject.Create;
    InfoObj.Add('schema_version', '1.0');
    InfoObj.Add('pack_id', APackID);
    InfoObj.Add('pack_name', APackName);
    InfoObj.Add('author', AAuthor);
    InfoObj.Add('description', ADescription);
    InfoObj.Add('exported_at', FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', LocalTimeToUniversal(Now)));

    LangArr := TJSONArray.Create;
    LangArr.Add('id');
    LangArr.Add('en');
    InfoObj.Add('languages', LangArr);
    InfoObj.Add('question_count', Length(Questions));
    RootObj.Add('pack_info', InfoObj);

    QArr := TJSONArray.Create;
    for I := 0 to High(Questions) do
    begin
      QObj := TJSONObject.Create;
      QObj.Add('uuid', Questions[I].UUID);
      QObj.Add('level', Questions[I].Level);
      QObj.Add('category', Questions[I].Category);
      QObj.Add('correct_option', AnswerOptionToChar(Questions[I].CorrectOption));
      QObj.Add('source', QuestionSourceToStr(Questions[I].Source));
      QObj.Add('is_active', Questions[I].IsActive);

      TransMapObj := TJSONObject.Create;
      if HasValidTranslation(Questions[I].TransID) then
      begin
        LangObj := TJSONObject.Create;
        LangObj.Add('question_text', Questions[I].TransID.QuestionText);
        LangObj.Add('option_a', Questions[I].TransID.Options[aoA]);
        LangObj.Add('option_b', Questions[I].TransID.Options[aoB]);
        LangObj.Add('option_c', Questions[I].TransID.Options[aoC]);
        LangObj.Add('option_d', Questions[I].TransID.Options[aoD]);
        LangObj.Add('explanation', Questions[I].TransID.Explanation);
        TransMapObj.Add('id', LangObj);
      end;

      if HasValidTranslation(Questions[I].TransEN) then
      begin
        LangObj := TJSONObject.Create;
        LangObj.Add('question_text', Questions[I].TransEN.QuestionText);
        LangObj.Add('option_a', Questions[I].TransEN.Options[aoA]);
        LangObj.Add('option_b', Questions[I].TransEN.Options[aoB]);
        LangObj.Add('option_c', Questions[I].TransEN.Options[aoC]);
        LangObj.Add('option_d', Questions[I].TransEN.Options[aoD]);
        LangObj.Add('explanation', Questions[I].TransEN.Explanation);
        TransMapObj.Add('en', LangObj);
      end;

      QObj.Add('translations', TransMapObj);
      QArr.Add(QObj);
    end;
    RootObj.Add('questions', QArr);

    TargetDir := ExtractFileDir(AFilePath);
    if (TargetDir <> '') and not DirectoryExists(TargetDir) then
      ForceDirectories(TargetDir);

    // Write UTF-8 without BOM
    JsonStr := RootObj.FormatJSON([], 2);
    Stream := TFileStream.Create(AFilePath, fmCreate);
    try
      if Length(JsonStr) > 0 then
        Stream.WriteBuffer(JsonStr[1], Length(JsonStr));
      Result := Length(Questions);
    finally
      Stream.Free;
    end;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      Result := 0;
    end;
  end;
  RootObj.Free;
end;

function TQuestionRepository.LoadPackFromJSON(
  const AFilePath: string): TStagingQuestionArray;
var
  Stream: TFileStream;
  BOM: array[0..2] of Byte;
  RootData: TJSONData;
  RootObj, QObj, TransMap, LangObj: TJSONObject;
  QArray: TJSONArray;
  I, Cnt: Integer;
  Item: TStagingQuestionItem;
  CorrStr, ErrMsg: string;
  ParsedOpt: TAnswerOption;
begin
  Result := nil;
  FLastError := '';

  if not FileExists(AFilePath) then
  begin
    FLastError := 'Pack file not found: ' + AFilePath;
    Exit;
  end;

  Stream := nil;
  RootData := nil;
  try
    Stream := TFileStream.Create(AFilePath, fmOpenRead or fmShareDenyNone);
    if Stream.Size >= 3 then
    begin
      Stream.ReadBuffer(BOM[0], 3);
      if not ((BOM[0] = $EF) and (BOM[1] = $BB) and (BOM[2] = $BF)) then
        Stream.Position := 0;
    end;

    RootData := GetJSON(Stream, True);
    if (RootData = nil) or not (RootData is TJSONObject) then
    begin
      FLastError := 'Invalid JSON structure in pack file.';
      Exit;
    end;

    RootObj := TJSONObject(RootData);
    QArray := RootObj.Find('questions') as TJSONArray;
    if QArray = nil then
    begin
      FLastError := 'Missing "questions" array in pack file.';
      Exit;
    end;

    SetLength(Result, QArray.Count);
    Cnt := 0;

    for I := 0 to QArray.Count - 1 do
    begin
      if not (QArray.Items[I] is TJSONObject) then
        Continue;

      QObj := TJSONObject(QArray.Items[I]);
      Item := Default(TStagingQuestionItem);
      ClearQuestionRecord(Item.Question);

      Item.Question.UUID := Trim(QObj.Get('uuid', ''));
      if Item.Question.UUID = '' then
        Item.Question.UUID := GenerateUUIDv4;

      Item.Question.Level := QObj.Get('level', MIN_LEVEL);
      Item.Question.Category := Trim(QObj.Get('category', 'General'));

      CorrStr := UpperCase(Trim(QObj.Get('correct_option', 'A')));
      ParsedOpt := aoNone;
      if CorrStr <> '' then
        ParsedOpt := CharToAnswerOption(CorrStr[1]);
      if ParsedOpt in [aoA..aoD] then
        Item.Question.CorrectOption := TValidAnswerOption(ParsedOpt)
      else
        Item.Question.CorrectOption := aoA;

      Item.Question.Source := StrToQuestionSource(QObj.Get('source', 'MANUAL'));
      Item.Question.IsActive := QObj.Get('is_active', True);

      TransMap := QObj.Find('translations') as TJSONObject;
      if TransMap <> nil then
      begin
        LangObj := TransMap.Find('id') as TJSONObject;
        if LangObj <> nil then
        begin
          Item.Question.TransID.LangCode := 'id';
          Item.Question.TransID.QuestionText := Trim(LangObj.Get('question_text', ''));
          Item.Question.TransID.Options[aoA] := Trim(LangObj.Get('option_a', ''));
          Item.Question.TransID.Options[aoB] := Trim(LangObj.Get('option_b', ''));
          Item.Question.TransID.Options[aoC] := Trim(LangObj.Get('option_c', ''));
          Item.Question.TransID.Options[aoD] := Trim(LangObj.Get('option_d', ''));
          Item.Question.TransID.Explanation := Trim(LangObj.Get('explanation', ''));
        end;

        LangObj := TransMap.Find('en') as TJSONObject;
        if LangObj <> nil then
        begin
          Item.Question.TransEN.LangCode := 'en';
          Item.Question.TransEN.QuestionText := Trim(LangObj.Get('question_text', ''));
          Item.Question.TransEN.Options[aoA] := Trim(LangObj.Get('option_a', ''));
          Item.Question.TransEN.Options[aoB] := Trim(LangObj.Get('option_b', ''));
          Item.Question.TransEN.Options[aoC] := Trim(LangObj.Get('option_c', ''));
          Item.Question.TransEN.Options[aoD] := Trim(LangObj.Get('option_d', ''));
          Item.Question.TransEN.Explanation := Trim(LangObj.Get('explanation', ''));
        end;
      end;

      // Check duplicate UUID or duplicate question text in SQLite
      Item.IsDuplicate := (FindIDByUUID(Item.Question.UUID) > 0) or
                          IsDuplicateQuestion(Item.Question.TransID.QuestionText) or
                          IsDuplicateQuestion(Item.Question.TransEN.QuestionText);

      if ValidateQuestion(Item.Question, ErrMsg) then
      begin
        Item.ValidationError := '';
        Item.Selected := not Item.IsDuplicate;
      end
      else
      begin
        Item.ValidationError := ErrMsg;
        Item.Selected := False;
      end;

      Result[Cnt] := Item;
      Inc(Cnt);
    end;

    SetLength(Result, Cnt);
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      Result := nil;
    end;
  end;

  RootData.Free;
  Stream.Free;
end;

function TQuestionRepository.ImportStagingQuestions(
  const AItems: TStagingQuestionArray;
  AConflictAction: TImportConflictAction): Integer;
var
  I: Integer;
  QCopy: TQuestionRecord;
  ExistingID: Int64;
begin
  Result := 0;
  FLastError := '';

  if (Length(AItems) = 0) or (not DB.IsConnected) then
    Exit;

  DB.BeginTransaction;
  try
    for I := 0 to High(AItems) do
    begin
      if not AItems[I].Selected then
        Continue;

      QCopy := AItems[I].Question;
      ExistingID := FindIDByUUID(QCopy.UUID);

      if (ExistingID > 0) or AItems[I].IsDuplicate then
      begin
        if AConflictAction = icaSkip then
          Continue
        else if AConflictAction = icaOverwrite then
          QCopy.ID := ExistingID;
      end;

      if SaveQuestion(QCopy) then
        Inc(Result);
    end;

    DB.CommitTransaction;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      DB.RollbackTransaction;
      Result := 0;
    end;
  end;
end;

function TQuestionRepository.LogAIGeneration(const APromptTopic: string;
  ATargetLevel, AQuestionsAdded: Integer): Boolean;
var
  Q: TSQLQuery;
  ManageTrans: Boolean;
begin
  Result := False;
  if not DB.IsConnected then
    Exit;

  Q := DB.CreateQuery;
  ManageTrans := not DB.InTransaction;
  try
    if ManageTrans then
      DB.BeginTransaction;
    try
      Q.SQL.Text :=
        'INSERT INTO ai_generation_logs (prompt_topic, target_level, questions_added) ' +
        'VALUES (:topic, :lvl, :cnt);';
      Q.ParamByName('topic').AsString := Trim(APromptTopic);
      Q.ParamByName('lvl').AsInteger := ATargetLevel;
      Q.ParamByName('cnt').AsInteger := AQuestionsAdded;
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
  FreeAndNil(GQuestionRepo);

end.
