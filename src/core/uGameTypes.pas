unit uGameTypes;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  // Virtual rendering resolution for proportional scaling (16:9)
  VIRTUAL_WIDTH       = 1280;
  VIRTUAL_HEIGHT      = 720;

  // Game progression and bank quota constants
  MIN_LEVEL           = 1;
  MAX_LEVELS          = 10;
  QUESTIONS_PER_LEVEL = 10;
  MARATHON_TOTAL      = MAX_LEVELS * QUESTIONS_PER_LEVEL;

  // Safe haven milestones
  SAFE_HAVEN_LEVEL_1  = 3;
  SAFE_HAVEN_LEVEL_2  = 7;

  // Ideal text character limits for hexagonal UI boxes
  MAX_QUESTION_LEN    = 220;
  MAX_OPTION_LEN      = 60;
  MAX_EXPLANATION_LEN = 250;

  // Timing constants (seconds)
  LOCK_SUSPENSE_TIME  = 2.2;
  REVEAL_HOLD_TIME    = 3.0;
  TIMER_WARNING_SEC   = 10.0;

  // Prize ladder values matching GUI layout (Level 1..10)
  PRIZE_LADDER: array[MIN_LEVEL..MAX_LEVELS] of Int64 = (
    1000000,     // Level 1
    4000000,     // Level 2
    8000000,     // Level 3 (Safe Haven)
    16000000,    // Level 4
    32000000,    // Level 5
    64000000,    // Level 6
    125000000,   // Level 7 (Safe Haven)
    250000000,   // Level 8
    500000000,   // Level 9
    1000000000   // Level 10 (Grand Prize)
  );

type
  TGameStringArray = array of string;

  // Core game state machine states
  TGameState = (
    gsMainMenu,
    gsQuestionIntro,
    gsWaitingAnswer,
    gsLifelineActive,
    gsAnswerLocked,
    gsRevealResult,
    gsGameOver,
    gsVictory
  );

  // Supported play modes
  TGameMode = (
    gmClassic10,
    gmMarathon100,
    gmCustomAI
  );

  // Multiple choice answer identifiers
  TAnswerOption = (
    aoNone,
    aoA,
    aoB,
    aoC,
    aoD
  );

  TValidAnswerOption = aoA..aoD;

  // Visual state for each hexagonal option button
  TOptionVisualState = (
    osNormal,
    osHover,
    osSelectedLocked,
    osCorrect,
    osWrong,
    osEliminated
  );

  // Available player lifelines (matches top HUD bar)
  TLifelineType = (
    ltFiftyFifty,
    ltAskAudience,
    ltPhoneFriend,
    ltSwitchQuestion
  );

  // Engine-controlled accuracy directives for Phone a Friend (Gemini AI)
  TPhoneDirective = (
    pdConfidentCorrect,
    pdHesitantCorrect,
    pdPlausibleWrong
  );

  // Origin of a question in SQLite
  TQuestionSource = (
    qsManual,
    qsGeminiAI
  );

  // Conflict resolution modes for .mqpack.json imports
  TImportConflictAction = (
    icaSkip,
    icaOverwrite,
    icaStaging
  );

  // Reason why a session ended
  TGameEndReason = (
    gerNone,
    gerVictory,
    gerWrongAnswer,
    gerTimeUp,
    gerWalkAway
  );

  // Dynamic background music tiers
  TBGMTier = (
    bgmNone,
    bgmMenu,
    bgmTier1, // Level 1-3
    bgmTier2, // Level 4-7
    bgmTier3  // Level 8-10
  );

  // Zero-latency sound effects
  TSFXType = (
    sfxHover,
    sfxLock,
    sfxCorrect,
    sfxWrong,
    sfxLifeline,
    sfxTick
  );

  // Single-language localized question content
  TQuestionTranslation = record
    LangCode: string;
    QuestionText: string;
    Options: array[TValidAnswerOption] of string;
    Explanation: string;
  end;

  // Complete bilingual question record mapped to SQLite schema
  TQuestionRecord = record
    ID: Int64;
    UUID: string;
    Level: Integer;
    Category: string;
    CorrectOption: TValidAnswerOption;
    Source: TQuestionSource;
    IsActive: Boolean;
    CycleSeen: Integer;
    LastShownAt: string;
    TimesShown: Integer;
    CreatedAt: string;
    TransID: TQuestionTranslation;
    TransEN: TQuestionTranslation;
  end;
  TQuestionArray = array of TQuestionRecord;

  // Staging item used in Editor AI Generator and JSON pack importer
  TStagingQuestionItem = record
    Selected: Boolean;
    Question: TQuestionRecord;
    IsDuplicate: Boolean;
    ValidationError: string;
  end;
  TStagingQuestionArray = array of TStagingQuestionItem;

  // Ask the Audience simulation result (sum always equals 100%)
  TAudiencePollResult = record
    Active: Boolean;
    Percentages: array[TValidAnswerOption] of Integer;
  end;

  // Phone a Friend (Gemini AI / Offline Fallback) dialogue result
  TPhoneFriendResult = record
    Active: Boolean;
    IsLoading: Boolean;
    IsOfflineFallback: Boolean;
    FriendName: string;
    MoodTone: string;
    Directive: TPhoneDirective;
    DialogueLines: TGameStringArray;
    FullDialogue: string;
    SuggestedOption: TAnswerOption;
    ConfidencePercent: Integer;
  end;

  // Aggregated runtime state of all lifelines in the current session
  TLifelineState = record
    Used: array[TLifelineType] of Boolean;
    Eliminated: array[TValidAnswerOption] of Boolean;
    AudiencePoll: TAudiencePollResult;
    PhoneFriend: TPhoneFriendResult;
  end;

  // Session history & leaderboard entry
  TGameSessionRecord = record
    ID: Int64;
    PlayerName: string;
    GameMode: TGameMode;
    HighestLevel: Integer;
    FinalScore: Int64;
    LifelinesUsed: string; // Compact JSON array string
    PlayedAt: string;
  end;
  TGameSessionArray = array of TGameSessionRecord;

  // Editor 10x10 quota dashboard summary per level
  TLevelQuotaInfo = record
    Level: Integer;
    TotalCount: Integer;
    ActiveCount: Integer;
    BilingualCount: Integer;
  end;
  TLevelQuotaArray = array[MIN_LEVEL..MAX_LEVELS] of TLevelQuotaInfo;

  // Runtime application configuration mirrored from config.ini
  TAppConfig = record
    // [General]
    Language: string;
    PlayerName: string;
    DefaultMode: TGameMode;
    ShowFactCard: Boolean;
    CurrencySymbol: string;
    // [Display]
    Fullscreen: Boolean;
    TargetFPS: Integer;
    VSync: Boolean;
    // [Audio]
    Muted: Boolean;
    MasterVolume: Integer; // 0..100
    BGMVolume: Integer;    // 0..100
    SFXVolume: Integer;    // 0..100
    DuckingLevel: Integer; // 0..100
    // [AI]
    EncryptedApiKey: string;
    DecryptedApiKey: string;
    AIModel: string;
    AIEndpoint: string;
    AITimeoutMs: Integer;
    EnableOfflineFallback: Boolean;
    // [Paths]
    DatabasePath: string;
    ConfigDir: string;
    AudioDir: string;
    FontsDir: string;
    ImagesDir: string;
  end;

  // Filter criteria for Editor question bank queries
  TQuestionFilter = record
    Level: Integer;       // 0 = All levels
    Category: string;     // '' = All categories
    Source: string;       // '' = All, 'MANUAL', 'GEMINI_AI'
    LangStatus: string;   // '' = All, 'BILINGUAL', 'ID_ONLY', 'EN_ONLY'
    SearchText: string;
    ActiveOnly: Boolean;
  end;

  // Callback signatures for asynchronous AI operations
  TOnPhoneAIResult = procedure(const AResult: TPhoneFriendResult; const AErrorMsg: string) of object;
  TOnQuestionsAIResult = procedure(const AQuestions: TQuestionArray; const AErrorMsg: string) of object;

// Helper conversion and utility routines
function AnswerOptionToChar(AOpt: TAnswerOption): Char; inline;
function CharToAnswerOption(AChar: Char): TAnswerOption; inline;
function GameModeToStr(AMode: TGameMode): string; inline;
function StrToGameMode(const AStr: string): TGameMode;
function GameStateToStr(AState: TGameState): string; inline;
function QuestionSourceToStr(ASrc: TQuestionSource): string; inline;
function StrToQuestionSource(const AStr: string): TQuestionSource; inline;
function PhoneDirectiveToStr(ADir: TPhoneDirective): string; inline;
function GetAdaptiveTimeLimit(ALevel: Integer): Integer; inline;
function GetBGMTierForLevel(ALevel: Integer): TBGMTier; inline;
function IsSafeHavenLevel(ALevel: Integer): Boolean; inline;
function GetQuestionTranslation(const AQuestion: TQuestionRecord; const ALangCode: string): TQuestionTranslation;
function FormatPrizeAmount(AAmount: Int64; const ACurrencySymbol: string = 'Rp'): string;
function HasValidTranslation(const ATrans: TQuestionTranslation): Boolean; inline;
procedure ClearQuestionRecord(out AQuestion: TQuestionRecord);
procedure ClearLifelineState(out AState: TLifelineState);

implementation

function AnswerOptionToChar(AOpt: TAnswerOption): Char;
begin
  case AOpt of
    aoA: Result := 'A';
    aoB: Result := 'B';
    aoC: Result := 'C';
    aoD: Result := 'D';
  else
    Result := #0;
  end;
end;

function CharToAnswerOption(AChar: Char): TAnswerOption;
begin
  case UpCase(AChar) of
    'A': Result := aoA;
    'B': Result := aoB;
    'C': Result := aoC;
    'D': Result := aoD;
  else
    Result := aoNone;
  end;
end;

function GameModeToStr(AMode: TGameMode): string;
begin
  case AMode of
    gmClassic10:   Result := 'CLASSIC_10';
    gmMarathon100: Result := 'MARATHON_100';
    gmCustomAI:    Result := 'CUSTOM_AI';
  else
    Result := 'CLASSIC_10';
  end;
end;

function StrToGameMode(const AStr: string): TGameMode;
var
  Upper: string;
begin
  Upper := UpperCase(Trim(AStr));
  if Upper = 'MARATHON_100' then
    Result := gmMarathon100
  else if Upper = 'CUSTOM_AI' then
    Result := gmCustomAI
  else
    Result := gmClassic10;
end;

function GameStateToStr(AState: TGameState): string;
begin
  case AState of
    gsMainMenu:       Result := 'STATE_MAIN_MENU';
    gsQuestionIntro:  Result := 'STATE_QUESTION_INTRO';
    gsWaitingAnswer:  Result := 'STATE_WAITING_ANSWER';
    gsLifelineActive: Result := 'STATE_LIFELINE_ACTIVE';
    gsAnswerLocked:   Result := 'STATE_ANSWER_LOCKED';
    gsRevealResult:   Result := 'STATE_REVEAL_RESULT';
    gsGameOver:       Result := 'STATE_GAME_OVER';
    gsVictory:        Result := 'STATE_VICTORY';
  else
    Result := 'STATE_UNKNOWN';
  end;
end;

function QuestionSourceToStr(ASrc: TQuestionSource): string;
begin
  if ASrc = qsGeminiAI then
    Result := 'GEMINI_AI'
  else
    Result := 'MANUAL';
end;

function StrToQuestionSource(const AStr: string): TQuestionSource;
begin
  if UpperCase(Trim(AStr)) = 'GEMINI_AI' then
    Result := qsGeminiAI
  else
    Result := qsManual;
end;

function PhoneDirectiveToStr(ADir: TPhoneDirective): string;
begin
  case ADir of
    pdConfidentCorrect: Result := 'CONFIDENT_CORRECT';
    pdHesitantCorrect:  Result := 'HESITANT_CORRECT';
    pdPlausibleWrong:   Result := 'PLAUSIBLE_WRONG';
  else
    Result := 'HESITANT_CORRECT';
  end;
end;

function GetAdaptiveTimeLimit(ALevel: Integer): Integer;
begin
  if ALevel <= 3 then
    Result := 30
  else if ALevel <= 7 then
    Result := 45
  else
    Result := 60;
end;

function GetBGMTierForLevel(ALevel: Integer): TBGMTier;
begin
  if ALevel <= 3 then
    Result := bgmTier1
  else if ALevel <= 7 then
    Result := bgmTier2
  else
    Result := bgmTier3;
end;

function IsSafeHavenLevel(ALevel: Integer): Boolean;
begin
  Result := (ALevel = SAFE_HAVEN_LEVEL_1) or (ALevel = SAFE_HAVEN_LEVEL_2);
end;

function GetQuestionTranslation(const AQuestion: TQuestionRecord; const ALangCode: string): TQuestionTranslation;
begin
  // Prefer requested language, gracefully fallback to available translation
  if SameText(ALangCode, 'id') then
  begin
    if HasValidTranslation(AQuestion.TransID) then
      Result := AQuestion.TransID
    else
      Result := AQuestion.TransEN;
  end
  else
  begin
    if HasValidTranslation(AQuestion.TransEN) then
      Result := AQuestion.TransEN
    else
      Result := AQuestion.TransID;
  end;
end;

function FormatPrizeAmount(AAmount: Int64; const ACurrencySymbol: string): string;
var
  Digits, Formatted: string;
  I, Count: Integer;
begin
  if AAmount <= 0 then
  begin
    Result := ACurrencySymbol + ' 0';
    Exit;
  end;

  Digits := IntToStr(AAmount);
  Formatted := '';
  Count := 0;

  // Insert dot thousand separators (e.g., Rp 1.000.000.000)
  for I := Length(Digits) downto 1 do
  begin
    if (Count > 0) and ((Count mod 3) = 0) then
      Formatted := '.' + Formatted;
    Formatted := Digits[I] + Formatted;
    Inc(Count);
  end;

  if ACurrencySymbol <> '' then
    Result := ACurrencySymbol + ' ' + Formatted
  else
    Result := Formatted;
end;

function HasValidTranslation(const ATrans: TQuestionTranslation): Boolean;
begin
  Result := (Trim(ATrans.QuestionText) <> '') and
            (Trim(ATrans.Options[aoA]) <> '') and
            (Trim(ATrans.Options[aoB]) <> '') and
            (Trim(ATrans.Options[aoC]) <> '') and
            (Trim(ATrans.Options[aoD]) <> '');
end;

procedure ClearQuestionRecord(out AQuestion: TQuestionRecord);
begin
  AQuestion := Default(TQuestionRecord);
  AQuestion.Level := MIN_LEVEL;
  AQuestion.CorrectOption := aoA;
  AQuestion.Source := qsManual;
  AQuestion.IsActive := True;
  AQuestion.TransID.LangCode := 'id';
  AQuestion.TransEN.LangCode := 'en';
end;

procedure ClearLifelineState(out AState: TLifelineState);
begin
  AState := Default(TLifelineState);
end;

end.

