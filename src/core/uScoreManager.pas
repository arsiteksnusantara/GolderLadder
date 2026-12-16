unit uScoreManager;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  uGameTypes;

type
  { TScoreManager
    Pure-Pascal game progression, prize ladder, safe haven, and session
    statistics tracker supporting Classic 10, Marathon 100, and Custom AI modes. }
  TScoreManager = class
  private
    FGameMode: TGameMode;
    FCurrentLevel: Integer;
    FQuestionInLevel: Integer;
    FQuestionsAnswered: Integer;
    FHighestLevelCleared: Integer;
    FCurrentPrize: Int64;
    FSafeHavenLevel: Integer;
    FSafeHavenPrize: Int64;
    FJustUnlockedSafeHaven: Boolean;
    FCurrentQuestionCleared: Boolean;

    // Session timing and streak telemetry
    FTotalAnswerTimeSec: Double;
    FLastAnswerTimeSec: Double;
    FFastestAnswerTimeSec: Double;
    FCurrentStreak: Integer;
    FMaxStreak: Integer;

    function GetQuestionsPerLevelForMode: Integer; inline;
  public
    constructor Create;

    // Resets all progression, prize, and telemetry counters for a new session
    procedure Reset(AMode: TGameMode);

    // Records a correct answer on the current question without advancing level yet
    // (keeps HUD pinned to current level during Reveal / Fact Card phase)
    procedure RecordCorrectAnswer(AAnswerDurationSec: Double);

    // Records a wrong answer or timeout (breaks streak and keeps safe haven payout)
    procedure RecordFailedAnswer(AAnswerDurationSec: Double);

    // Advances to the next question/level; returns False if final question was cleared
    function AdvanceToNextQuestion: Boolean;

    // Returns True once the final question of Level 10 has been answered correctly
    function IsSessionVictory: Boolean; inline;

    // Prize ladder and safe haven calculations
    function GetPrizeForLevel(ALevel: Integer): Int64; inline;
    function GetCurrentTargetPrize: Int64; inline;
    function GetWalkAwayPrize: Int64; inline;
    function GetSafeHavenPrize: Int64; inline;
    function IsCurrentLevelSafeHaven: Boolean; inline;
    function CalculateFinalPrize(AEndReason: TGameEndReason): Int64;

    // Question progress counters for HUD ("QUESTION X / Y")
    function GetTotalQuestionsForMode: Integer; inline;
    function GetCurrentQuestionNumber: Integer; inline;
    function GetAverageAnswerTimeSec: Double;

    // Formatted currency helpers
    function FormatTargetPrize(const ACurrencySymbol: string = 'Rp'): string; inline;
    function FormatWalkAwayPrize(const ACurrencySymbol: string = 'Rp'): string; inline;
    function FormatSafeHavenPrize(const ACurrencySymbol: string = 'Rp'): string; inline;

    property GameMode: TGameMode read FGameMode;
    property CurrentLevel: Integer read FCurrentLevel;
    property QuestionInLevel: Integer read FQuestionInLevel;
    property QuestionsPerLevel: Integer read GetQuestionsPerLevelForMode;
    property QuestionsAnswered: Integer read FQuestionsAnswered;
    property HighestLevelCleared: Integer read FHighestLevelCleared;
    property CurrentPrize: Int64 read FCurrentPrize;
    property SafeHavenLevel: Integer read FSafeHavenLevel;
    property SafeHavenPrize: Int64 read FSafeHavenPrize;
    property JustUnlockedSafeHaven: Boolean read FJustUnlockedSafeHaven;
    property TotalAnswerTimeSec: Double read FTotalAnswerTimeSec;
    property LastAnswerTimeSec: Double read FLastAnswerTimeSec;
    property FastestAnswerTimeSec: Double read FFastestAnswerTimeSec;
    property CurrentStreak: Integer read FCurrentStreak;
    property MaxStreak: Integer read FMaxStreak;
  end;

implementation

{ TScoreManager }

constructor TScoreManager.Create;
begin
  inherited Create;
  Reset(gmClassic10);
end;

function TScoreManager.GetQuestionsPerLevelForMode: Integer;
begin
  if FGameMode = gmMarathon100 then
    Result := QUESTIONS_PER_LEVEL
  else
    Result := 1;
end;

procedure TScoreManager.Reset(AMode: TGameMode);
begin
  FGameMode := AMode;
  FCurrentLevel := MIN_LEVEL;
  FQuestionInLevel := 1;
  FQuestionsAnswered := 0;
  FHighestLevelCleared := 0;
  FCurrentPrize := 0;
  FSafeHavenLevel := 0;
  FSafeHavenPrize := 0;
  FJustUnlockedSafeHaven := False;
  FCurrentQuestionCleared := False;

  FTotalAnswerTimeSec := 0.0;
  FLastAnswerTimeSec := 0.0;
  FFastestAnswerTimeSec := 0.0;
  FCurrentStreak := 0;
  FMaxStreak := 0;
end;

procedure TScoreManager.RecordCorrectAnswer(AAnswerDurationSec: Double);
var
  Duration: Double;
  PerLevel: Integer;
  PrevLevelPrize, LevelPrize, StepGain: Int64;
  LevelCompleted: Boolean;
begin
  Duration := AAnswerDurationSec;
  if Duration < 0.0 then
    Duration := 0.0;

  Inc(FQuestionsAnswered);
  Inc(FCurrentStreak);
  if FCurrentStreak > FMaxStreak then
    FMaxStreak := FCurrentStreak;

  FLastAnswerTimeSec := Duration;
  FTotalAnswerTimeSec := FTotalAnswerTimeSec + Duration;
  if (FQuestionsAnswered = 1) or (Duration < FFastestAnswerTimeSec) then
    FFastestAnswerTimeSec := Duration;

  FCurrentQuestionCleared := True;
  FJustUnlockedSafeHaven := False;

  PerLevel := GetQuestionsPerLevelForMode;
  LevelCompleted := (FQuestionInLevel >= PerLevel);
  LevelPrize := GetPrizeForLevel(FCurrentLevel);

  if LevelCompleted then
  begin
    FCurrentPrize := LevelPrize;
    if FCurrentLevel > FHighestLevelCleared then
      FHighestLevelCleared := FCurrentLevel;

    // Lock in Safe Haven milestones at Level 3 and Level 7
    if IsSafeHavenLevel(FCurrentLevel) and (FCurrentLevel > FSafeHavenLevel) then
    begin
      FSafeHavenLevel := FCurrentLevel;
      FSafeHavenPrize := LevelPrize;
      FJustUnlockedSafeHaven := True;
    end;
  end
  else
  begin
    // Incremental walk-away prize progression within a Marathon 100 level
    if FCurrentLevel > MIN_LEVEL then
      PrevLevelPrize := GetPrizeForLevel(FCurrentLevel - 1)
    else
      PrevLevelPrize := 0;

    StepGain := ((LevelPrize - PrevLevelPrize) * FQuestionInLevel) div PerLevel;
    FCurrentPrize := PrevLevelPrize + StepGain;
  end;
end;

procedure TScoreManager.RecordFailedAnswer(AAnswerDurationSec: Double);
begin
  if AAnswerDurationSec >= 0.0 then
    FLastAnswerTimeSec := AAnswerDurationSec
  else
    FLastAnswerTimeSec := 0.0;

  FCurrentStreak := 0;
  FJustUnlockedSafeHaven := False;
  FCurrentQuestionCleared := False;
end;

function TScoreManager.AdvanceToNextQuestion: Boolean;
var
  PerLevel: Integer;
begin
  FJustUnlockedSafeHaven := False;

  if IsSessionVictory then
  begin
    Result := False;
    Exit;
  end;

  PerLevel := GetQuestionsPerLevelForMode;
  if FQuestionInLevel < PerLevel then
  begin
    Inc(FQuestionInLevel);
    FCurrentQuestionCleared := False;
    Result := True;
  end
  else if FCurrentLevel < MAX_LEVELS then
  begin
    Inc(FCurrentLevel);
    FQuestionInLevel := 1;
    FCurrentQuestionCleared := False;
    Result := True;
  end
  else
    Result := False;
end;

function TScoreManager.IsSessionVictory: Boolean;
begin
  Result := FCurrentQuestionCleared and
            (FCurrentLevel >= MAX_LEVELS) and
            (FQuestionInLevel >= GetQuestionsPerLevelForMode);
end;

function TScoreManager.GetPrizeForLevel(ALevel: Integer): Int64;
begin
  if (ALevel >= MIN_LEVEL) and (ALevel <= MAX_LEVELS) then
    Result := PRIZE_LADDER[ALevel]
  else
    Result := 0;
end;

function TScoreManager.GetCurrentTargetPrize: Int64;
begin
  Result := GetPrizeForLevel(FCurrentLevel);
end;

function TScoreManager.GetWalkAwayPrize: Int64;
begin
  Result := FCurrentPrize;
end;

function TScoreManager.GetSafeHavenPrize: Int64;
begin
  Result := FSafeHavenPrize;
end;

function TScoreManager.IsCurrentLevelSafeHaven: Boolean;
begin
  Result := IsSafeHavenLevel(FCurrentLevel);
end;

function TScoreManager.CalculateFinalPrize(AEndReason: TGameEndReason): Int64;
begin
  case AEndReason of
    gerVictory:     Result := PRIZE_LADDER[MAX_LEVELS];
    gerWalkAway:    Result := FCurrentPrize;
    gerWrongAnswer,
    gerTimeUp:      Result := FSafeHavenPrize;
  else
    Result := 0;
  end;
end;

function TScoreManager.GetTotalQuestionsForMode: Integer;
begin
  if FGameMode = gmMarathon100 then
    Result := MARATHON_TOTAL
  else
    Result := MAX_LEVELS;
end;

function TScoreManager.GetCurrentQuestionNumber: Integer;
begin
  Result := ((FCurrentLevel - 1) * GetQuestionsPerLevelForMode) + FQuestionInLevel;
end;

function TScoreManager.GetAverageAnswerTimeSec: Double;
begin
  if FQuestionsAnswered > 0 then
    Result := FTotalAnswerTimeSec / FQuestionsAnswered
  else
    Result := 0.0;
end;

function TScoreManager.FormatTargetPrize(const ACurrencySymbol: string): string;
begin
  Result := FormatPrizeAmount(GetCurrentTargetPrize, ACurrencySymbol);
end;

function TScoreManager.FormatWalkAwayPrize(const ACurrencySymbol: string): string;
begin
  Result := FormatPrizeAmount(FCurrentPrize, ACurrencySymbol);
end;

function TScoreManager.FormatSafeHavenPrize(const ACurrencySymbol: string): string;
begin
  Result := FormatPrizeAmount(FSafeHavenPrize, ACurrencySymbol);
end;

end.

