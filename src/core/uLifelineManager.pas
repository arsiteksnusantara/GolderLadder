unit uLifelineManager;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  Math,
  uGameTypes;

type
  { TLifelineManager
    Pure-Pascal controller managing all player lifelines:
      - 50:50 elimination
      - Ask the Audience (asymmetric trap modeling, 50:50 renormalization,
        and Largest Remainder 100% conservation)
      - Phone a Friend (level-calibrated probability table with 50:50 risk reduction)
      - Switch Question }
  TLifelineManager = class
  private
    FState: TLifelineState;
    class function ClampDouble(AVal, AMin, AMax: Double): Double; inline;
    class procedure RoundWithLargestRemainder(
      const ARaw: array of Double;
      const AActive: array of Boolean;
      out APercentages: array of Integer
    );
    procedure RenormalizeActiveAudiencePoll;
  public
    constructor Create;

    // Resets all lifelines (used flags + overlays) for a new game session
    procedure ResetSession;

    // Clears per-question overlays & 50:50 eliminations while preserving used flags
    procedure ResetForNewQuestion;

    // State inspection helpers
    function IsAvailable(ALifeline: TLifelineType): Boolean; inline;
    function IsUsed(ALifeline: TLifelineType): Boolean; inline;
    function IsOptionEliminated(AOpt: TAnswerOption): Boolean; inline;
    function IsFiftyFiftyActiveOnQuestion: Boolean;
    function CountRemainingOptions: Integer;
    function CountRemainingLifelines: Integer;

    // 50:50 Lifeline: eliminates 2 random wrong options on the current question
    function UseFiftyFifty(const AQuestion: TQuestionRecord): Boolean;

    // Ask the Audience Lifeline: generates calibrated studio poll percentages
    function UseAskAudience(const AQuestion: TQuestionRecord): Boolean;

    // Phone a Friend Lifeline: determines engine-controlled directive and enters loading state
    function BeginPhoneFriend(const AQuestion: TQuestionRecord;
      out ADirective: TPhoneDirective): Boolean;

    // Stores completed Gemini AI / offline fallback dialogue into active lifeline state
    procedure CompletePhoneFriend(const AResult: TPhoneFriendResult);

    // Switch Question Lifeline: consumes lifeline (revertible if DB has no alternate question)
    function ConsumeSwitchQuestion: Boolean;
    procedure RevertSwitchQuestion;

    // Deterministic probability & simulation utilities (also exposed for FPCUnit tests)
    class procedure GetPhoneProbabilities(ALevel: Integer; AFiftyFiftyActive: Boolean;
      out AConfidentCorrect, AHesitantCorrect, APlausibleWrong: Double);
    class function DeterminePhoneDirective(ALevel: Integer;
      AFiftyFiftyActive: Boolean): TPhoneDirective;
    class function SimulateAudiencePoll(ALevel: Integer;
      ACorrectOption: TValidAnswerOption;
      const AEliminated: array of Boolean): TAudiencePollResult;

    property State: TLifelineState read FState;
  end;

implementation

const
  // Blueprint Section 7.B: Base Phone a Friend calibration table (Levels 1..10)
  // Columns: [0] = CONFIDENT_CORRECT, [1] = HESITANT_CORRECT, [2] = PLAUSIBLE_WRONG
  PHONE_BASE_PROB: array[MIN_LEVEL..MAX_LEVELS, 0..2] of Double = (
    (90.0,  6.0,  4.0),  // Level 1  (96% accuracy)
    (84.0, 10.0,  6.0),  // Level 2  (94% accuracy)
    (76.0, 15.0,  9.0),  // Level 3  (91% accuracy)
    (67.0, 20.0, 13.0),  // Level 4  (87% accuracy)
    (57.0, 25.0, 18.0),  // Level 5  (82% accuracy)
    (47.0, 30.0, 23.0),  // Level 6  (77% accuracy)
    (37.0, 34.0, 29.0),  // Level 7  (71% accuracy)
    (28.0, 37.0, 35.0),  // Level 8  (65% accuracy)
    (20.0, 40.0, 40.0),  // Level 9  (60% accuracy)
    (15.0, 40.0, 45.0)   // Level 10 (55% accuracy)
  );

  // Risk reduction factor applied to PLAUSIBLE_WRONG when 50:50 is active
  FIFTY_FIFTY_RISK_LAMBDA = 0.55;
  SHIFT_TO_HESITANT_RATIO = 0.60;
  SHIFT_TO_CONFIDENT_RATIO = 0.40;

{ TLifelineManager }

constructor TLifelineManager.Create;
begin
  inherited Create;
  ResetSession;
end;

class function TLifelineManager.ClampDouble(AVal, AMin, AMax: Double): Double;
begin
  if AVal < AMin then
    Result := AMin
  else if AVal > AMax then
    Result := AMax
  else
    Result := AVal;
end;

class procedure TLifelineManager.RoundWithLargestRemainder(
  const ARaw: array of Double;
  const AActive: array of Boolean;
  out APercentages: array of Integer);
var
  I, BestIdx, SumFloors, Deficit, Count: Integer;
  Rem: array[0..3] of Double;
  BestRem: Double;
begin
  Count := Length(ARaw);
  SumFloors := 0;

  for I := 0 to Count - 1 do
  begin
    if AActive[I] then
    begin
      APercentages[I] := Trunc(ARaw[I]);
      if APercentages[I] < 0 then
        APercentages[I] := 0;
      Rem[I] := ARaw[I] - APercentages[I];
      Inc(SumFloors, APercentages[I]);
    end
    else
    begin
      APercentages[I] := 0;
      Rem[I] := -1.0;
    end;
  end;

  Deficit := 100 - SumFloors;

  // Distribute remaining percentage points to options with largest fractional remainders
  while Deficit > 0 do
  begin
    BestIdx := -1;
    BestRem := -1.0;
    for I := 0 to Count - 1 do
    begin
      if AActive[I] and (Rem[I] > BestRem) then
      begin
        BestRem := Rem[I];
        BestIdx := I;
      end;
    end;

    if BestIdx < 0 then
      Break;

    Inc(APercentages[BestIdx]);
    Rem[BestIdx] := -1.0;
    Dec(Deficit);
  end;

  // Guard against floating-point overshoot
  while Deficit < 0 do
  begin
    BestIdx := -1;
    BestRem := 2.0;
    for I := 0 to Count - 1 do
    begin
      if AActive[I] and (APercentages[I] > 0) and (Rem[I] >= 0.0) and (Rem[I] < BestRem) then
      begin
        BestRem := Rem[I];
        BestIdx := I;
      end;
    end;

    if BestIdx < 0 then
      Break;

    Dec(APercentages[BestIdx]);
    Rem[BestIdx] := 2.0;
    Inc(Deficit);
  end;
end;

procedure TLifelineManager.ResetSession;
begin
  ClearLifelineState(FState);
end;

procedure TLifelineManager.ResetForNewQuestion;
var
  Opt: TValidAnswerOption;
begin
  for Opt := aoA to aoD do
    FState.Eliminated[Opt] := False;

  FState.AudiencePoll := Default(TAudiencePollResult);
  FState.PhoneFriend := Default(TPhoneFriendResult);
end;

function TLifelineManager.IsAvailable(ALifeline: TLifelineType): Boolean;
begin
  Result := not FState.Used[ALifeline];
end;

function TLifelineManager.IsUsed(ALifeline: TLifelineType): Boolean;
begin
  Result := FState.Used[ALifeline];
end;

function TLifelineManager.IsOptionEliminated(AOpt: TAnswerOption): Boolean;
begin
  if AOpt in [aoA..aoD] then
    Result := FState.Eliminated[TValidAnswerOption(AOpt)]
  else
    Result := False;
end;

function TLifelineManager.IsFiftyFiftyActiveOnQuestion: Boolean;
var
  Opt: TValidAnswerOption;
begin
  Result := False;
  for Opt := aoA to aoD do
    if FState.Eliminated[Opt] then
      Exit(True);
end;

function TLifelineManager.CountRemainingOptions: Integer;
var
  Opt: TValidAnswerOption;
begin
  Result := 0;
  for Opt := aoA to aoD do
    if not FState.Eliminated[Opt] then
      Inc(Result);
end;

function TLifelineManager.CountRemainingLifelines: Integer;
var
  LT: TLifelineType;
begin
  Result := 0;
  for LT := Low(TLifelineType) to High(TLifelineType) do
    if not FState.Used[LT] then
      Inc(Result);
end;

procedure TLifelineManager.RenormalizeActiveAudiencePoll;
var
  Raw: array[0..3] of Double;
  Active: array[0..3] of Boolean;
  Rounded: array[0..3] of Integer;
  Opt: TValidAnswerOption;
  Idx, ActiveCount: Integer;
  TotalActive: Double;
begin
  if not FState.AudiencePoll.Active then
    Exit;

  TotalActive := 0.0;
  ActiveCount := 0;

  for Opt := aoA to aoD do
  begin
    Idx := Ord(Opt) - Ord(aoA);
    Active[Idx] := not FState.Eliminated[Opt];
    if Active[Idx] then
    begin
      Raw[Idx] := FState.AudiencePoll.Percentages[Opt];
      TotalActive := TotalActive + Raw[Idx];
      Inc(ActiveCount);
    end
    else
      Raw[Idx] := 0.0;
  end;

  if ActiveCount <= 0 then
    Exit;

  if TotalActive > 0.0001 then
  begin
    for Idx := 0 to 3 do
      if Active[Idx] then
        Raw[Idx] := (Raw[Idx] / TotalActive) * 100.0;
  end
  else
  begin
    for Idx := 0 to 3 do
      if Active[Idx] then
        Raw[Idx] := 100.0 / ActiveCount;
  end;

  RoundWithLargestRemainder(Raw, Active, Rounded);

  for Opt := aoA to aoD do
    FState.AudiencePoll.Percentages[Opt] := Rounded[Ord(Opt) - Ord(aoA)];
end;

function TLifelineManager.UseFiftyFifty(const AQuestion: TQuestionRecord): Boolean;
var
  Wrongs: array[0..2] of TValidAnswerOption;
  Opt, Temp: TValidAnswerOption;
  Cnt, I, SwapIdx: Integer;
begin
  Result := False;
  if FState.Used[ltFiftyFifty] then
    Exit;

  Cnt := 0;
  for Opt := aoA to aoD do
    if Opt <> AQuestion.CorrectOption then
    begin
      Wrongs[Cnt] := Opt;
      Inc(Cnt);
    end;

  if Cnt < 2 then
    Exit;

  // Fisher-Yates shuffle on the 3 wrong options
  for I := Cnt - 1 downto 1 do
  begin
    SwapIdx := Random(I + 1);
    Temp := Wrongs[I];
    Wrongs[I] := Wrongs[SwapIdx];
    Wrongs[SwapIdx] := Temp;
  end;

  FState.Eliminated[Wrongs[0]] := True;
  FState.Eliminated[Wrongs[1]] := True;
  FState.Used[ltFiftyFifty] := True;

  // If Ask the Audience was already triggered on this question, keep chart consistent
  if FState.AudiencePoll.Active then
    RenormalizeActiveAudiencePoll;

  Result := True;
end;

class function TLifelineManager.SimulateAudiencePoll(ALevel: Integer;
  ACorrectOption: TValidAnswerOption;
  const AEliminated: array of Boolean): TAudiencePollResult;
var
  Lvl, I, SwapIdx, Idx, WrongCnt, ActiveCount: Integer;
  Mu, Sigma, Eps, Pc, RemMass, D1Share, D2Share, Rem23, TotalActive: Double;
  Wrongs: array[0..2] of TValidAnswerOption;
  Opt, Temp: TValidAnswerOption;
  Raw: array[0..3] of Double;
  Active: array[0..3] of Boolean;
  Rounded: array[0..3] of Integer;
begin
  Result := Default(TAudiencePollResult);
  Result.Active := True;

  Lvl := ALevel;
  if Lvl < MIN_LEVEL then Lvl := MIN_LEVEL;
  if Lvl > MAX_LEVELS then Lvl := MAX_LEVELS;

  // 1. Blueprint Section 7.A: Correct answer vote mass Pc
  Mu := 88.0 - 5.2 * (Lvl - 1);
  Sigma := 4.0 + 1.2 * (Lvl - 1);
  Eps := (Random * 2.0 - 1.0) * Sigma;
  Pc := ClampDouble(Mu + Eps, 20.0, 95.0);
  RemMass := 100.0 - Pc;

  // 2. Trap Modeling: shuffle wrong options into Primary Distractor (D1), D2, D3
  WrongCnt := 0;
  for Opt := aoA to aoD do
    if Opt <> ACorrectOption then
    begin
      Wrongs[WrongCnt] := Opt;
      Inc(WrongCnt);
    end;

  for I := WrongCnt - 1 downto 1 do
  begin
    SwapIdx := Random(I + 1);
    Temp := Wrongs[I];
    Wrongs[I] := Wrongs[SwapIdx];
    Wrongs[SwapIdx] := Temp;
  end;

  // Primary distractor absorbs 45%-65% of remaining mass R
  D1Share := 0.45 + Random * 0.20;
  Raw[Ord(ACorrectOption) - Ord(aoA)] := Pc;
  Raw[Ord(Wrongs[0]) - Ord(aoA)] := RemMass * D1Share;

  // Split remaining mass unevenly between D2 and D3 (55%-85% vs 15%-45%)
  Rem23 := RemMass - Raw[Ord(Wrongs[0]) - Ord(aoA)];
  D2Share := 0.55 + Random * 0.30;
  Raw[Ord(Wrongs[1]) - Ord(aoA)] := Rem23 * D2Share;
  Raw[Ord(Wrongs[2]) - Ord(aoA)] := Rem23 - Raw[Ord(Wrongs[1]) - Ord(aoA)];

  // 3. Apply 50:50 elimination mask and proportional renormalization if active
  TotalActive := 0.0;
  ActiveCount := 0;
  for I := 0 to 3 do
  begin
    Active[I] := (I > High(AEliminated)) or (not AEliminated[I]);
    if Active[I] then
    begin
      TotalActive := TotalActive + Raw[I];
      Inc(ActiveCount);
    end
    else
      Raw[I] := 0.0;
  end;

  if (ActiveCount < 4) and (TotalActive > 0.0001) then
  begin
    for I := 0 to 3 do
      if Active[I] then
        Raw[I] := (Raw[I] / TotalActive) * 100.0;
  end;

  // 4. Conserve exact 100% total using Largest Remainder Method
  RoundWithLargestRemainder(Raw, Active, Rounded);

  for Opt := aoA to aoD do
  begin
    Idx := Ord(Opt) - Ord(aoA);
    Result.Percentages[Opt] := Rounded[Idx];
  end;
end;

function TLifelineManager.UseAskAudience(const AQuestion: TQuestionRecord): Boolean;
var
  ElimMask: array[0..3] of Boolean;
  Opt: TValidAnswerOption;
begin
  Result := False;
  if FState.Used[ltAskAudience] then
    Exit;

  for Opt := aoA to aoD do
    ElimMask[Ord(Opt) - Ord(aoA)] := FState.Eliminated[Opt];

  FState.AudiencePoll := SimulateAudiencePoll(
    AQuestion.Level, AQuestion.CorrectOption, ElimMask
  );
  FState.Used[ltAskAudience] := True;
  Result := True;
end;

class procedure TLifelineManager.GetPhoneProbabilities(ALevel: Integer;
  AFiftyFiftyActive: Boolean;
  out AConfidentCorrect, AHesitantCorrect, APlausibleWrong: Double);
var
  Lvl: Integer;
  ReducedWrong, SavedMass: Double;
begin
  Lvl := ALevel;
  if Lvl < MIN_LEVEL then Lvl := MIN_LEVEL;
  if Lvl > MAX_LEVELS then Lvl := MAX_LEVELS;

  AConfidentCorrect := PHONE_BASE_PROB[Lvl, 0];
  AHesitantCorrect  := PHONE_BASE_PROB[Lvl, 1];
  APlausibleWrong   := PHONE_BASE_PROB[Lvl, 2];

  // Blueprint Section 7.B: Risk reduction after 50:50
  if AFiftyFiftyActive then
  begin
    ReducedWrong := APlausibleWrong * FIFTY_FIFTY_RISK_LAMBDA;
    SavedMass := APlausibleWrong - ReducedWrong;
    APlausibleWrong := ReducedWrong;
    AHesitantCorrect := AHesitantCorrect + (SavedMass * SHIFT_TO_HESITANT_RATIO);
    AConfidentCorrect := AConfidentCorrect + (SavedMass * SHIFT_TO_CONFIDENT_RATIO);
  end;
end;

class function TLifelineManager.DeterminePhoneDirective(ALevel: Integer;
  AFiftyFiftyActive: Boolean): TPhoneDirective;
var
  PCC, PHC, PPW, Roll: Double;
begin
  GetPhoneProbabilities(ALevel, AFiftyFiftyActive, PCC, PHC, PPW);

  Roll := Random * 100.0;
  if Roll < PCC then
    Result := pdConfidentCorrect
  else if Roll < (PCC + PHC) then
    Result := pdHesitantCorrect
  else
    Result := pdPlausibleWrong;
end;

function TLifelineManager.BeginPhoneFriend(const AQuestion: TQuestionRecord;
  out ADirective: TPhoneDirective): Boolean;
begin
  Result := False;
  ADirective := pdHesitantCorrect;

  if FState.Used[ltPhoneFriend] then
    Exit;

  ADirective := DeterminePhoneDirective(
    AQuestion.Level, IsFiftyFiftyActiveOnQuestion
  );

  FState.Used[ltPhoneFriend] := True;
  FState.PhoneFriend := Default(TPhoneFriendResult);
  FState.PhoneFriend.Active := True;
  FState.PhoneFriend.IsLoading := True;
  FState.PhoneFriend.Directive := ADirective;
  Result := True;
end;

procedure TLifelineManager.CompletePhoneFriend(const AResult: TPhoneFriendResult);
begin
  FState.PhoneFriend := AResult;
  FState.PhoneFriend.Active := True;
  FState.PhoneFriend.IsLoading := False;
end;

function TLifelineManager.ConsumeSwitchQuestion: Boolean;
begin
  Result := False;
  if FState.Used[ltSwitchQuestion] then
    Exit;

  FState.Used[ltSwitchQuestion] := True;
  Result := True;
end;

procedure TLifelineManager.RevertSwitchQuestion;
begin
  FState.Used[ltSwitchQuestion] := False;
end;

end.

