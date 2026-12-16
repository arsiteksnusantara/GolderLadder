unit uGameEngine;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  uGameTypes,
  uScoreManager,
  uLifelineManager,
  uQuestionRepo,
  uHistoryRepo,
  uAudioManager,
  uGeminiService,
  uLocalization;

type
  TGameStateChangedEvent = procedure(AOldState, ANewState: TGameState) of object;
  TGameMessageEvent = procedure(const AMessage: string; AIsError: Boolean) of object;
  TAnswerEvaluatedEvent = procedure(ACorrect: Boolean; ACorrectOpt, ASelectedOpt: TAnswerOption) of object;

  { TGameEngine
    Pure-Pascal central Game State Machine and session controller.
    Coordinates 10-level progression, Classic/Marathon/Custom AI modes,
    adaptive tension timer, lifelines, audio cues, and SQLite persistence
    with strict transition guards against race conditions or double-clicks. }
  TGameEngine = class
  private
    FScore: TScoreManager;
    FLifelines: TLifelineManager;

    // Session configuration & status
    FState: TGameState;
    FGameMode: TGameMode;
    FPlayerName: string;
    FCurrencySymbol: string;
    FShowFactCardDefault: Boolean;
    FPaused: Boolean;
    FSessionSaved: Boolean;

    // Active question & Custom AI pack queue
    FCurrentQuestion: TQuestionRecord;
    FHasQuestion: Boolean;
    FCustomTopic: string;
    FCustomQueue: TQuestionArray;
    FIsGeneratingCustomPack: Boolean;

    // Selection & reveal state
    FHoveredOption: TAnswerOption;
    FPendingOption: TAnswerOption;   // First-click preview ("FINAL ANSWER?")
    FSelectedOption: TAnswerOption;  // Locked-in final answer
    FLastAnswerCorrect: Boolean;
    FEndReason: TGameEndReason;
    FFinalPrize: Int64;
    FFactCardVisible: Boolean;
    FHostCommentary: string;

    // Delta-time timers (seconds)
    FStateElapsed: Double;
    FTimeLimitSec: Double;
    FTimeRemaining: Double;
    FLastTickSecond: Integer;
    FLifelineHoldDuration: Double;
    FQuestionActiveTimeSec: Double;

    // Monotonic token to discard stale asynchronous Gemini callbacks
    FAsyncToken: Integer;
    FPhoneRequestToken: Integer;
    FCustomPackToken: Integer;

    // UI notification callbacks
    FOnStateChanged: TGameStateChangedEvent;
    FOnQuestionChanged: TNotifyEvent;
    FOnMessage: TGameMessageEvent;
    FOnAnswerEvaluated: TAnswerEvaluatedEvent;

    procedure SetState(ANewState: TGameState);
    procedure EmitMessage(const AMessage: string; AIsError: Boolean = False);
    procedure InvalidatePendingAsync;

    function LoadQuestionForCurrentStep(AExcludeID: Int64 = 0): Boolean;
    procedure BeginQuestionPresentation;
    procedure EvaluateLockedAnswer;
    procedure HandleTimeUp;
    procedure FinalizeSession(AReason: TGameEndReason);
    procedure UpdateHostCommentary(const AEventTag: string);

    // Async Gemini callbacks (invoked on main thread via TThread.Synchronize)
    procedure HandlePhoneAIResult(const AResult: TPhoneFriendResult; const AErrorMsg: string);
    procedure HandleCustomPackAIResult(const AQuestions: TQuestionArray; const AErrorMsg: string);
  public
    constructor Create;
    destructor Destroy; override;

    // Applies player name, currency, and gameplay preferences from TAppConfig
    procedure ApplyConfig(const AConfig: TAppConfig);

    // Session lifecycle controls
    procedure ReturnToMainMenu;
    function StartNewGame(AMode: TGameMode; const APlayerName: string = ''): Boolean;
    procedure StartCustomTopicGame(const ATopic: string; const APlayerName: string = '');
    procedure RestartCurrentMode;

    // Per-frame delta-time update (called from 60 FPS main loop)
    procedure Update(ADeltaSec: Double);

    // Player interaction API (guarded by current game state)
    procedure SetHoveredOption(AOpt: TAnswerOption);
    procedure SelectOrConfirmOption(AOpt: TAnswerOption);
    procedure LockOptionDirectly(AOpt: TAnswerOption);
    procedure CancelPendingOption;
    procedure ConfirmPendingOption;

    // Lifeline triggers
    function TriggerLifeline(ALifeline: TLifelineType): Boolean;

    // Post-reveal & session exit actions
    procedure ToggleFactCard;
    procedure ProceedAfterReveal;
    function WalkAway: Boolean;

    // Rendering & HUD query helpers
    function GetActiveTranslation: TQuestionTranslation;
    function GetOptionVisualState(AOpt: TValidAnswerOption): TOptionVisualState;
    function IsTimerWarning: Boolean; inline;
    function CanWalkAway: Boolean; inline;
    function CanToggleFactCard: Boolean; inline;
    function GetTimerProgress: Double;
    function GetIntroRevealProgress: Double;

    property Score: TScoreManager read FScore;
    property Lifelines: TLifelineManager read FLifelines;
    property State: TGameState read FState;
    property GameMode: TGameMode read FGameMode;
    property PlayerName: string read FPlayerName write FPlayerName;
    property CurrencySymbol: string read FCurrencySymbol write FCurrencySymbol;
    property Paused: Boolean read FPaused write FPaused;
    property CurrentQuestion: TQuestionRecord read FCurrentQuestion;
    property HasQuestion: Boolean read FHasQuestion;
    property CustomTopic: string read FCustomTopic;
    property IsGeneratingCustomPack: Boolean read FIsGeneratingCustomPack;

    property HoveredOption: TAnswerOption read FHoveredOption;
    property PendingOption: TAnswerOption read FPendingOption;
    property SelectedOption: TAnswerOption read FSelectedOption;
    property LastAnswerCorrect: Boolean read FLastAnswerCorrect;
    property EndReason: TGameEndReason read FEndReason;
    property FinalPrize: Int64 read FFinalPrize;
    property FactCardVisible: Boolean read FFactCardVisible;
    property HostCommentary: string read FHostCommentary;

    property StateElapsed: Double read FStateElapsed;
    property TimeLimitSec: Double read FTimeLimitSec;
    property TimeRemaining: Double read FTimeRemaining;

    property OnStateChanged: TGameStateChangedEvent read FOnStateChanged write FOnStateChanged;
    property OnQuestionChanged: TNotifyEvent read FOnQuestionChanged write FOnQuestionChanged;
    property OnMessage: TGameMessageEvent read FOnMessage write FOnMessage;
    property OnAnswerEvaluated: TAnswerEvaluatedEvent read FOnAnswerEvaluated write FOnAnswerEvaluated;
  end;

implementation

const
  INTRO_ANIM_DURATION     = 0.95; // Seconds for question + options A-D staggered entrance
  FIFTY_FIFTY_HOLD_SEC    = 0.55; // Brief pause while eliminated options fade out
  AUDIENCE_POLL_HOLD_SEC  = 1.10; // Brief pause while audience bars rise
  REVEAL_MIN_HOLD_SEC     = 0.85; // Minimum delay before user can skip reveal phase
  BLINK_HALF_PERIOD_SEC   = 0.22; // Blink cadence for correct answer reveal

{ TGameEngine }

constructor TGameEngine.Create;
begin
  inherited Create;
  FScore := TScoreManager.Create;
  FLifelines := TLifelineManager.Create;

  FState := gsMainMenu;
  FGameMode := gmClassic10;
  FPlayerName := 'Player 1';
  FCurrencySymbol := 'Rp';
  FShowFactCardDefault := True;
  FPaused := False;
  FSessionSaved := False;

  ClearQuestionRecord(FCurrentQuestion);
  FHasQuestion := False;
  FCustomTopic := '';
  FCustomQueue := nil;
  FIsGeneratingCustomPack := False;

  FHoveredOption := aoNone;
  FPendingOption := aoNone;
  FSelectedOption := aoNone;
  FLastAnswerCorrect := False;
  FEndReason := gerNone;
  FFinalPrize := 0;
  FFactCardVisible := False;
  FHostCommentary := '';

  FStateElapsed := 0.0;
  FTimeLimitSec := 30.0;
  FTimeRemaining := 30.0;
  FLastTickSecond := -1;
  FLifelineHoldDuration := 0.0;
  FQuestionActiveTimeSec := 0.0;

  FAsyncToken := 1;
  FPhoneRequestToken := 0;
  FCustomPackToken := 0;
end;

destructor TGameEngine.Destroy;
begin
  InvalidatePendingAsync;
  FreeAndNil(FLifelines);
  FreeAndNil(FScore);
  inherited Destroy;
end;

procedure TGameEngine.ApplyConfig(const AConfig: TAppConfig);
begin
  if Trim(AConfig.PlayerName) <> '' then
    FPlayerName := Trim(AConfig.PlayerName);

  if Trim(AConfig.CurrencySymbol) <> '' then
    FCurrencySymbol := Trim(AConfig.CurrencySymbol)
  else
    FCurrencySymbol := Loc.CurrencySymbol;

  FShowFactCardDefault := AConfig.ShowFactCard;
end;

procedure TGameEngine.InvalidatePendingAsync;
begin
  Inc(FAsyncToken);
end;

procedure TGameEngine.SetState(ANewState: TGameState);
var
  OldState: TGameState;
begin
  if FState = ANewState then
    Exit;

  OldState := FState;
  FState := ANewState;
  FStateElapsed := 0.0;

  if Assigned(FOnStateChanged) then
    FOnStateChanged(OldState, ANewState);
end;

procedure TGameEngine.EmitMessage(const AMessage: string; AIsError: Boolean);
begin
  if Assigned(FOnMessage) then
    FOnMessage(AMessage, AIsError);
end;

procedure TGameEngine.ReturnToMainMenu;
begin
  InvalidatePendingAsync;
  FIsGeneratingCustomPack := False;
  FPaused := False;
  FHoveredOption := aoNone;
  FPendingOption := aoNone;
  FSelectedOption := aoNone;
  FFactCardVisible := False;
  FHostCommentary := '';
  FLifelines.ResetSession;
  Audio.SetDucking(False, 200);
  Audio.PlayBGM(bgmMenu, 600);
  SetState(gsMainMenu);
end;

function TGameEngine.StartNewGame(AMode: TGameMode;
  const APlayerName: string): Boolean;
begin
  Result := False;
  InvalidatePendingAsync;

  if Trim(APlayerName) <> '' then
    FPlayerName := Trim(APlayerName);

  FGameMode := AMode;
  FIsGeneratingCustomPack := False;
  FPaused := False;
  FSessionSaved := False;
  FEndReason := gerNone;
  FFinalPrize := 0;
  FFactCardVisible := False;
  FHostCommentary := '';

  FScore.Reset(AMode);
  FLifelines.ResetSession;

  if not LoadQuestionForCurrentStep(0) then
  begin
    EmitMessage(_T('dialogs.no_questions_error',
      'No questions available for this level. Please add questions in the Editor.'), True);
    ReturnToMainMenu;
    Exit;
  end;

  BeginQuestionPresentation;
  Result := True;
end;

procedure TGameEngine.StartCustomTopicGame(const ATopic: string;
  const APlayerName: string);
var
  CleanTopic: string;
begin
  CleanTopic := Trim(ATopic);
  if CleanTopic = '' then
  begin
    EmitMessage('Please enter a topic for the Custom AI Quiz.', True);
    Exit;
  end;

  if Trim(APlayerName) <> '' then
    FPlayerName := Trim(APlayerName);

  InvalidatePendingAsync;
  FCustomTopic := CleanTopic;
  FCustomQueue := nil;
  FIsGeneratingCustomPack := True;
  FCustomPackToken := FAsyncToken;

  EmitMessage(_T('dialogs.ai_generating',
    'Gemini AI is generating 10 leveled questions...'), False);

  Gemini.GenerateCustomTopicPackAsync(CleanTopic, @HandleCustomPackAIResult);
end;

procedure TGameEngine.RestartCurrentMode;
begin
  if (FGameMode = gmCustomAI) and (FCustomTopic <> '') then
    StartCustomTopicGame(FCustomTopic, FPlayerName)
  else
    StartNewGame(FGameMode, FPlayerName);
end;

function TGameEngine.LoadQuestionForCurrentStep(AExcludeID: Int64): Boolean;
var
  Lvl, I: Integer;
  Drawn: TQuestionRecord;
begin
  Result := False;
  Lvl := FScore.CurrentLevel;

  if FGameMode = gmCustomAI then
  begin
    // Look up matching level from the 10-question Gemini AI custom pack
    for I := 0 to High(FCustomQueue) do
    begin
      if (FCustomQueue[I].Level = Lvl) and (FCustomQueue[I].ID <> AExcludeID) then
      begin
        FCurrentQuestion := FCustomQueue[I];
        FHasQuestion := True;
        Result := True;
        Exit;
      end;
    end;

    // Fallback to direct index if AI returned non-monotonic level numbers
    if (Lvl - 1 >= 0) and (Lvl - 1 <= High(FCustomQueue)) and
       (FCustomQueue[Lvl - 1].ID <> AExcludeID) then
    begin
      FCurrentQuestion := FCustomQueue[Lvl - 1];
      FHasQuestion := True;
      Result := True;
      Exit;
    end;

    // Switch Question in Custom AI mode falls back seamlessly to local DB for that level
    if QuestionRepo.DrawNextQuestionForLevel(Lvl, Loc.LangCode, AExcludeID, Drawn) then
    begin
      FCurrentQuestion := Drawn;
      FHasQuestion := True;
      Result := True;
    end;
    Exit;
  end;

  // Classic Ladder & Marathon 100 use Persisted Shuffle-Bag from SQLite
  if QuestionRepo.DrawNextQuestionForLevel(Lvl, Loc.LangCode, AExcludeID, Drawn) then
  begin
    FCurrentQuestion := Drawn;
    FHasQuestion := True;
    Result := True;
  end
  else
    FHasQuestion := False;
end;

procedure TGameEngine.BeginQuestionPresentation;
begin
  FLifelines.ResetForNewQuestion;

  FHoveredOption := aoNone;
  FPendingOption := aoNone;
  FSelectedOption := aoNone;
  FLastAnswerCorrect := False;
  FFactCardVisible := False;

  FTimeLimitSec := GetAdaptiveTimeLimit(FScore.CurrentLevel);
  FTimeRemaining := FTimeLimitSec;
  FLastTickSecond := Trunc(FTimeRemaining);
  FQuestionActiveTimeSec := 0.0;

  Audio.SetDucking(False, 250);
  Audio.PlayBGMForLevel(FScore.CurrentLevel, 750);

  UpdateHostCommentary('INTRO');
  SetState(gsQuestionIntro);

  if Assigned(FOnQuestionChanged) then
    FOnQuestionChanged(Self);
end;

procedure TGameEngine.Update(ADeltaSec: Double);
var
  Delta: Double;
  CurrentSec: Integer;
begin
  // Keep BASS audio crossfades clean even while paused or in menus
  Audio.Update;

  if FPaused then
    Exit;

  // Clamp delta-time to prevent giant leaps after window drag or modal close
  Delta := ADeltaSec;
  if Delta < 0.0 then
    Delta := 0.0
  else if Delta > 0.1 then
    Delta := 0.1;

  FStateElapsed := FStateElapsed + Delta;

  case FState of
    gsQuestionIntro:
      begin
        if FStateElapsed >= INTRO_ANIM_DURATION then
          SetState(gsWaitingAnswer);
      end;

    gsWaitingAnswer:
      begin
        FQuestionActiveTimeSec := FQuestionActiveTimeSec + Delta;
        FTimeRemaining := FTimeRemaining - Delta;

        if FTimeRemaining <= 0.0 then
        begin
          FTimeRemaining := 0.0;
          HandleTimeUp;
          Exit;
        end;

        // Play tension tick sound once per second during the final 10 seconds
        if FTimeRemaining <= TIMER_WARNING_SEC then
        begin
          CurrentSec := Trunc(FTimeRemaining);
          if CurrentSec <> FLastTickSecond then
          begin
            FLastTickSecond := CurrentSec;
            Audio.PlaySFX(sfxTick);
          end;
        end;
      end;

    gsLifelineActive:
      begin
        // Timer stays paused while Phone AI loads or lifeline animation plays
        if (not FLifelines.State.PhoneFriend.IsLoading) and
           (FStateElapsed >= FLifelineHoldDuration) then
        begin
          Audio.SetDucking(False, 300);
          SetState(gsWaitingAnswer);
        end;
      end;

    gsAnswerLocked:
      begin
        if FStateElapsed >= LOCK_SUSPENSE_TIME then
          EvaluateLockedAnswer;
      end;

    gsRevealResult:
      begin
        // Auto-advance only when Fact Card is closed; when open, player reads at own pace
        if (not FFactCardVisible) and (FStateElapsed >= REVEAL_HOLD_TIME) then
          ProceedAfterReveal;
      end;
  end;
end;

procedure TGameEngine.SetHoveredOption(AOpt: TAnswerOption);
begin
  if FState <> gsWaitingAnswer then
  begin
    FHoveredOption := aoNone;
    Exit;
  end;

  if (AOpt <> aoNone) and FLifelines.IsOptionEliminated(AOpt) then
    AOpt := aoNone;

  if FHoveredOption <> AOpt then
  begin
    FHoveredOption := AOpt;
    if AOpt <> aoNone then
      Audio.PlaySFX(sfxHover, 0.65);
  end;
end;

procedure TGameEngine.SelectOrConfirmOption(AOpt: TAnswerOption);
begin
  if (FState <> gsWaitingAnswer) or (AOpt = aoNone) then
    Exit;

  if FLifelines.IsOptionEliminated(AOpt) then
    Exit;

  // Two-click confirmation matching GUI ("FINAL ANSWER?"):
  // First click highlights candidate; second click locks answer in
  if FPendingOption = AOpt then
    ConfirmPendingOption
  else
  begin
    FPendingOption := AOpt;
    Audio.PlaySFX(sfxHover, 0.90);
    UpdateHostCommentary('PENDING');
  end;
end;

procedure TGameEngine.LockOptionDirectly(AOpt: TAnswerOption);
begin
  if (FState <> gsWaitingAnswer) or (AOpt = aoNone) then
    Exit;

  if FLifelines.IsOptionEliminated(AOpt) then
    Exit;

  FPendingOption := AOpt;
  ConfirmPendingOption;
end;

procedure TGameEngine.CancelPendingOption;
begin
  if FState = gsWaitingAnswer then
    FPendingOption := aoNone;
end;

procedure TGameEngine.ConfirmPendingOption;
begin
  if (FState <> gsWaitingAnswer) or (FPendingOption = aoNone) then
    Exit;

  if FLifelines.IsOptionEliminated(FPendingOption) then
  begin
    FPendingOption := aoNone;
    Exit;
  end;

  FSelectedOption := FPendingOption;
  FPendingOption := aoNone;
  FHoveredOption := aoNone;

  Audio.PlaySFX(sfxLock);
  UpdateHostCommentary('LOCKED');
  SetState(gsAnswerLocked);
end;

function TGameEngine.TriggerLifeline(ALifeline: TLifelineType): Boolean;
var
  Directive: TPhoneDirective;
  PrevQuestionID: Int64;
begin
  Result := False;
  if (FState <> gsWaitingAnswer) or (not FHasQuestion) then
    Exit;

  if not FLifelines.IsAvailable(ALifeline) then
    Exit;

  case ALifeline of
    ltFiftyFifty:
      begin
        if FLifelines.UseFiftyFifty(FCurrentQuestion) then
        begin
          // Clear pending choice if 50:50 just eliminated it
          if (FPendingOption <> aoNone) and FLifelines.IsOptionEliminated(FPendingOption) then
            FPendingOption := aoNone;

          Audio.PlaySFX(sfxLifeline);
          FLifelineHoldDuration := FIFTY_FIFTY_HOLD_SEC;
          UpdateHostCommentary('LIFELINE_5050');
          SetState(gsLifelineActive);
          Result := True;
        end;
      end;

    ltAskAudience:
      begin
        if FLifelines.UseAskAudience(FCurrentQuestion) then
        begin
          Audio.PlaySFX(sfxLifeline);
          Audio.SetDucking(True, 250);
          FLifelineHoldDuration := AUDIENCE_POLL_HOLD_SEC;
          UpdateHostCommentary('LIFELINE_AUDIENCE');
          SetState(gsLifelineActive);
          Result := True;
        end;
      end;

    ltPhoneFriend:
      begin
        if FLifelines.BeginPhoneFriend(FCurrentQuestion, Directive) then
        begin
          Inc(FAsyncToken);
          FPhoneRequestToken := FAsyncToken;

          Audio.PlaySFX(sfxLifeline);
          Audio.SetDucking(True, 300);
          FLifelineHoldDuration := 0.35;
          UpdateHostCommentary('LIFELINE_PHONE');
          SetState(gsLifelineActive);

          Gemini.RequestPhoneAFriendAsync(
            FCurrentQuestion,
            FLifelines.State,
            Directive,
            Loc.LangCode,
            @HandlePhoneAIResult
          );
          Result := True;
        end;
      end;

    ltSwitchQuestion:
      begin
        if FLifelines.ConsumeSwitchQuestion then
        begin
          PrevQuestionID := FCurrentQuestion.ID;
          if LoadQuestionForCurrentStep(PrevQuestionID) then
          begin
            Audio.PlaySFX(sfxLifeline);
            BeginQuestionPresentation;
            UpdateHostCommentary('LIFELINE_SWITCH');
            Result := True;
          end
          else
          begin
            // Refund lifeline cleanly if no alternative question exists at this level
            FLifelines.RevertSwitchQuestion;
            EmitMessage('No alternative question available at this level to switch.', True);
          end;
        end;
      end;
  end;
end;

procedure TGameEngine.HandlePhoneAIResult(const AResult: TPhoneFriendResult;
  const AErrorMsg: string);
begin
  // Ignore delayed responses if user moved to another question or returned to menu
  if (FPhoneRequestToken <> FAsyncToken) or (FState <> gsLifelineActive) then
    Exit;

  FLifelines.CompletePhoneFriend(AResult);

  if AResult.IsOfflineFallback and (AErrorMsg <> '') then
    EmitMessage(_T('dialogs.ai_error',
      'Failed to connect to Gemini API. Switching to offline fallback mode.'), False);

  // Brief settle beat before resuming timer in gsWaitingAnswer
  FStateElapsed := 0.0;
  FLifelineHoldDuration := 0.35;
end;

procedure TGameEngine.HandleCustomPackAIResult(const AQuestions: TQuestionArray;
  const AErrorMsg: string);
var
  I: Integer;
begin
  if FCustomPackToken <> FAsyncToken then
    Exit;

  FIsGeneratingCustomPack := False;

  if (Length(AQuestions) = 0) or (AErrorMsg <> '') then
  begin
    EmitMessage('Custom AI Pack failed: ' + AErrorMsg, True);
    Exit;
  end;

  // Assign synthetic negative IDs so exclusion logic works cleanly
  FCustomQueue := AQuestions;
  for I := 0 to High(FCustomQueue) do
    FCustomQueue[I].ID := -(I + 1);

  StartNewGame(gmCustomAI, FPlayerName);
end;

procedure TGameEngine.EvaluateLockedAnswer;
var
  Trans: TQuestionTranslation;
begin
  FLastAnswerCorrect := (FSelectedOption = FCurrentQuestion.CorrectOption);

  if FLastAnswerCorrect then
  begin
    FScore.RecordCorrectAnswer(FQuestionActiveTimeSec);
    Audio.PlaySFX(sfxCorrect);

    Trans := GetActiveTranslation;
    FFactCardVisible := FShowFactCardDefault and (Trim(Trans.Explanation) <> '');

    if FScore.JustUnlockedSafeHaven then
      UpdateHostCommentary('SAFE_HAVEN')
    else if FQuestionActiveTimeSec <= 6.0 then
      UpdateHostCommentary('CORRECT_FAST')
    else
      UpdateHostCommentary('CORRECT');
  end
  else
  begin
    FEndReason := gerWrongAnswer;
    FScore.RecordFailedAnswer(FQuestionActiveTimeSec);
    Audio.PlaySFX(sfxWrong);
    FFactCardVisible := False;
    UpdateHostCommentary('WRONG');
  end;

  SetState(gsRevealResult);

  if Assigned(FOnAnswerEvaluated) then
    FOnAnswerEvaluated(FLastAnswerCorrect, FCurrentQuestion.CorrectOption, FSelectedOption);
end;

procedure TGameEngine.HandleTimeUp;
begin
  FPendingOption := aoNone;
  FHoveredOption := aoNone;
  FSelectedOption := aoNone;
  FLastAnswerCorrect := False;
  FEndReason := gerTimeUp;

  FScore.RecordFailedAnswer(FTimeLimitSec);
  Audio.PlaySFX(sfxWrong);
  FFactCardVisible := False;
  UpdateHostCommentary('TIME_UP');

  SetState(gsRevealResult);

  if Assigned(FOnAnswerEvaluated) then
    FOnAnswerEvaluated(False, FCurrentQuestion.CorrectOption, aoNone);
end;

procedure TGameEngine.ToggleFactCard;
var
  Trans: TQuestionTranslation;
begin
  if not CanToggleFactCard then
    Exit;

  Trans := GetActiveTranslation;
  if Trim(Trans.Explanation) <> '' then
    FFactCardVisible := not FFactCardVisible;
end;

procedure TGameEngine.ProceedAfterReveal;
begin
  if FState <> gsRevealResult then
    Exit;

  if FStateElapsed < REVEAL_MIN_HOLD_SEC then
    Exit;

  FFactCardVisible := False;

  if FLastAnswerCorrect then
  begin
    if FScore.IsSessionVictory then
    begin
      FinalizeSession(gerVictory);
      Exit;
    end;

    if FScore.AdvanceToNextQuestion and LoadQuestionForCurrentStep(0) then
      BeginQuestionPresentation
    else
      FinalizeSession(gerVictory);
  end
  else
  begin
    if FEndReason = gerNone then
      FEndReason := gerWrongAnswer;
    FinalizeSession(FEndReason);
  end;
end;

function TGameEngine.WalkAway: Boolean;
begin
  Result := False;
  if not CanWalkAway then
    Exit;

  InvalidatePendingAsync;
  Audio.SetDucking(False, 200);
  FinalizeSession(gerWalkAway);
  Result := True;
end;

procedure TGameEngine.FinalizeSession(AReason: TGameEndReason);
begin
  FEndReason := AReason;
  FFinalPrize := FScore.CalculateFinalPrize(AReason);

  if not FSessionSaved then
  begin
    HistoryRepo.RecordSession(
      FPlayerName,
      FGameMode,
      FScore.HighestLevelCleared,
      FFinalPrize,
      FLifelines.State
    );
    FSessionSaved := True;
  end;

  if AReason = gerVictory then
  begin
    UpdateHostCommentary('VICTORY');
    Audio.PlaySFX(sfxCorrect);
    SetState(gsVictory);
  end
  else
  begin
    Audio.StopBGM(600);
    SetState(gsGameOver);
  end;
end;

procedure TGameEngine.UpdateHostCommentary(const AEventTag: string);
begin
  if AEventTag = 'INTRO' then
  begin
    if FScore.CurrentLevel = MAX_LEVELS then
      FHostCommentary := 'This is it—the Grand Prize question for Rp 1.000.000.000!'
    else if FScore.IsCurrentLevelSafeHaven then
      FHostCommentary := Format('Level %d Safe Haven milestone! Lock this in to secure %s.',
        [FScore.CurrentLevel, FScore.FormatTargetPrize(FCurrencySymbol)])
    else
      FHostCommentary := Format('Level %d for %s. Take your time and read carefully.',
        [FScore.CurrentLevel, FScore.FormatTargetPrize(FCurrencySymbol)]);
  end
  else if AEventTag = 'PENDING' then
    FHostCommentary := Format('Option %s selected. Click again or press Enter to lock your Final Answer.',
      [AnswerOptionToChar(FPendingOption)])
  else if AEventTag = 'LOCKED' then
    FHostCommentary := Format('Option %s is locked in! Let us see if it is right...',
      [AnswerOptionToChar(FSelectedOption)])
  else if AEventTag = 'SAFE_HAVEN' then
    FHostCommentary := Format('Safe Haven unlocked! You are guaranteed at least %s!',
      [FScore.FormatSafeHavenPrize(FCurrencySymbol)])
  else if AEventTag = 'CORRECT_FAST' then
    FHostCommentary := 'Lightning-fast and spot on! Pure confidence!'
  else if AEventTag = 'CORRECT' then
    FHostCommentary := 'Correct! Climbing higher on the Millionaire ladder!'
  else if AEventTag = 'WRONG' then
    FHostCommentary := Format('Oh no! The correct answer was %s.',
      [AnswerOptionToChar(FCurrentQuestion.CorrectOption)])
  else if AEventTag = 'TIME_UP' then
    FHostCommentary := Format('Time is up! The correct answer was %s.',
      [AnswerOptionToChar(FCurrentQuestion.CorrectOption)])
  else if AEventTag = 'LIFELINE_5050' then
    FHostCommentary := 'Computer, please remove two incorrect answers!'
  else if AEventTag = 'LIFELINE_AUDIENCE' then
    FHostCommentary := 'Studio audience, cast your votes now!'
  else if AEventTag = 'LIFELINE_PHONE' then
    FHostCommentary := 'Dialing your friend via Gemini AI...'
  else if AEventTag = 'LIFELINE_SWITCH' then
    FHostCommentary := 'Fresh question coming up at the same prize tier!'
  else if AEventTag = 'VICTORY' then
    FHostCommentary := 'UNBELIEVABLE! You conquered all 10 levels and won the Grand Prize!';
end;

function TGameEngine.GetActiveTranslation: TQuestionTranslation;
begin
  Result := GetQuestionTranslation(FCurrentQuestion, Loc.LangCode);
end;

function TGameEngine.GetOptionVisualState(AOpt: TValidAnswerOption): TOptionVisualState;
var
  BlinkOn: Boolean;
begin
  if FLifelines.IsOptionEliminated(AOpt) then
  begin
    Result := osEliminated;
    Exit;
  end;

  case FState of
    gsAnswerLocked:
      begin
        if FSelectedOption = AOpt then
          Result := osSelectedLocked
        else
          Result := osNormal;
      end;

    gsRevealResult, gsGameOver, gsVictory:
      begin
        BlinkOn := (Trunc(FStateElapsed / BLINK_HALF_PERIOD_SEC) mod 2) = 0;

        if AOpt = FCurrentQuestion.CorrectOption then
        begin
          // Blink green during reveal, then hold solid green
          if (FState = gsRevealResult) and (FStateElapsed < 1.5) and (not BlinkOn) then
            Result := osNormal
          else
            Result := osCorrect;
        end
        else if (not FLastAnswerCorrect) and (FSelectedOption = AOpt) then
          Result := osWrong
        else
          Result := osNormal;
      end;

    gsWaitingAnswer:
      begin
        if FPendingOption = AOpt then
          Result := osSelectedLocked
        else if FHoveredOption = AOpt then
          Result := osHover
        else
          Result := osNormal;
      end;
  else
    Result := osNormal;
  end;
end;

function TGameEngine.IsTimerWarning: Boolean;
begin
  Result := (FState = gsWaitingAnswer) and (FTimeRemaining <= TIMER_WARNING_SEC);
end;

function TGameEngine.CanWalkAway: Boolean;
begin
  Result := (FState = gsWaitingAnswer) and (FScore.CurrentPrize > 0);
end;

function TGameEngine.CanToggleFactCard: Boolean;
begin
  Result := FHasQuestion and (FState in [gsRevealResult, gsGameOver, gsVictory]);
end;

function TGameEngine.GetTimerProgress: Double;
begin
  if FTimeLimitSec <= 0.0 then
    Result := 0.0
  else
  begin
    Result := FTimeRemaining / FTimeLimitSec;
    if Result < 0.0 then
      Result := 0.0
    else if Result > 1.0 then
      Result := 1.0;
  end;
end;

function TGameEngine.GetIntroRevealProgress: Double;
begin
  if FState <> gsQuestionIntro then
    Result := 1.0
  else if INTRO_ANIM_DURATION <= 0.0 then
    Result := 1.0
  else
  begin
    Result := FStateElapsed / INTRO_ANIM_DURATION;
    if Result > 1.0 then
      Result := 1.0;
  end;
end;

end.

