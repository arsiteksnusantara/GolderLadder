unit uGeminiService;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  fphttpclient,
  opensslsockets,
  fpjson,
  jsonparser,
  uGameTypes,
  uSecurity;

type
  { TGeminiService
    Asynchronous REST client for Google Gemini API using background TThreads.
    Enforces strict JSON schema responses for Bilingual Question Generation,
    Instant 10-Level Custom Topic Packs, and Engine-Controlled Phone a Friend
    with seamless offline fallback. }
  TGeminiService = class
  private
    FApiKey: string;
    FModel: string;
    FEndpoint: string;
    FTimeoutMs: Integer;
    FEnableOfflineFallback: Boolean;
    FIsOnline: Boolean;
    FLastError: string;
    function BuildRequestURL(const AEndpoint, AModel, AApiKey: string): string;
  public
    constructor Create;
    destructor Destroy; override;

    // Applies API credentials, model, endpoint, and timeout from TAppConfig
    procedure ApplyConfig(const AConfig: TAppConfig);
    function IsConfigured: Boolean; inline;

    // Lightweight synchronous API connectivity test (for Settings Form)
    function TestConnection(out AStatusMessage: string;
      const AOverrideKey: string = ''; const AOverrideModel: string = ''): Boolean;

    // Async Phone a Friend request (runs on background thread, syncs result to UI thread)
    procedure RequestPhoneAFriendAsync(const AQuestion: TQuestionRecord;
      const ALifelineState: TLifelineState; ADirective: TPhoneDirective;
      const ALangCode: string; AOnComplete: TOnPhoneAIResult);

    // Async Batch Bilingual Question Generator for a specific level (Editor Staging)
    procedure GenerateQuestionsAsync(const ATopic, ACategory: string;
      ATargetLevel, ACount: Integer; AOnComplete: TOnQuestionsAIResult);

    // Async Instant Custom Topic Pack (generates 10 leveled questions: Level 1..10)
    procedure GenerateCustomTopicPackAsync(const ATopic: string;
      AOnComplete: TOnQuestionsAIResult);

    // Deterministic offline fallback generator matching Gemini JSON contract
    class function BuildOfflinePhoneFallback(const AQuestion: TQuestionRecord;
      const ALifelineState: TLifelineState; ADirective: TPhoneDirective;
      const ALangCode: string): TPhoneFriendResult;

    property ApiKey: string read FApiKey write FApiKey;
    property Model: string read FModel write FModel;
    property Endpoint: string read FEndpoint write FEndpoint;
    property TimeoutMs: Integer read FTimeoutMs write FTimeoutMs;
    property EnableOfflineFallback: Boolean read FEnableOfflineFallback write FEnableOfflineFallback;
    property IsOnline: Boolean read FIsOnline;
    property LastError: string read FLastError;
  end;

// Global lazy-initialized singleton accessor
function Gemini: TGeminiService;

implementation

const
  DEFAULT_GEMINI_MODEL    = 'gemini-2.5-flash';
  DEFAULT_GEMINI_ENDPOINT = 'https://generativelanguage.googleapis.com/v1beta/models/';
  DEFAULT_TIMEOUT_MS      = 10000;

var
  GGeminiService: TGeminiService = nil;

function Gemini: TGeminiService;
begin
  if GGeminiService = nil then
    GGeminiService := TGeminiService.Create;
  Result := GGeminiService;
end;

{ Shared Internal Helpers }

function StripMarkdownFences(const AText: string): string;
var
  S: string;
  FirstNL, LastFence: Integer;
begin
  S := Trim(AText);
  if Copy(S, 1, 3) = '```' then
  begin
    FirstNL := Pos(#10, S);
    if FirstNL > 0 then
      S := Copy(S, FirstNL + 1, MaxInt);
    LastFence := LastDelimiter('`', S);
    if (LastFence >= 3) and (Copy(S, LastFence - 2, 3) = '```') then
      S := Copy(S, 1, LastFence - 3);
  end;
  Result := Trim(S);
end;

function PickTargetOptionForDirective(const AQuestion: TQuestionRecord;
  const ALifelineState: TLifelineState; ADirective: TPhoneDirective): TValidAnswerOption;
var
  Opt: TValidAnswerOption;
  WrongPool: array[0..3] of TValidAnswerOption;
  WrongCnt: Integer;
begin
  if ADirective <> pdPlausibleWrong then
  begin
    Result := AQuestion.CorrectOption;
    Exit;
  end;

  // Gather active (non-eliminated) wrong options after potential 50:50 lifeline
  WrongCnt := 0;
  for Opt := aoA to aoD do
    if (Opt <> AQuestion.CorrectOption) and (not ALifelineState.Eliminated[Opt]) then
    begin
      WrongPool[WrongCnt] := Opt;
      Inc(WrongCnt);
    end;

  if WrongCnt > 0 then
    Result := WrongPool[Random(WrongCnt)]
  else
    Result := AQuestion.CorrectOption;
end;

procedure GetConfidenceRangeForDirective(ADirective: TPhoneDirective;
  out AMinPct, AMaxPct: Integer);
begin
  // Anti-metagaming overlapping ranges per blueprint section 7.B
  case ADirective of
    pdConfidentCorrect:
      begin
        AMinPct := 84;
        AMaxPct := 96;
      end;
    pdHesitantCorrect:
      begin
        AMinPct := 58;
        AMaxPct := 76;
      end;
    pdPlausibleWrong:
      begin
        AMinPct := 45;
        AMaxPct := 68;
      end;
  else
    begin
      AMinPct := 60;
      AMaxPct := 75;
    end;
  end;
end;

function ExecuteGeminiPost(const AUrl, APayload: string; ATimeoutMs: Integer;
  out ARawModelText, AErrorMsg: string): Boolean;
var
  Client: TFPHTTPClient;
  ReqStream, RespStream: TStringStream;
  RespText: string;
  RootData: TJSONData;
  RootObj, CandObj, ContentObj, PartObj, ErrObj: TJSONObject;
  CandsArr, PartsArr: TJSONArray;
begin
  Result := False;
  ARawModelText := '';
  AErrorMsg := '';

  Client := TFPHTTPClient.Create(nil);
  ReqStream := TStringStream.Create(APayload);
  RespStream := TStringStream.Create('');
  RootData := nil;
  try
    try
      Client.AllowRedirect := True;
      Client.ConnectTimeout := ATimeoutMs;
      Client.IOTimeout := ATimeoutMs;
      Client.AddHeader('Content-Type', 'application/json; charset=utf-8');
      Client.AddHeader('Accept', 'application/json');
      Client.RequestBody := ReqStream;

      Client.Post(AUrl, RespStream);
      RespText := RespStream.DataString;

      if (Client.ResponseStatusCode < 200) or (Client.ResponseStatusCode >= 300) then
      begin
        AErrorMsg := Format('HTTP %d: %s', [Client.ResponseStatusCode, Client.ResponseStatusText]);
        try
          RootData := GetJSON(RespText, True);
          if (RootData is TJSONObject) then
          begin
            ErrObj := TJSONObject(RootData).Find('error') as TJSONObject;
            if ErrObj <> nil then
              AErrorMsg := Format('HTTP %d: %s',
                [Client.ResponseStatusCode, ErrObj.Get('message', Client.ResponseStatusText)]);
          end;
        except
          // Keep default HTTP status error
        end;
        Exit;
      end;

      RootData := GetJSON(RespText, True);
      if not (RootData is TJSONObject) then
      begin
        AErrorMsg := 'Invalid JSON envelope returned by Gemini API.';
        Exit;
      end;

      RootObj := TJSONObject(RootData);
      CandsArr := RootObj.Find('candidates') as TJSONArray;
      if (CandsArr = nil) or (CandsArr.Count = 0) then
      begin
        AErrorMsg := 'Gemini API returned no candidates.';
        Exit;
      end;

      CandObj := CandsArr.Items[0] as TJSONObject;
      ContentObj := CandObj.Find('content') as TJSONObject;
      if ContentObj = nil then
      begin
        AErrorMsg := 'Gemini response missing content object.';
        Exit;
      end;

      PartsArr := ContentObj.Find('parts') as TJSONArray;
      if (PartsArr = nil) or (PartsArr.Count = 0) then
      begin
        AErrorMsg := 'Gemini response missing parts array.';
        Exit;
      end;

      PartObj := PartsArr.Items[0] as TJSONObject;
      ARawModelText := StripMarkdownFences(PartObj.Get('text', ''));
      if ARawModelText = '' then
      begin
        AErrorMsg := 'Gemini returned empty text payload.';
        Exit;
      end;

      Result := True;
    except
      on E: Exception do
      begin
        AErrorMsg := E.Message;
        Result := False;
      end;
    end;
  finally
    RootData.Free;
    RespStream.Free;
    ReqStream.Free;
    Client.Free;
  end;
end;

function BuildPhoneRequestPayload(const AQuestion: TQuestionRecord;
  const ALifelineState: TLifelineState; ADirective: TPhoneDirective;
  const ALangCode: string; ATargetOpt: TValidAnswerOption): string;
var
  RootObj, SysObj, SysPartObj, ContentObj, UserPartObj, GenCfgObj,
    SchemaObj, PropsObj, LinesObj, ItemsObj, MoodObj, OptObj: TJSONObject;
  SysParts, ContentsArr, UserParts, ReqArr, MoodEnum, OptEnum: TJSONArray;
  Trans: TQuestionTranslation;
  Opt: TValidAnswerOption;
  ActiveOptsStr, LangLabel, PromptText: string;
  MinPct, MaxPct: Integer;
begin
  Trans := GetQuestionTranslation(AQuestion, ALangCode);
  GetConfidenceRangeForDirective(ADirective, MinPct, MaxPct);

  ActiveOptsStr := '';
  for Opt := aoA to aoD do
    if not ALifelineState.Eliminated[Opt] then
      ActiveOptsStr := ActiveOptsStr + Format('%s: %s; ',
        [AnswerOptionToChar(Opt), Trans.Options[Opt]]);

  if SameText(ALangCode, 'id') then
    LangLabel := 'Indonesian (natural, conversational)'
  else
    LangLabel := 'English (natural, conversational)';

  PromptText :=
    Format('Question (Level %d, Category: %s): "%s"' + LineEnding,
      [AQuestion.Level, AQuestion.Category, Trans.QuestionText]) +
    'Active Options: ' + ActiveOptsStr + LineEnding +
    Format('Directive: %s' + LineEnding, [PhoneDirectiveToStr(ADirective)]) +
    Format('Mandatory Suggested Option: %s' + LineEnding, [AnswerOptionToChar(ATargetOpt)]) +
    Format('Mandatory Confidence Range: %d to %d percent.' + LineEnding, [MinPct, MaxPct]) +
    'Language: ' + LangLabel + LineEnding +
    'Produce 2 to 3 concise spoken dialogue lines (max 220 chars total) as a helpful friend on a live quiz show phone call. ' +
    'Never mention eliminated options or internal directives. Suggest ONLY the Mandatory Suggested Option.';

  RootObj := TJSONObject.Create;
  try
    // System instruction
    SysObj := TJSONObject.Create;
    SysParts := TJSONArray.Create;
    SysPartObj := TJSONObject.Create;
    SysPartObj.Add('text',
      'You are roleplaying a contestant''s friend in the "Phone a Friend" lifeline of a trivia game show. ' +
      'Strictly follow the behavior directive, suggested option, and confidence bounds, returning valid JSON only.');
    SysParts.Add(SysPartObj);
    SysObj.Add('parts', SysParts);
    RootObj.Add('systemInstruction', SysObj);

    // User content
    ContentsArr := TJSONArray.Create;
    ContentObj := TJSONObject.Create;
    ContentObj.Add('role', 'user');
    UserParts := TJSONArray.Create;
    UserPartObj := TJSONObject.Create;
    UserPartObj.Add('text', PromptText);
    UserParts.Add(UserPartObj);
    ContentObj.Add('parts', UserParts);
    ContentsArr.Add(ContentObj);
    RootObj.Add('contents', ContentsArr);

    // Strict JSON schema generationConfig (temperature = 0.80)
    GenCfgObj := TJSONObject.Create;
    GenCfgObj.Add('temperature', 0.80);
    GenCfgObj.Add('responseMimeType', 'application/json');

    SchemaObj := TJSONObject.Create;
    SchemaObj.Add('type', 'OBJECT');

    PropsObj := TJSONObject.Create;
    PropsObj.Add('friend_name', TJSONObject.Create(['type', 'STRING']));

    MoodObj := TJSONObject.Create;
    MoodObj.Add('type', 'STRING');
    MoodEnum := TJSONArray.Create(['CONFIDENT', 'HESITANT', 'GUESSING']);
    MoodObj.Add('enum', MoodEnum);
    PropsObj.Add('mood_tone', MoodObj);

    LinesObj := TJSONObject.Create;
    LinesObj.Add('type', 'ARRAY');
    ItemsObj := TJSONObject.Create(['type', 'STRING']);
    LinesObj.Add('items', ItemsObj);
    PropsObj.Add('dialogue_lines', LinesObj);

    OptObj := TJSONObject.Create;
    OptObj.Add('type', 'STRING');
    OptEnum := TJSONArray.Create(['A', 'B', 'C', 'D']);
    OptObj.Add('enum', OptEnum);
    PropsObj.Add('suggested_option', OptObj);

    PropsObj.Add('confidence_percent', TJSONObject.Create(['type', 'INTEGER']));
    SchemaObj.Add('properties', PropsObj);

    ReqArr := TJSONArray.Create([
      'friend_name', 'mood_tone', 'dialogue_lines', 'suggested_option', 'confidence_percent'
    ]);
    SchemaObj.Add('required', ReqArr);

    GenCfgObj.Add('responseSchema', SchemaObj);
    RootObj.Add('generationConfig', GenCfgObj);

    Result := RootObj.AsJSON;
  finally
    RootObj.Free;
  end;
end;

function BuildSingleLangSchemaObj: TJSONObject;
var
  Props: TJSONObject;
  Req: TJSONArray;
begin
  Result := TJSONObject.Create;
  Result.Add('type', 'OBJECT');

  Props := TJSONObject.Create;
  Props.Add('question_text', TJSONObject.Create(['type', 'STRING']));
  Props.Add('option_a', TJSONObject.Create(['type', 'STRING']));
  Props.Add('option_b', TJSONObject.Create(['type', 'STRING']));
  Props.Add('option_c', TJSONObject.Create(['type', 'STRING']));
  Props.Add('option_d', TJSONObject.Create(['type', 'STRING']));
  Props.Add('explanation', TJSONObject.Create(['type', 'STRING']));
  Result.Add('properties', Props);

  Req := TJSONArray.Create([
    'question_text', 'option_a', 'option_b', 'option_c', 'option_d', 'explanation'
  ]);
  Result.Add('required', Req);
end;

function BuildQuestionsRequestPayload(const ATopic, ACategory: string;
  ATargetLevel, ACount: Integer; AIsCustom10Pack: Boolean): string;
var
  RootObj, SysObj, SysPartObj, ContentObj, UserPartObj, GenCfgObj,
    SchemaObj, RootProps, MetaObj, MetaProps, QArrSchema, QItemSchema,
    QProps, OptObj, TransSchema, TransProps: TJSONObject;
  SysParts, ContentsArr, UserParts, OptEnum: TJSONArray;
  PromptText, CleanTopic, CleanCat: string;
begin
  CleanTopic := Trim(ATopic);
  if CleanTopic = '' then
    CleanTopic := 'General Knowledge';
  CleanCat := Trim(ACategory);
  if CleanCat = '' then
    CleanCat := 'General';

  if AIsCustom10Pack then
  begin
    PromptText :=
      Format('Generate exactly 10 bilingual trivia questions about "%s" calibrated progressively from Level 1 (easiest) to Level 10 (expert/hardest), one question per level (levels 1, 2, 3, 4, 5, 6, 7, 8, 9, 10).' + LineEnding,
        [CleanTopic]) +
      Format('Category tag: "%s".' + LineEnding, [CleanCat]);
  end
  else
  begin
    PromptText :=
      Format('Generate exactly %d distinct bilingual trivia questions about "%s" calibrated strictly for Difficulty Level %d (on a 1-10 Who Wants to Be a Millionaire scale).' + LineEnding,
        [ACount, CleanTopic, ATargetLevel]) +
      Format('Category tag: "%s".' + LineEnding, [CleanCat]);
  end;

  PromptText := PromptText +
    'Strict Constraints:' + LineEnding +
    '1. Provide parallel Indonesian ("id") and English ("en") translations with the EXACT same correct_option letter (A, B, C, or D).' + LineEnding +
    '2. Keep question_text <= 200 chars, each option <= 55 chars, and explanation <= 230 chars.' + LineEnding +
    '3. All 4 options must be distinct, plausible, and unambiguous with one objectively verified correct answer.' + LineEnding +
    '4. Vary correct_option evenly across A, B, C, and D.';

  RootObj := TJSONObject.Create;
  try
    // System instruction
    SysObj := TJSONObject.Create;
    SysParts := TJSONArray.Create;
    SysPartObj := TJSONObject.Create;
    SysPartObj.Add('text',
      'You are an expert quiz writer for "Who Wants to Be a Millionaire". ' +
      'Output factually verified, well-calibrated bilingual (Indonesian & English) trivia questions strictly following the JSON schema.');
    SysParts.Add(SysPartObj);
    SysObj.Add('parts', SysParts);
    RootObj.Add('systemInstruction', SysObj);

    // User prompt
    ContentsArr := TJSONArray.Create;
    ContentObj := TJSONObject.Create;
    ContentObj.Add('role', 'user');
    UserParts := TJSONArray.Create;
    UserPartObj := TJSONObject.Create;
    UserPartObj.Add('text', PromptText);
    UserParts.Add(UserPartObj);
    ContentObj.Add('parts', UserParts);
    ContentsArr.Add(ContentObj);
    RootObj.Add('contents', ContentsArr);

    // Strict JSON schema generationConfig (temperature = 0.65)
    GenCfgObj := TJSONObject.Create;
    GenCfgObj.Add('temperature', 0.65);
    GenCfgObj.Add('responseMimeType', 'application/json');

    SchemaObj := TJSONObject.Create;
    SchemaObj.Add('type', 'OBJECT');

    RootProps := TJSONObject.Create;

    // metadata object
    MetaObj := TJSONObject.Create;
    MetaObj.Add('type', 'OBJECT');
    MetaProps := TJSONObject.Create;
    MetaProps.Add('target_level', TJSONObject.Create(['type', 'INTEGER']));
    MetaProps.Add('category', TJSONObject.Create(['type', 'STRING']));
    MetaProps.Add('generated_count', TJSONObject.Create(['type', 'INTEGER']));
    MetaObj.Add('properties', MetaProps);
    MetaObj.Add('required', TJSONArray.Create(['target_level', 'category', 'generated_count']));
    RootProps.Add('metadata', MetaObj);

    // questions array
    QArrSchema := TJSONObject.Create;
    QArrSchema.Add('type', 'ARRAY');

    QItemSchema := TJSONObject.Create;
    QItemSchema.Add('type', 'OBJECT');

    QProps := TJSONObject.Create;
    QProps.Add('level', TJSONObject.Create(['type', 'INTEGER']));
    QProps.Add('category', TJSONObject.Create(['type', 'STRING']));

    OptObj := TJSONObject.Create;
    OptObj.Add('type', 'STRING');
    OptEnum := TJSONArray.Create(['A', 'B', 'C', 'D']);
    OptObj.Add('enum', OptEnum);
    QProps.Add('correct_option', OptObj);

    TransSchema := TJSONObject.Create;
    TransSchema.Add('type', 'OBJECT');
    TransProps := TJSONObject.Create;
    TransProps.Add('id', BuildSingleLangSchemaObj);
    TransProps.Add('en', BuildSingleLangSchemaObj);
    TransSchema.Add('properties', TransProps);
    TransSchema.Add('required', TJSONArray.Create(['id', 'en']));
    QProps.Add('translations', TransSchema);

    QItemSchema.Add('properties', QProps);
    QItemSchema.Add('required', TJSONArray.Create(['level', 'category', 'correct_option', 'translations']));

    QArrSchema.Add('items', QItemSchema);
    RootProps.Add('questions', QArrSchema);

    SchemaObj.Add('properties', RootProps);
    SchemaObj.Add('required', TJSONArray.Create(['metadata', 'questions']));

    GenCfgObj.Add('responseSchema', SchemaObj);
    RootObj.Add('generationConfig', GenCfgObj);

    Result := RootObj.AsJSON;
  finally
    RootObj.Free;
  end;
end;

function ParsePhoneResponseJSON(const AJsonText: string;
  const ALifelineState: TLifelineState; ADirective: TPhoneDirective;
  ATargetOpt: TValidAnswerOption; out AResult: TPhoneFriendResult;
  out AErrorMsg: string): Boolean;
var
  RootData: TJSONData;
  RootObj: TJSONObject;
  LinesArr: TJSONArray;
  I, MinPct, MaxPct: Integer;
  OptStr, FullText: string;
  ParsedOpt: TAnswerOption;
begin
  Result := False;
  AErrorMsg := '';
  AResult := Default(TPhoneFriendResult);
  RootData := nil;

  try
    RootData := GetJSON(AJsonText, True);
    if not (RootData is TJSONObject) then
    begin
      AErrorMsg := 'Phone AI response is not a JSON object.';
      Exit;
    end;

    RootObj := TJSONObject(RootData);
    AResult.Active := True;
    AResult.IsLoading := False;
    AResult.IsOfflineFallback := False;
    AResult.Directive := ADirective;
    AResult.FriendName := Trim(RootObj.Get('friend_name', 'Alex'));
    if AResult.FriendName = '' then
      AResult.FriendName := 'Alex';

    AResult.MoodTone := UpperCase(Trim(RootObj.Get('mood_tone', 'HESITANT')));

    OptStr := UpperCase(Trim(RootObj.Get('suggested_option', '')));
    if OptStr <> '' then
      ParsedOpt := CharToAnswerOption(OptStr[1])
    else
      ParsedOpt := aoNone;

    // Guard against hallucinated eliminated options
    if (ParsedOpt = aoNone) or ALifelineState.Eliminated[TValidAnswerOption(ParsedOpt)] then
      ParsedOpt := ATargetOpt;
    AResult.SuggestedOption := ParsedOpt;

    GetConfidenceRangeForDirective(ADirective, MinPct, MaxPct);
    AResult.ConfidencePercent := RootObj.Get('confidence_percent', (MinPct + MaxPct) div 2);
    if AResult.ConfidencePercent < MinPct then
      AResult.ConfidencePercent := MinPct
    else if AResult.ConfidencePercent > MaxPct then
      AResult.ConfidencePercent := MaxPct;

    LinesArr := RootObj.Find('dialogue_lines') as TJSONArray;
    FullText := '';
    if (LinesArr <> nil) and (LinesArr.Count > 0) then
    begin
      SetLength(AResult.DialogueLines, LinesArr.Count);
      for I := 0 to LinesArr.Count - 1 do
      begin
        AResult.DialogueLines[I] := Trim(LinesArr.Strings[I]);
        if AResult.DialogueLines[I] <> '' then
        begin
          if FullText <> '' then
            FullText := FullText + ' ';
          FullText := FullText + AResult.DialogueLines[I];
        end;
      end;
    end;

    if FullText = '' then
    begin
      AErrorMsg := 'Phone AI response contained empty dialogue.';
      Exit;
    end;

    AResult.FullDialogue := FullText;
    Result := True;
  except
    on E: Exception do
    begin
      AErrorMsg := E.Message;
      Result := False;
    end;
  end;

  RootData.Free;
end;

function ParseQuestionsResponseJSON(const AJsonText, ADefaultCategory: string;
  ADefaultLevel: Integer; AIsCustom10Pack: Boolean;
  out AQuestions: TQuestionArray; out AErrorMsg: string): Boolean;
var
  RootData: TJSONData;
  RootObj, QObj, TransMap, LangObj: TJSONObject;
  QArr: TJSONArray;
  I, Cnt, Lvl: Integer;
  Rec: TQuestionRecord;
  CorrStr: string;
begin
  Result := False;
  AQuestions := nil;
  AErrorMsg := '';
  RootData := nil;

  try
    RootData := GetJSON(AJsonText, True);
    if not (RootData is TJSONObject) then
    begin
      AErrorMsg := 'Question Generator response is not a JSON object.';
      Exit;
    end;

    RootObj := TJSONObject(RootData);
    QArr := RootObj.Find('questions') as TJSONArray;
    if (QArr = nil) or (QArr.Count = 0) then
    begin
      AErrorMsg := 'Gemini returned zero questions.';
      Exit;
    end;

    SetLength(AQuestions, QArr.Count);
    Cnt := 0;

    for I := 0 to QArr.Count - 1 do
    begin
      if not (QArr.Items[I] is TJSONObject) then
        Continue;

      QObj := TJSONObject(QArr.Items[I]);
      ClearQuestionRecord(Rec);
      Rec.UUID := GenerateUUIDv4;
      Rec.Source := qsGeminiAI;
      Rec.IsActive := True;

      if AIsCustom10Pack then
        Lvl := QObj.Get('level', I + 1)
      else
        Lvl := QObj.Get('level', ADefaultLevel);

      if Lvl < MIN_LEVEL then Lvl := MIN_LEVEL;
      if Lvl > MAX_LEVELS then Lvl := MAX_LEVELS;
      Rec.Level := Lvl;

      Rec.Category := Trim(QObj.Get('category', ADefaultCategory));
      if Rec.Category = '' then
        Rec.Category := 'General';

      CorrStr := UpperCase(Trim(QObj.Get('correct_option', 'A')));
      if (CorrStr <> '') and (CorrStr[1] in ['A'..'D']) then
        Rec.CorrectOption := CharToAnswerOption(CorrStr[1])
      else
        Rec.CorrectOption := aoA;

      TransMap := QObj.Find('translations') as TJSONObject;
      if TransMap <> nil then
      begin
        LangObj := TransMap.Find('id') as TJSONObject;
        if LangObj <> nil then
        begin
          Rec.TransID.LangCode := 'id';
          Rec.TransID.QuestionText := Copy(Trim(LangObj.Get('question_text', '')), 1, MAX_QUESTION_LEN);
          Rec.TransID.Options[aoA] := Copy(Trim(LangObj.Get('option_a', '')), 1, MAX_OPTION_LEN);
          Rec.TransID.Options[aoB] := Copy(Trim(LangObj.Get('option_b', '')), 1, MAX_OPTION_LEN);
          Rec.TransID.Options[aoC] := Copy(Trim(LangObj.Get('option_c', '')), 1, MAX_OPTION_LEN);
          Rec.TransID.Options[aoD] := Copy(Trim(LangObj.Get('option_d', '')), 1, MAX_OPTION_LEN);
          Rec.TransID.Explanation := Copy(Trim(LangObj.Get('explanation', '')), 1, MAX_EXPLANATION_LEN);
        end;

        LangObj := TransMap.Find('en') as TJSONObject;
        if LangObj <> nil then
        begin
          Rec.TransEN.LangCode := 'en';
          Rec.TransEN.QuestionText := Copy(Trim(LangObj.Get('question_text', '')), 1, MAX_QUESTION_LEN);
          Rec.TransEN.Options[aoA] := Copy(Trim(LangObj.Get('option_a', '')), 1, MAX_OPTION_LEN);
          Rec.TransEN.Options[aoB] := Copy(Trim(LangObj.Get('option_b', '')), 1, MAX_OPTION_LEN);
          Rec.TransEN.Options[aoC] := Copy(Trim(LangObj.Get('option_c', '')), 1, MAX_OPTION_LEN);
          Rec.TransEN.Options[aoD] := Copy(Trim(LangObj.Get('option_d', '')), 1, MAX_OPTION_LEN);
          Rec.TransEN.Explanation := Copy(Trim(LangObj.Get('explanation', '')), 1, MAX_EXPLANATION_LEN);
        end;
      end;

      if HasValidTranslation(Rec.TransID) or HasValidTranslation(Rec.TransEN) then
      begin
        AQuestions[Cnt] := Rec;
        Inc(Cnt);
      end;
    end;

    SetLength(AQuestions, Cnt);
    Result := Cnt > 0;
    if not Result then
      AErrorMsg := 'No valid questions could be parsed from Gemini output.';
  except
    on E: Exception do
    begin
      AErrorMsg := E.Message;
      AQuestions := nil;
      Result := False;
    end;
  end;

  RootData.Free;
end;

{ Background Worker Thread: Phone a Friend }

type
  TGeminiPhoneThread = class(TThread)
  private
    FUrl: string;
    FHasApiKey: Boolean;
    FTimeoutMs: Integer;
    FEnableFallback: Boolean;
    FQuestion: TQuestionRecord;
    FLifelineState: TLifelineState;
    FDirective: TPhoneDirective;
    FLangCode: string;
    FCallback: TOnPhoneAIResult;
    FResult: TPhoneFriendResult;
    FErrorMsg: string;
    FOnlineSuccess: Boolean;
    procedure NotifyMainThread;
  protected
    procedure Execute; override;
  public
    constructor Create(const AUrl: string; AHasApiKey: Boolean; ATimeoutMs: Integer;
      AEnableFallback: Boolean; const AQuestion: TQuestionRecord;
      const ALifelineState: TLifelineState; ADirective: TPhoneDirective;
      const ALangCode: string; ACallback: TOnPhoneAIResult);
  end;

constructor TGeminiPhoneThread.Create(const AUrl: string; AHasApiKey: Boolean;
  ATimeoutMs: Integer; AEnableFallback: Boolean; const AQuestion: TQuestionRecord;
  const ALifelineState: TLifelineState; ADirective: TPhoneDirective;
  const ALangCode: string; ACallback: TOnPhoneAIResult);
begin
  inherited Create(True);
  FreeOnTerminate := True;
  FUrl := AUrl;
  FHasApiKey := AHasApiKey;
  FTimeoutMs := ATimeoutMs;
  FEnableFallback := AEnableFallback;
  FQuestion := AQuestion;
  FLifelineState := ALifelineState;
  FDirective := ADirective;
  FLangCode := ALangCode;
  FCallback := ACallback;
  FResult := Default(TPhoneFriendResult);
  FErrorMsg := '';
  FOnlineSuccess := False;
end;

procedure TGeminiPhoneThread.Execute;
var
  TargetOpt: TValidAnswerOption;
  Payload, RawText, Err: string;
begin
  TargetOpt := PickTargetOptionForDirective(FQuestion, FLifelineState, FDirective);

  if FHasApiKey then
  begin
    Payload := BuildPhoneRequestPayload(FQuestion, FLifelineState, FDirective, FLangCode, TargetOpt);
    if ExecuteGeminiPost(FUrl, Payload, FTimeoutMs, RawText, Err) then
    begin
      if ParsePhoneResponseJSON(RawText, FLifelineState, FDirective, TargetOpt, FResult, Err) then
      begin
        FOnlineSuccess := True;
        FErrorMsg := '';
      end
      else
        FErrorMsg := Err;
    end
    else
      FErrorMsg := Err;
  end
  else
    FErrorMsg := 'Gemini API key is not configured.';

  // Automatically degrade to offline fallback when network/API fails
  if (not FOnlineSuccess) and FEnableFallback then
  begin
    if not FHasApiKey then
      Sleep(550); // Natural brief call-connecting pause
    FResult := TGeminiService.BuildOfflinePhoneFallback(
      FQuestion, FLifelineState, FDirective, FLangCode
    );
  end;

  Synchronize(@NotifyMainThread);
end;

procedure TGeminiPhoneThread.NotifyMainThread;
begin
  if GGeminiService <> nil then
  begin
    GGeminiService.FIsOnline := FOnlineSuccess;
    GGeminiService.FLastError := FErrorMsg;
  end;

  if Assigned(FCallback) then
    FCallback(FResult, FErrorMsg);
end;

{ Background Worker Thread: Question Generator / Custom 10-Level Pack }

type
  TGeminiQuestionsThread = class(TThread)
  private
    FUrl: string;
    FHasApiKey: Boolean;
    FTimeoutMs: Integer;
    FTopic: string;
    FCategory: string;
    FTargetLevel: Integer;
    FCount: Integer;
    FIsCustom10Pack: Boolean;
    FCallback: TOnQuestionsAIResult;
    FQuestions: TQuestionArray;
    FErrorMsg: string;
    FOnlineSuccess: Boolean;
    procedure NotifyMainThread;
  protected
    procedure Execute; override;
  public
    constructor Create(const AUrl: string; AHasApiKey: Boolean; ATimeoutMs: Integer;
      const ATopic, ACategory: string; ATargetLevel, ACount: Integer;
      AIsCustom10Pack: Boolean; ACallback: TOnQuestionsAIResult);
  end;

constructor TGeminiQuestionsThread.Create(const AUrl: string; AHasApiKey: Boolean;
  ATimeoutMs: Integer; const ATopic, ACategory: string;
  ATargetLevel, ACount: Integer; AIsCustom10Pack: Boolean;
  ACallback: TOnQuestionsAIResult);
begin
  inherited Create(True);
  FreeOnTerminate := True;
  FUrl := AUrl;
  FHasApiKey := AHasApiKey;
  FTimeoutMs := ATimeoutMs;
  FTopic := ATopic;
  FCategory := ACategory;
  FTargetLevel := ATargetLevel;
  FCount := ACount;
  FIsCustom10Pack := AIsCustom10Pack;
  FCallback := ACallback;
  FQuestions := nil;
  FErrorMsg := '';
  FOnlineSuccess := False;
end;

procedure TGeminiQuestionsThread.Execute;
var
  Payload, RawText, Err: string;
  EffectiveTimeout: Integer;
begin
  if not FHasApiKey then
  begin
    FErrorMsg := 'Gemini API key is not configured. Open Settings to add your key.';
    Synchronize(@NotifyMainThread);
    Exit;
  end;

  // Batch generation requires slightly longer read window than short phone calls
  EffectiveTimeout := FTimeoutMs;
  if EffectiveTimeout < 20000 then
    EffectiveTimeout := 25000;

  Payload := BuildQuestionsRequestPayload(
    FTopic, FCategory, FTargetLevel, FCount, FIsCustom10Pack
  );

  if ExecuteGeminiPost(FUrl, Payload, EffectiveTimeout, RawText, Err) then
  begin
    if ParseQuestionsResponseJSON(RawText, FCategory, FTargetLevel, FIsCustom10Pack, FQuestions, Err) then
    begin
      FOnlineSuccess := True;
      FErrorMsg := '';
    end
    else
      FErrorMsg := Err;
  end
  else
    FErrorMsg := Err;

  Synchronize(@NotifyMainThread);
end;

procedure TGeminiQuestionsThread.NotifyMainThread;
begin
  if GGeminiService <> nil then
  begin
    GGeminiService.FIsOnline := FOnlineSuccess;
    GGeminiService.FLastError := FErrorMsg;
  end;

  if Assigned(FCallback) then
    FCallback(FQuestions, FErrorMsg);
end;

{ TGeminiService }

constructor TGeminiService.Create;
begin
  inherited Create;
  FApiKey := '';
  FModel := DEFAULT_GEMINI_MODEL;
  FEndpoint := DEFAULT_GEMINI_ENDPOINT;
  FTimeoutMs := DEFAULT_TIMEOUT_MS;
  FEnableOfflineFallback := True;
  FIsOnline := False;
  FLastError := '';
end;

destructor TGeminiService.Destroy;
begin
  inherited Destroy;
end;

procedure TGeminiService.ApplyConfig(const AConfig: TAppConfig);
begin
  FApiKey := Trim(AConfig.DecryptedApiKey);
  if Trim(AConfig.AIModel) <> '' then
    FModel := Trim(AConfig.AIModel)
  else
    FModel := DEFAULT_GEMINI_MODEL;

  if Trim(AConfig.AIEndpoint) <> '' then
    FEndpoint := Trim(AConfig.AIEndpoint)
  else
    FEndpoint := DEFAULT_GEMINI_ENDPOINT;

  if AConfig.AITimeoutMs > 1000 then
    FTimeoutMs := AConfig.AITimeoutMs
  else
    FTimeoutMs := DEFAULT_TIMEOUT_MS;

  FEnableOfflineFallback := AConfig.EnableOfflineFallback;
  FIsOnline := (FApiKey <> '');
end;

function TGeminiService.IsConfigured: Boolean;
begin
  Result := Trim(FApiKey) <> '';
end;

function TGeminiService.BuildRequestURL(const AEndpoint, AModel, AApiKey: string): string;
var
  BaseUrl, CleanModel: string;
begin
  BaseUrl := Trim(AEndpoint);
  if BaseUrl = '' then
    BaseUrl := DEFAULT_GEMINI_ENDPOINT;
  if BaseUrl[Length(BaseUrl)] <> '/' then
    BaseUrl := BaseUrl + '/';

  CleanModel := Trim(AModel);
  if CleanModel = '' then
    CleanModel := DEFAULT_GEMINI_MODEL;

  Result := BaseUrl + CleanModel + ':generateContent?key=' + Trim(AApiKey);
end;

function TGeminiService.TestConnection(out AStatusMessage: string;
  const AOverrideKey: string; const AOverrideModel: string): Boolean;
var
  TestKey, TestModel, Url, Payload, RawText, Err: string;
begin
  Result := False;
  AStatusMessage := '';

  TestKey := Trim(AOverrideKey);
  if TestKey = '' then
    TestKey := FApiKey;

  TestModel := Trim(AOverrideModel);
  if TestModel = '' then
    TestModel := FModel;

  if TestKey = '' then
  begin
    AStatusMessage := 'API key is empty.';
    FIsOnline := False;
    Exit;
  end;

  Url := BuildRequestURL(FEndpoint, TestModel, TestKey);
  Payload :=
    '{"contents":[{"role":"user","parts":[{"text":"Reply with {\"status\":\"ok\"}."}]}],' +
    '"generationConfig":{"temperature":0.1,"responseMimeType":"application/json"}}';

  if ExecuteGeminiPost(Url, Payload, 8000, RawText, Err) then
  begin
    FIsOnline := True;
    FLastError := '';
    AStatusMessage := Format('Connected successfully to %s.', [TestModel]);
    Result := True;
  end
  else
  begin
    FIsOnline := False;
    FLastError := Err;
    AStatusMessage := 'Connection failed: ' + Err;
    Result := False;
  end;
end;

procedure TGeminiService.RequestPhoneAFriendAsync(
  const AQuestion: TQuestionRecord; const ALifelineState: TLifelineState;
  ADirective: TPhoneDirective; const ALangCode: string;
  AOnComplete: TOnPhoneAIResult);
var
  Worker: TGeminiPhoneThread;
  Url: string;
begin
  Url := BuildRequestURL(FEndpoint, FModel, FApiKey);
  Worker := TGeminiPhoneThread.Create(
    Url, IsConfigured, FTimeoutMs, FEnableOfflineFallback,
    AQuestion, ALifelineState, ADirective, ALangCode, AOnComplete
  );
  Worker.Start;
end;

procedure TGeminiService.GenerateQuestionsAsync(const ATopic, ACategory: string;
  ATargetLevel, ACount: Integer; AOnComplete: TOnQuestionsAIResult);
var
  Worker: TGeminiQuestionsThread;
  Url: string;
begin
  if ATargetLevel < MIN_LEVEL then ATargetLevel := MIN_LEVEL;
  if ATargetLevel > MAX_LEVELS then ATargetLevel := MAX_LEVELS;
  if ACount < 1 then ACount := 1;
  if ACount > 10 then ACount := 10;

  Url := BuildRequestURL(FEndpoint, FModel, FApiKey);
  Worker := TGeminiQuestionsThread.Create(
    Url, IsConfigured, FTimeoutMs, ATopic, ACategory,
    ATargetLevel, ACount, False, AOnComplete
  );
  Worker.Start;
end;

procedure TGeminiService.GenerateCustomTopicPackAsync(const ATopic: string;
  AOnComplete: TOnQuestionsAIResult);
var
  Worker: TGeminiQuestionsThread;
  Url: string;
begin
  Url := BuildRequestURL(FEndpoint, FModel, FApiKey);
  Worker := TGeminiQuestionsThread.Create(
    Url, IsConfigured, FTimeoutMs, ATopic, ATopic,
    1, MAX_LEVELS, True, AOnComplete
  );
  Worker.Start;
end;

class function TGeminiService.BuildOfflinePhoneFallback(
  const AQuestion: TQuestionRecord; const ALifelineState: TLifelineState;
  ADirective: TPhoneDirective; const ALangCode: string): TPhoneFriendResult;
const
  NAMES_ID: array[0..3] of string = ('Budi', 'Siti', 'Raka', 'Dina');
  NAMES_EN: array[0..3] of string = ('Alex', 'Maya', 'Daniel', 'Claire');
var
  Trans: TQuestionTranslation;
  TargetOpt: TValidAnswerOption;
  OptChar, OptText: string;
  MinPct, MaxPct, Pct: Integer;
begin
  Result := Default(TPhoneFriendResult);
  Result.Active := True;
  Result.IsLoading := False;
  Result.IsOfflineFallback := True;
  Result.Directive := ADirective;

  Trans := GetQuestionTranslation(AQuestion, ALangCode);
  TargetOpt := PickTargetOptionForDirective(AQuestion, ALifelineState, ADirective);
  OptChar := AnswerOptionToChar(TargetOpt);
  OptText := Trans.Options[TargetOpt];

  GetConfidenceRangeForDirective(ADirective, MinPct, MaxPct);
  Pct := MinPct + Random(MaxPct - MinPct + 1);

  Result.SuggestedOption := TargetOpt;
  Result.ConfidencePercent := Pct;

  if SameText(ALangCode, 'id') then
  begin
    Result.FriendName := NAMES_ID[Random(Length(NAMES_ID))];
    SetLength(Result.DialogueLines, 3);
    case ADirective of
      pdConfidentCorrect:
        begin
          Result.MoodTone := 'CONFIDENT';
          Result.DialogueLines[0] := 'Oh, aku tahu persis soal yang ini!';
          Result.DialogueLines[1] := Format('Jawabannya sudah pasti %s, %s.', [OptChar, OptText]);
          Result.DialogueLines[2] := Format('Kunci saja %s, aku sekitar %d%% yakin!', [OptChar, Pct]);
        end;
      pdHesitantCorrect:
        begin
          Result.MoodTone := 'HESITANT';
          Result.DialogueLines[0] := 'Hmm, lumayan menantang nih, tunggu sebentar ya...';
          Result.DialogueLines[1] := Format('Seingatku yang paling cocok itu %s, %s.', [OptChar, OptText]);
          Result.DialogueLines[2] := Format('Aku cenderung pilih %s, keyakinanku sekitar %d%%.', [OptChar, Pct]);
        end;
      pdPlausibleWrong:
        begin
          Result.MoodTone := 'GUESSING';
          Result.DialogueLines[0] := 'Waduh, pertanyaan berat ini, aku agak ragu...';
          Result.DialogueLines[1] := Format('Kalau tidak salah ingat, mungkin jawabannya %s, %s.', [OptChar, OptText]);
          Result.DialogueLines[2] := Format('Maaf cuma bisa menebak %s sekitar %d%% yakin.', [OptChar, Pct]);
        end;
    end;
  end
  else
  begin
    Result.FriendName := NAMES_EN[Random(Length(NAMES_EN))];
    SetLength(Result.DialogueLines, 3);
    case ADirective of
      pdConfidentCorrect:
        begin
          Result.MoodTone := 'CONFIDENT';
          Result.DialogueLines[0] := 'Oh, I definitely know this one!';
          Result.DialogueLines[1] := Format('The right answer is %s, %s.', [OptChar, OptText]);
          Result.DialogueLines[2] := Format('Lock in %s—I am about %d%% sure!', [OptChar, Pct]);
        end;
      pdHesitantCorrect:
        begin
          Result.MoodTone := 'HESITANT';
          Result.DialogueLines[0] := 'Whoa, that is a tricky question—give me a second...';
          Result.DialogueLines[1] := Format('If memory serves right, it should be %s, %s.', [OptChar, OptText]);
          Result.DialogueLines[2] := Format('I am leaning toward %s, around %d%% confident.', [OptChar, Pct]);
        end;
      pdPlausibleWrong:
        begin
          Result.MoodTone := 'GUESSING';
          Result.DialogueLines[0] := 'Tough one! I am honestly caught between a couple of options...';
          Result.DialogueLines[1] := Format('My best guess right now would be %s, %s.', [OptChar, OptText]);
          Result.DialogueLines[2] := Format('Take it carefully—I am only about %d%% sure on %s.', [Pct, OptChar]);
        end;
    end;
  end;

  Result.FullDialogue :=
    Result.DialogueLines[0] + ' ' + Result.DialogueLines[1] + ' ' + Result.DialogueLines[2];
end;

finalization
  FreeAndNil(GGeminiService);

end.

