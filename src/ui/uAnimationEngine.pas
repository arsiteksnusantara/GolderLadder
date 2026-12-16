unit uAnimationEngine;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  Math,
  BGRABitmapTypes,
  uGameTypes;

const
  MAX_CELEBRATION_PARTICLES = 96;

type
  // Standard easing curves for delta-time tweening
  TEasingType = (
    etLinear,
    etEaseOutQuad,
    etEaseInOutQuad,
    etEaseOutCubic,
    etEaseOutBack
  );

  // Lightweight value tween record (zero heap allocations)
  TTweenValue = record
    Active: Boolean;
    StartVal: Single;
    EndVal: Single;
    CurrentVal: Single;
    Elapsed: Single;
    Duration: Single;
    Delay: Single;
    Easing: TEasingType;
  end;

  // Celebration confetti / golden spark particle for Victory & Safe Haven bursts
  TCelebrationParticle = record
    Active: Boolean;
    X, Y: Single;
    VX, VY: Single;
    Size: Single;
    Rotation: Single;
    RotSpeed: Single;
    Life: Single;
    MaxLife: Single;
    Color: TBGRAPixel;
  end;

  { TAnimationEngine
    Delta-time animation controller for 60 FPS BGRABitmap rendering.
    Manages studio spotlight sweeps, UI glow pulses, staggered question/option
    entrances, smooth audience bar charts, Phone AI typewriter dialogue,
    warning vignette pulsing, and fixed-pool celebration particles. }
  TAnimationEngine = class
  private
    // Global monotonic timers & ambient oscillators
    FGlobalTime: Double;
    FSpotlightPhase: Single;
    FPulseAlpha: Single;          // 0.0..1.0 smooth sine glow pulse
    FWarningPulseAlpha: Single;   // 0.0..1.0 red vignette pulse during last 10s
    FWarningIntensity: Single;    // Smoothly ramped 0.0..1.0

    // Staggered question & option entrance tweens (0.0..1.0)
    FQuestionIntroTween: TTweenValue;
    FOptionIntroTweens: array[TValidAnswerOption] of TTweenValue;
    FHoverAlphas: array[TValidAnswerOption] of Single;

    // Ask the Audience animated bar values (0..100%)
    FAudienceBarTweens: array[TValidAnswerOption] of TTweenValue;

    // Phone a Friend typewriter dialogue reveal
    FPhoneTypingActive: Boolean;
    FPhoneCharAccumulator: Single;
    FPhoneCharsPerSec: Single;
    FPhoneVisibleChars: Integer;
    FPhoneTargetLength: Integer;

    // Fixed-pool particle array (zero per-frame heap allocations)
    FParticles: array[0..MAX_CELEBRATION_PARTICLES - 1] of TCelebrationParticle;
    FActiveParticleCount: Integer;

    procedure UpdateTween(var ATween: TTweenValue; ADelta: Single); inline;
    procedure UpdateParticles(ADelta: Single);
  public
    constructor Create;

    // Static easing math helpers
    class function EvaluateEasing(T: Single; AEasing: TEasingType): Single;
    class function Lerp(A, B, T: Single): Single; inline;
    class function Clamp01(AVal: Single): Single; inline;

    // Resets all active transient animations (called on menu/new game)
    procedure ResetAll;

    // Advances all tweens, ambient oscillators, typewriter, and particles
    procedure Update(ADeltaSec: Double; AWarningActive: Boolean;
      AHoveredOption: TAnswerOption);

    // Trigger staggered entrance animation for new question & options A-D
    procedure StartQuestionIntro;

    // Trigger rising bar chart animation for Ask the Audience poll
    procedure StartAudiencePollAnim(const APoll: TAudiencePollResult);
    procedure ResetAudiencePollAnim;

    // Trigger typewriter text reveal for Phone a Friend dialogue
    procedure StartPhoneTypewriter(const AFullText: string; ACharsPerSec: Single = 52.0);
    procedure CompletePhoneTypewriter;
    function GetVisiblePhoneText(const AFullText: string): string;

    // Spawns celebration particle burst (Gold/Cyan/Amber sparks)
    procedure SpawnCelebrationBurst(ACenterX, ACenterY: Single; ACount: Integer = 48;
      AIsGrandVictory: Boolean = False);
    procedure ClearParticles;

    // Fast read-only accessors for uGameRenderer
    function GetQuestionIntroProgress: Single; inline;
    function GetOptionIntroProgress(AOpt: TValidAnswerOption): Single; inline;
    function GetOptionHoverAlpha(AOpt: TValidAnswerOption): Single; inline;
    function GetAudienceBarValue(AOpt: TValidAnswerOption): Single; inline;
    function GetParticle(AIndex: Integer): TCelebrationParticle; inline;

    property GlobalTime: Double read FGlobalTime;
    property SpotlightPhase: Single read FSpotlightPhase;
    property PulseAlpha: Single read FPulseAlpha;
    property WarningVignetteAlpha: Single read FWarningPulseAlpha;
    property ActiveParticleCount: Integer read FActiveParticleCount;
    property PhoneTypingActive: Boolean read FPhoneTypingActive;
  end;

implementation

const
  GOLD_PALETTE: array[0..4] of TBGRAPixel = (
    (Blue: 58;  Green: 196; Red: 255; Alpha: 255), // Bright Gold
    (Blue: 120; Green: 224; Red: 255; Alpha: 255), // Warm Champagne
    (Blue: 245; Green: 205; Red: 85;  Alpha: 255), // Studio Cyan
    (Blue: 90;  Green: 235; Red: 110; Alpha: 255), // Safe Haven Emerald
    (Blue: 255; Green: 255; Red: 255; Alpha: 255)  // Crisp White Spark
  );

{ TAnimationEngine }

constructor TAnimationEngine.Create;
begin
  inherited Create;
  FPhoneCharsPerSec := 52.0;
  ResetAll;
end;

class function TAnimationEngine.Clamp01(AVal: Single): Single;
begin
  if AVal < 0.0 then
    Result := 0.0
  else if AVal > 1.0 then
    Result := 1.0
  else
    Result := AVal;
end;

class function TAnimationEngine.Lerp(A, B, T: Single): Single;
begin
  Result := A + (B - A) * T;
end;

class function TAnimationEngine.EvaluateEasing(T: Single; AEasing: TEasingType): Single;
const
  C1 = 1.70158;
  C3 = C1 + 1.0;
var
  U, Inv: Single;
begin
  U := Clamp01(T);
  case AEasing of
    etLinear:
      Result := U;

    etEaseOutQuad:
      begin
        Inv := 1.0 - U;
        Result := 1.0 - (Inv * Inv);
      end;

    etEaseInOutQuad:
      begin
        if U < 0.5 then
          Result := 2.0 * U * U
        else
        begin
          Inv := -2.0 * U + 2.0;
          Result := 1.0 - (Inv * Inv) * 0.5;
        end;
      end;

    etEaseOutCubic:
      begin
        Inv := 1.0 - U;
        Result := 1.0 - (Inv * Inv * Inv);
      end;

    etEaseOutBack:
      begin
        Inv := U - 1.0;
        Result := 1.0 + C3 * (Inv * Inv * Inv) + C1 * (Inv * Inv);
      end;
  else
    Result := U;
  end;
end;

procedure TAnimationEngine.ResetAll;
var
  Opt: TValidAnswerOption;
begin
  FGlobalTime := 0.0;
  FSpotlightPhase := 0.0;
  FPulseAlpha := 0.5;
  FWarningPulseAlpha := 0.0;
  FWarningIntensity := 0.0;

  FQuestionIntroTween := Default(TTweenValue);
  FQuestionIntroTween.CurrentVal := 1.0;

  for Opt := aoA to aoD do
  begin
    FOptionIntroTweens[Opt] := Default(TTweenValue);
    FOptionIntroTweens[Opt].CurrentVal := 1.0;
    FHoverAlphas[Opt] := 0.0;

    FAudienceBarTweens[Opt] := Default(TTweenValue);
    FAudienceBarTweens[Opt].CurrentVal := 0.0;
  end;

  FPhoneTypingActive := False;
  FPhoneCharAccumulator := 0.0;
  FPhoneVisibleChars := 0;
  FPhoneTargetLength := 0;

  ClearParticles;
end;

procedure TAnimationEngine.UpdateTween(var ATween: TTweenValue; ADelta: Single);
var
  T, Eased: Single;
begin
  if not ATween.Active then
    Exit;

  if ATween.Delay > 0.0 then
  begin
    ATween.Delay := ATween.Delay - ADelta;
    if ATween.Delay > 0.0 then
    begin
      ATween.CurrentVal := ATween.StartVal;
      Exit;
    end;
    // Carry leftover delta past delay boundary
    ADelta := -ATween.Delay;
    ATween.Delay := 0.0;
  end;

  ATween.Elapsed := ATween.Elapsed + ADelta;
  if (ATween.Duration <= 0.0001) or (ATween.Elapsed >= ATween.Duration) then
  begin
    ATween.CurrentVal := ATween.EndVal;
    ATween.Active := False;
  end
  else
  begin
    T := ATween.Elapsed / ATween.Duration;
    Eased := EvaluateEasing(T, ATween.Easing);
    ATween.CurrentVal := Lerp(ATween.StartVal, ATween.EndVal, Eased);
  end;
end;

procedure TAnimationEngine.Update(ADeltaSec: Double; AWarningActive: Boolean;
  AHoveredOption: TAnswerOption);
var
  Delta, TargetHover: Single;
  Opt: TValidAnswerOption;
begin
  Delta := ADeltaSec;
  if Delta < 0.0 then
    Delta := 0.0
  else if Delta > 0.1 then
    Delta := 0.1;

  FGlobalTime := FGlobalTime + Delta;

  // Ambient studio spotlight sweep & UI glow pulse
  FSpotlightPhase := Single(Frac(FGlobalTime * 0.085)) * 2.0 * Pi;
  FPulseAlpha := 0.5 + 0.5 * Sin(Single(FGlobalTime) * 3.2);

  // Smoothly ramp red vignette warning intensity during the final 10 seconds
  if AWarningActive then
    FWarningIntensity := Clamp01(FWarningIntensity + Delta * 3.5)
  else
    FWarningIntensity := Clamp01(FWarningIntensity - Delta * 4.0);

  if FWarningIntensity > 0.001 then
    FWarningPulseAlpha := FWarningIntensity * (0.45 + 0.55 * (0.5 + 0.5 * Sin(Single(FGlobalTime) * 8.5)))
  else
    FWarningPulseAlpha := 0.0;

  // Update staggered question & options entrance tweens
  UpdateTween(FQuestionIntroTween, Delta);
  for Opt := aoA to aoD do
  begin
    UpdateTween(FOptionIntroTweens[Opt], Delta);
    UpdateTween(FAudienceBarTweens[Opt], Delta);

    // Smooth hover glow fade per hexagonal answer button
    if AHoveredOption = Opt then
      TargetHover := 1.0
    else
      TargetHover := 0.0;

    if FHoverAlphas[Opt] < TargetHover then
    begin
      FHoverAlphas[Opt] := FHoverAlphas[Opt] + Delta * 9.0;
      if FHoverAlphas[Opt] > 1.0 then
        FHoverAlphas[Opt] := 1.0;
    end
    else if FHoverAlphas[Opt] > TargetHover then
    begin
      FHoverAlphas[Opt] := FHoverAlphas[Opt] - Delta * 7.0;
      if FHoverAlphas[Opt] < 0.0 then
        FHoverAlphas[Opt] := 0.0;
    end;
  end;

  // Advance Phone a Friend typewriter text reveal
  if FPhoneTypingActive then
  begin
    FPhoneCharAccumulator := FPhoneCharAccumulator + (FPhoneCharsPerSec * Delta);
    FPhoneVisibleChars := Trunc(FPhoneCharAccumulator);
    if FPhoneVisibleChars >= FPhoneTargetLength then
    begin
      FPhoneVisibleChars := FPhoneTargetLength;
      FPhoneTypingActive := False;
    end;
  end;

  // Advance active celebration particles
  if FActiveParticleCount > 0 then
    UpdateParticles(Delta);
end;

procedure TAnimationEngine.StartQuestionIntro;
var
  Opt: TValidAnswerOption;
  Idx: Integer;
begin
  FQuestionIntroTween.Active := True;
  FQuestionIntroTween.StartVal := 0.0;
  FQuestionIntroTween.EndVal := 1.0;
  FQuestionIntroTween.CurrentVal := 0.0;
  FQuestionIntroTween.Elapsed := 0.0;
  FQuestionIntroTween.Duration := 0.36;
  FQuestionIntroTween.Delay := 0.0;
  FQuestionIntroTween.Easing := etEaseOutCubic;

  for Opt := aoA to aoD do
  begin
    Idx := Ord(Opt) - Ord(aoA);
    FOptionIntroTweens[Opt].Active := True;
    FOptionIntroTweens[Opt].StartVal := 0.0;
    FOptionIntroTweens[Opt].EndVal := 1.0;
    FOptionIntroTweens[Opt].CurrentVal := 0.0;
    FOptionIntroTweens[Opt].Elapsed := 0.0;
    FOptionIntroTweens[Opt].Duration := 0.32;
    FOptionIntroTweens[Opt].Delay := 0.18 + (Idx * 0.11);
    FOptionIntroTweens[Opt].Easing := etEaseOutBack;
    FHoverAlphas[Opt] := 0.0;
  end;

  ResetAudiencePollAnim;
end;

procedure TAnimationEngine.StartAudiencePollAnim(const APoll: TAudiencePollResult);
var
  Opt: TValidAnswerOption;
  Idx: Integer;
begin
  for Opt := aoA to aoD do
  begin
    Idx := Ord(Opt) - Ord(aoA);
    FAudienceBarTweens[Opt].Active := True;
    FAudienceBarTweens[Opt].StartVal := 0.0;
    FAudienceBarTweens[Opt].EndVal := APoll.Percentages[Opt];
    FAudienceBarTweens[Opt].CurrentVal := 0.0;
    FAudienceBarTweens[Opt].Elapsed := 0.0;
    FAudienceBarTweens[Opt].Duration := 0.78;
    FAudienceBarTweens[Opt].Delay := Idx * 0.07;
    FAudienceBarTweens[Opt].Easing := etEaseOutCubic;
  end;
end;

procedure TAnimationEngine.ResetAudiencePollAnim;
var
  Opt: TValidAnswerOption;
begin
  for Opt := aoA to aoD do
  begin
    FAudienceBarTweens[Opt].Active := False;
    FAudienceBarTweens[Opt].StartVal := 0.0;
    FAudienceBarTweens[Opt].EndVal := 0.0;
    FAudienceBarTweens[Opt].CurrentVal := 0.0;
  end;
end;

procedure TAnimationEngine.StartPhoneTypewriter(const AFullText: string;
  ACharsPerSec: Single);
begin
  FPhoneTargetLength := Length(AFullText);
  FPhoneCharsPerSec := ACharsPerSec;
  if FPhoneCharsPerSec < 10.0 then
    FPhoneCharsPerSec := 10.0;

  FPhoneCharAccumulator := 0.0;
  FPhoneVisibleChars := 0;
  FPhoneTypingActive := (FPhoneTargetLength > 0);
end;

procedure TAnimationEngine.CompletePhoneTypewriter;
begin
  FPhoneVisibleChars := FPhoneTargetLength;
  FPhoneTypingActive := False;
end;

function TAnimationEngine.GetVisiblePhoneText(const AFullText: string): string;
var
  SafeLen: Integer;
begin
  if (not FPhoneTypingActive) or (FPhoneVisibleChars >= Length(AFullText)) then
  begin
    Result := AFullText;
    Exit;
  end;

  if FPhoneVisibleChars <= 0 then
  begin
    Result := '';
    Exit;
  end;

  // Avoid slicing in the middle of a multi-byte UTF-8 sequence
  SafeLen := FPhoneVisibleChars;
  while (SafeLen > 0) and ((Ord(AFullText[SafeLen]) and $C0) = $80) do
    Dec(SafeLen);

  Result := Copy(AFullText, 1, SafeLen);
end;

procedure TAnimationEngine.SpawnCelebrationBurst(ACenterX, ACenterY: Single;
  ACount: Integer; AIsGrandVictory: Boolean);
var
  I, Spawned: Integer;
  Angle, Speed: Single;
begin
  Spawned := 0;
  for I := 0 to MAX_CELEBRATION_PARTICLES - 1 do
  begin
    if Spawned >= ACount then
      Break;

    if not FParticles[I].Active then
    begin
      Angle := Random * 2.0 * Pi;
      if AIsGrandVictory then
        Speed := 140.0 + Random * 340.0
      else
        Speed := 90.0 + Random * 220.0;

      FParticles[I].Active := True;
      FParticles[I].X := ACenterX + (Random * 40.0 - 20.0);
      FParticles[I].Y := ACenterY + (Random * 24.0 - 12.0);
      FParticles[I].VX := Cos(Angle) * Speed;
      FParticles[I].VY := Sin(Angle) * Speed - 120.0; // Initial upward fountain lift
      FParticles[I].Size := 4.0 + Random * 6.0;
      FParticles[I].Rotation := Random * 2.0 * Pi;
      FParticles[I].RotSpeed := (Random * 8.0) - 4.0;
      FParticles[I].MaxLife := 1.4 + Random * 1.4;
      FParticles[I].Life := FParticles[I].MaxLife;
      FParticles[I].Color := GOLD_PALETTE[Random(Length(GOLD_PALETTE))];

      Inc(Spawned);
      Inc(FActiveParticleCount);
    end;
  end;
end;

procedure TAnimationEngine.ClearParticles;
var
  I: Integer;
begin
  for I := 0 to MAX_CELEBRATION_PARTICLES - 1 do
    FParticles[I].Active := False;
  FActiveParticleCount := 0;
end;

procedure TAnimationEngine.UpdateParticles(ADelta: Single);
const
  GRAVITY = 380.0;
  DRAG    = 0.985;
var
  I: Integer;
  LifeRatio: Single;
begin
  FActiveParticleCount := 0;
  for I := 0 to MAX_CELEBRATION_PARTICLES - 1 do
  begin
    if not FParticles[I].Active then
      Continue;

    FParticles[I].Life := FParticles[I].Life - ADelta;
    if FParticles[I].Life <= 0.0 then
    begin
      FParticles[I].Active := False;
      Continue;
    end;

    FParticles[I].VY := FParticles[I].VY + (GRAVITY * ADelta);
    FParticles[I].VX := FParticles[I].VX * DRAG;
    FParticles[I].X := FParticles[I].X + (FParticles[I].VX * ADelta);
    FParticles[I].Y := FParticles[I].Y + (FParticles[I].VY * ADelta);
    FParticles[I].Rotation := FParticles[I].Rotation + (FParticles[I].RotSpeed * ADelta);

    LifeRatio := Clamp01(FParticles[I].Life / FParticles[I].MaxLife);
    FParticles[I].Color.Alpha := Byte(Round(LifeRatio * 255.0));

    Inc(FActiveParticleCount);
  end;
end;

function TAnimationEngine.GetQuestionIntroProgress: Single;
begin
  Result := FQuestionIntroTween.CurrentVal;
end;

function TAnimationEngine.GetOptionIntroProgress(AOpt: TValidAnswerOption): Single;
begin
  Result := FOptionIntroTweens[AOpt].CurrentVal;
end;

function TAnimationEngine.GetOptionHoverAlpha(AOpt: TValidAnswerOption): Single;
begin
  Result := FHoverAlphas[AOpt];
end;

function TAnimationEngine.GetAudienceBarValue(AOpt: TValidAnswerOption): Single;
begin
  Result := FAudienceBarTweens[AOpt].CurrentVal;
end;

function TAnimationEngine.GetParticle(AIndex: Integer): TCelebrationParticle;
begin
  if (AIndex >= 0) and (AIndex < MAX_CELEBRATION_PARTICLES) then
    Result := FParticles[AIndex]
  else
    Result := Default(TCelebrationParticle);
end;

end.

