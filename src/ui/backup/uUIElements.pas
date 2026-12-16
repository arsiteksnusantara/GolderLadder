unit uUIElements;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  Types,
  Math,
  Graphics,
  BGRABitmap,
  BGRABitmapTypes,
  BGRAGradientScanner,
  uGameTypes;

const
  MAX_HIT_ZONES = 40;

type
  // Interactive control identifiers for unified canvas hit-testing
  TUIControlID = (
    ucNone,
    // Answer options
    ucOptionA,
    ucOptionB,
    ucOptionC,
    ucOptionD,
    // Top lifeline pills
    ucLifeline5050,
    ucLifelineAudience,
    ucLifelinePhone,
    ucLifelineSwitch,
    // Top-right toolbar controls
    ucAudioMute,
    ucVolumeSlider,
    ucFullscreen,
    ucSettings,
    ucLanguageToggle,
    // Bottom gameplay bar actions
    ucWalkAway,
    ucFactCard,
    ucNextQuestion,
    // Main Menu CTA buttons
    ucMenuClassic,
    ucMenuMarathon,
    ucMenuCustomAI,
    ucMenuEditor,
    ucMenuLeaderboard,
    ucMenuSettings,
    ucMenuExit,
    // Overlay / End-screen buttons
    ucPlayAgain,
    ucBackToMenu,
    ucCloseOverlay
  );

  // Floating-point rectangle in virtual (1280x720) or screen space
  TUIRectF = record
    Left: Single;
    Top: Single;
    Width: Single;
    Height: Single;
  end;

  // Hit-testable bounding box registered during layout/render
  TUIHitZone = record
    ID: TUIControlID;
    ScreenRect: TRect;
    Enabled: Boolean;
  end;

  // Virtual 1280x720 to physical canvas scaling context
  TUIScaleContext = record
    CanvasWidth: Integer;
    CanvasHeight: Integer;
    ScaleX: Single;
    ScaleY: Single;
    UniformScale: Single;
    OffsetX: Single;
    OffsetY: Single;
  end;

  { TUIHitRegistry
    Fixed-capacity hit-testing table (zero heap allocations per frame). }
  TUIHitRegistry = record
    Count: Integer;
    Zones: array[0..MAX_HIT_ZONES - 1] of TUIHitZone;
  end;

  // Studio TV Color Palette (aligned with Lazarus FPC Millionaire GUI)
  TUIThemePalette = record
    BgNavyDark: TBGRAPixel;
    BgNavyMid: TBGRAPixel;
    BgPanelGlass: TBGRAPixel;
    BgPanelBorder: TBGRAPixel;
    GoldLight: TBGRAPixel;
    GoldMid: TBGRAPixel;
    GoldDark: TBGRAPixel;
    AmberTop: TBGRAPixel;
    AmberBottom: TBGRAPixel;
    CyanBright: TBGRAPixel;
    CyanMid: TBGRAPixel;
    CyanDark: TBGRAPixel;
    EmeraldTop: TBGRAPixel;
    EmeraldBottom: TBGRAPixel;
    CrimsonTop: TBGRAPixel;
    CrimsonBottom: TBGRAPixel;
    TextPrimary: TBGRAPixel;
    TextSecondary: TBGRAPixel;
    TextMuted: TBGRAPixel;
  end;

var
  // Global initialized studio theme palette
  UITheme: TUIThemePalette;

// Scaling and geometry utility helpers
function MakeRectF(ALeft, ATop, AWidth, AHeight: Single): TUIRectF; inline;
function ComputeScaleContext(ACanvasW, ACanvasH: Integer): TUIScaleContext;
function VirtualToScreenRect(const ACtx: TUIScaleContext; const AVRect: TUIRectF): TRect; inline;
function VirtualToScreenRectF(const ACtx: TUIScaleContext; const AVRect: TUIRectF): TUIRectF; inline;
function VX(const ACtx: TUIScaleContext; X: Single): Single; inline;
function VY(const ACtx: TUIScaleContext; Y: Single): Single; inline;
function VS(const ACtx: TUIScaleContext; Size: Single): Single; inline;
function BuildHexPolygon(X, Y, W, H, ABevelX: Single): ArrayOfTPointF;

// Hit registry operations
procedure HitRegistryClear(var AReg: TUIHitRegistry); inline;
procedure HitRegistryAdd(var AReg: TUIHitRegistry; AID: TUIControlID;
  const AScreenRect: TRect; AEnabled: Boolean = True); inline;
function HitRegistryTest(const AReg: TUIHitRegistry; AX, AY: Integer): TUIControlID;
function HitRegistryGetRect(const AReg: TUIHitRegistry; AID: TUIControlID; out ARect: TRect): Boolean;

// Font configuration helper
procedure ApplyUIFont(ABmp: TBGRABitmap; const AFontName: string;
  APixelHeight: Integer; ABold: Boolean = False); inline;

// Core vector drawing components
procedure DrawHexLozenge(ABmp: TBGRABitmap; const ARect: TUIRectF; ABevelX: Single;
  ATopColor, ABottomColor, ABorderColor: TBGRAPixel; ABorderWidth: Single;
  AGlowColor: TBGRAPixel; AGlowIntensity: Single = 0.0);

procedure DrawGlassCard(ABmp: TBGRABitmap; const ARect: TUIRectF; ARadius: Single;
  AFillColor, ABorderColor: TBGRAPixel; ABorderWidth: Single = 1.5);

procedure DrawStudioConnector(ABmp: TBGRABitmap; X1, Y1, X2, Y2: Single;
  AColor: TBGRAPixel; AWidth: Single);

// Specialized Millionaire HUD elements
procedure DrawQuestionPanel(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AHeaderText, AQuestionText, AFontName: string;
  AIntroProgress: Single; APulseAlpha: Single);

procedure DrawOptionButton(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; AOpt: TValidAnswerOption; const AOptionText: string;
  AVisualState: TOptionVisualState; AShowFinalPrompt: Boolean;
  AHoverAlpha, AIntroProgress, APulseAlpha: Single; const AFontName: string);

procedure DrawLifelineButton(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; ALifeline: TLifelineType; const ALabel, ASubLabel: string;
  AUsed, AActive, AHovered: Boolean; APulseAlpha: Single; const AFontName: string);

procedure DrawAdaptiveTimer(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  ACenterX, ACenterY, ARadius: Single; ATimeRemaining, ATimeLimit: Double;
  ALevel: Integer; AIsWarning: Boolean; APulseAlpha: Single;
  const ATitle, ASubTitle, AFontName: string);

procedure DrawPrizeLadderItem(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; ALevel: Integer; const APrizeText, ASubBadge: string;
  AIsCurrent, AIsCleared, AIsSafeHaven: Boolean; APulseAlpha: Single;
  const AFontName: string);

procedure DrawPhoneFriendPanel(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; const ATitle, AConfText, AToneText, AVisibleDialogue: string;
  const APhoneResult: TPhoneFriendResult; AAvatarImg: TBGRABitmap;
  APulseAlpha: Single; const AFontName: string);

procedure DrawAudiencePollPanel(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; const ATitle: string;
  const AAnimatedValues: array of Single; const AFinalValues: array of Integer;
  const AEliminated: array of Boolean; const AFontName: string);

procedure DrawActionPillButton(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; const ACaption: string; APrimaryGold, AEnabled,
  AHovered: Boolean; const AFontName: string; AFontSizeV: Single = 15.0);

procedure DrawToolbarControl(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; AKind: TUIControlID; AActive, AHovered: Boolean;
  AVolumePercent: Integer = 100);

procedure DrawMenuHexButton(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; const ACaption, ASubCaption: string;
  AAccentGold, AHovered, AEnabled: Boolean; const AFontName: string);

implementation

procedure InitThemePalette;
begin
  UITheme.BgNavyDark    := BGRA(8, 17, 42, 255);
  UITheme.BgNavyMid     := BGRA(16, 36, 78, 255);
  UITheme.BgPanelGlass  := BGRA(12, 27, 62, 220);
  UITheme.BgPanelBorder := BGRA(76, 138, 198, 210);

  UITheme.GoldLight     := BGRA(255, 224, 128, 255);
  UITheme.GoldMid       := BGRA(224, 172, 62, 255);
  UITheme.GoldDark      := BGRA(146, 102, 24, 255);

  UITheme.AmberTop      := BGRA(224, 146, 32, 255);
  UITheme.AmberBottom   := BGRA(158, 86, 14, 255);

  UITheme.CyanBright    := BGRA(82, 218, 236, 255);
  UITheme.CyanMid       := BGRA(34, 148, 172, 255);
  UITheme.CyanDark      := BGRA(18, 72, 98, 255);

  UITheme.EmeraldTop    := BGRA(42, 188, 104, 255);
  UITheme.EmeraldBottom := BGRA(18, 114, 62, 255);

  UITheme.CrimsonTop    := BGRA(218, 58, 58, 255);
  UITheme.CrimsonBottom := BGRA(134, 22, 28, 255);

  UITheme.TextPrimary   := BGRA(246, 250, 255, 255);
  UITheme.TextSecondary := BGRA(182, 206, 234, 255);
  UITheme.TextMuted     := BGRA(120, 142, 172, 210);
end;

function MakeRectF(ALeft, ATop, AWidth, AHeight: Single): TUIRectF;
begin
  Result.Left := ALeft;
  Result.Top := ATop;
  Result.Width := AWidth;
  Result.Height := AHeight;
end;

function ComputeScaleContext(ACanvasW, ACanvasH: Integer): TUIScaleContext;
begin
  if ACanvasW < 1 then ACanvasW := 1;
  if ACanvasH < 1 then ACanvasH := 1;

  Result.CanvasWidth := ACanvasW;
  Result.CanvasHeight := ACanvasH;
  Result.ScaleX := ACanvasW / VIRTUAL_WIDTH;
  Result.ScaleY := ACanvasH / VIRTUAL_HEIGHT;

  // Preserve crisp 16:9 aspect ratio centered within arbitrary window sizes
  if Result.ScaleX < Result.ScaleY then
    Result.UniformScale := Result.ScaleX
  else
    Result.UniformScale := Result.ScaleY;

  Result.OffsetX := (ACanvasW - (VIRTUAL_WIDTH * Result.UniformScale)) * 0.5;
  Result.OffsetY := (ACanvasH - (VIRTUAL_HEIGHT * Result.UniformScale)) * 0.5;
end;

function VX(const ACtx: TUIScaleContext; X: Single): Single;
begin
  Result := ACtx.OffsetX + (X * ACtx.UniformScale);
end;

function VY(const ACtx: TUIScaleContext; Y: Single): Single;
begin
  Result := ACtx.OffsetY + (Y * ACtx.UniformScale);
end;

function VS(const ACtx: TUIScaleContext; Size: Single): Single;
begin
  Result := Size * ACtx.UniformScale;
end;

function VirtualToScreenRectF(const ACtx: TUIScaleContext;
  const AVRect: TUIRectF): TUIRectF;
begin
  Result.Left := VX(ACtx, AVRect.Left);
  Result.Top := VY(ACtx, AVRect.Top);
  Result.Width := VS(ACtx, AVRect.Width);
  Result.Height := VS(ACtx, AVRect.Height);
end;

function VirtualToScreenRect(const ACtx: TUIScaleContext;
  const AVRect: TUIRectF): TRect;
begin
  Result.Left := Round(VX(ACtx, AVRect.Left));
  Result.Top := Round(VY(ACtx, AVRect.Top));
  Result.Right := Round(VX(ACtx, AVRect.Left + AVRect.Width));
  Result.Bottom := Round(VY(ACtx, AVRect.Top + AVRect.Height));
end;

function BuildHexPolygon(X, Y, W, H, ABevelX: Single): ArrayOfTPointF;
var
  Bevel, MidY: Single;
begin
  Bevel := ABevelX;
  if Bevel > W * 0.45 then
    Bevel := W * 0.45;
  if Bevel < 1.0 then
    Bevel := 1.0;

  MidY := Y + (H * 0.5);
  SetLength(Result, 6);
  Result[0] := PointF(X + Bevel, Y);
  Result[1] := PointF(X + W - Bevel, Y);
  Result[2] := PointF(X + W, MidY);
  Result[3] := PointF(X + W - Bevel, Y + H);
  Result[4] := PointF(X + Bevel, Y + H);
  Result[5] := PointF(X, MidY);
end;

procedure HitRegistryClear(var AReg: TUIHitRegistry);
begin
  AReg.Count := 0;
end;

procedure HitRegistryAdd(var AReg: TUIHitRegistry; AID: TUIControlID;
  const AScreenRect: TRect; AEnabled: Boolean);
begin
  if AReg.Count >= MAX_HIT_ZONES then
    Exit;

  AReg.Zones[AReg.Count].ID := AID;
  AReg.Zones[AReg.Count].ScreenRect := AScreenRect;
  AReg.Zones[AReg.Count].Enabled := AEnabled;
  Inc(AReg.Count);
end;

function HitRegistryTest(const AReg: TUIHitRegistry; AX, AY: Integer): TUIControlID;
var
  I: Integer;
begin
  // Iterate in reverse Z-order so top-most overlays intercept clicks first
  for I := AReg.Count - 1 downto 0 do
  begin
    if AReg.Zones[I].Enabled and
       PtInRect(AReg.Zones[I].ScreenRect, Point(AX, AY)) then
      Exit(AReg.Zones[I].ID);
  end;
  Result := ucNone;
end;

function HitRegistryGetRect(const AReg: TUIHitRegistry; AID: TUIControlID;
  out ARect: TRect): Boolean;
var
  I: Integer;
begin
  Result := False;
  ARect := Rect(0, 0, 0, 0);
  for I := AReg.Count - 1 downto 0 do
  begin
    if AReg.Zones[I].ID = AID then
    begin
      ARect := AReg.Zones[I].ScreenRect;
      Exit(True);
    end;
  end;
end;

procedure ApplyUIFont(ABmp: TBGRABitmap; const AFontName: string;
  APixelHeight: Integer; ABold: Boolean);
begin
  if APixelHeight < 8 then
    APixelHeight := 8;

  ABmp.FontName := AFontName;
  ABmp.FontHeight := APixelHeight;
  ABmp.FontQuality := fqFineAntialiasing;
  if ABold then
    ABmp.FontStyle := [fsBold]
  else
    ABmp.FontStyle := [];
end;

procedure DrawHexLozenge(ABmp: TBGRABitmap; const ARect: TUIRectF; ABevelX: Single;
  ATopColor, ABottomColor, ABorderColor: TBGRAPixel; ABorderWidth: Single;
  AGlowColor: TBGRAPixel; AGlowIntensity: Single);
var
  Pts, InnerPts: ArrayOfTPointF;
  Grad: TBGRAGradientScanner;
  GlowPix: TBGRAPixel;
  Inset: Single;
begin
  if (ARect.Width <= 2) or (ARect.Height <= 2) then
    Exit;

  Pts := BuildHexPolygon(ARect.Left, ARect.Top, ARect.Width, ARect.Height, ABevelX);

  // Soft outer studio glow layer when active/hovered
  if AGlowIntensity > 0.01 then
  begin
    GlowPix := AGlowColor;
    GlowPix.Alpha := Byte(Round(Min(1.0, AGlowIntensity) * 70));
    ABmp.DrawPolygonAntialias(Pts, GlowPix, ABorderWidth * 3.4);
    GlowPix.Alpha := Byte(Round(Min(1.0, AGlowIntensity) * 125));
    ABmp.DrawPolygonAntialias(Pts, GlowPix, ABorderWidth * 1.9);
  end;

  // Vertical metallic gradient fill
  Grad := TBGRAGradientScanner.Create(
    ATopColor, ABottomColor, gtLinear,
    PointF(ARect.Left, ARect.Top),
    PointF(ARect.Left, ARect.Top + ARect.Height),
    True, True
  );
  try
    ABmp.FillPolyAntialias(Pts, Grad);
  finally
    Grad.Free;
  end;

  // Subtle top-inner specular rim for TV broadcast glass polish
  Inset := Max(1.5, ABorderWidth);
  if (ARect.Width > Inset * 4) and (ARect.Height > Inset * 4) then
  begin
    InnerPts := BuildHexPolygon(
      ARect.Left + Inset, ARect.Top + Inset,
      ARect.Width - (Inset * 2), ARect.Height - (Inset * 2),
      Max(1.0, ABevelX - Inset * 0.6)
    );
    ABmp.DrawPolygonAntialias(InnerPts, BGRA(255, 255, 255, 26), Max(1.0, ABorderWidth * 0.5));
  end;

  // Outer crisp metallic border
  if ABorderWidth > 0.1 then
    ABmp.DrawPolygonAntialias(Pts, ABorderColor, ABorderWidth);
end;

procedure DrawGlassCard(ABmp: TBGRABitmap; const ARect: TUIRectF; ARadius: Single;
  AFillColor, ABorderColor: TBGRAPixel; ABorderWidth: Single);
begin
  ABmp.FillRoundRectAntialias(
    ARect.Left, ARect.Top,
    ARect.Left + ARect.Width, ARect.Top + ARect.Height,
    ARadius, ARadius, AFillColor
  );
  if ABorderWidth > 0.1 then
    ABmp.RoundRectAntialias(
      ARect.Left, ARect.Top,
      ARect.Left + ARect.Width, ARect.Top + ARect.Height,
      ARadius, ARadius, ABorderColor, ABorderWidth
    );
end;

procedure DrawStudioConnector(ABmp: TBGRABitmap; X1, Y1, X2, Y2: Single;
  AColor: TBGRAPixel; AWidth: Single);
begin
  ABmp.DrawLineAntialias(X1, Y1, X2, Y2, AColor, AWidth);
end;

procedure DrawPadlockIcon(ABmp: TBGRABitmap; CX, CY, AScale: Single;
  AColor: TBGRAPixel);
var
  BodyW, BodyH, ArcR: Single;
  ShacklePts: ArrayOfTPointF;
  I: Integer;
  Ang: Single;
begin
  BodyW := 13.0 * AScale;
  BodyH := 10.5 * AScale;
  ArcR := 4.4 * AScale;

  // Padlock shackle arc
  SetLength(ShacklePts, 9);
  for I := 0 to 8 do
  begin
    Ang := Pi + (I / 8.0) * Pi;
    ShacklePts[I] := PointF(CX + Cos(Ang) * ArcR, CY - (BodyH * 0.35) + Sin(Ang) * ArcR);
  end;
  ABmp.DrawPolyLineAntialias(ShacklePts, AColor, Max(1.5, 2.0 * AScale), False);

  // Padlock body
  ABmp.FillRoundRectAntialias(
    CX - BodyW * 0.5, CY - BodyH * 0.35,
    CX + BodyW * 0.5, CY + BodyH * 0.65,
    2.5 * AScale, 2.5 * AScale, AColor
  );

  // Keyhole dot
  ABmp.FillEllipseAntialias(CX, CY + BodyH * 0.14, 1.8 * AScale, 1.8 * AScale, UITheme.AmberBottom);
end;

procedure DrawCrownIcon(ABmp: TBGRABitmap; CX, CY, AScale: Single;
  AColor: TBGRAPixel);
var
  Pts: ArrayOfTPointF;
begin
  SetLength(Pts, 7);
  Pts[0] := PointF(CX - 13 * AScale, CY + 6 * AScale);
  Pts[1] := PointF(CX - 15 * AScale, CY - 6 * AScale);
  Pts[2] := PointF(CX - 6 * AScale,  CY + 0 * AScale);
  Pts[3] := PointF(CX,               CY - 10 * AScale);
  Pts[4] := PointF(CX + 6 * AScale,  CY + 0 * AScale);
  Pts[5] := PointF(CX + 15 * AScale, CY - 6 * AScale);
  Pts[6] := PointF(CX + 13 * AScale, CY + 6 * AScale);

  ABmp.FillPolyAntialias(Pts, AColor);
  ABmp.DrawPolygonAntialias(Pts, UITheme.GoldLight, Max(1.0, 1.2 * AScale));
end;

procedure DrawQuestionPanel(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AHeaderText, AQuestionText, AFontName: string;
  AIntroProgress: Single; APulseAlpha: Single);
var
  PanelV, PanelS, PillV, PillS: TUIRectF;
  TextR, PillR: TRect;
  SlideOffset, ScaleFactor: Single;
  MidY: Single;
begin
  ScaleFactor := 0.94 + (0.06 * AIntroProgress);
  SlideOffset := (1.0 - AIntroProgress) * 18.0;

  // Main hexagonal question container (Left stage area, matches reference GUI)
  PanelV := MakeRectF(
    54.0 + (860.0 * (1.0 - ScaleFactor) * 0.5),
    208.0 + SlideOffset,
    860.0 * ScaleFactor,
    114.0
  );
  PanelS := VirtualToScreenRectF(ACtx, PanelV);

  // Horizontal studio gold lines connecting question hexagon to screen margins
  MidY := PanelS.Top + (PanelS.Height * 0.5);
  DrawStudioConnector(ABmp, VX(ACtx, 0), MidY, PanelS.Left, MidY, UITheme.GoldMid, VS(ACtx, 2.2));
  DrawStudioConnector(ABmp, PanelS.Left + PanelS.Width, MidY, VX(ACtx, 962), MidY, UITheme.GoldMid, VS(ACtx, 2.2));

  DrawHexLozenge(
    ABmp, PanelS, VS(ACtx, 34.0),
    BGRA(18, 42, 92, 245),
    BGRA(9, 22, 54, 248),
    UITheme.GoldMid,
    VS(ACtx, 2.8),
    UITheme.GoldLight,
    0.20 + (0.18 * APulseAlpha)
  );

  // Inner metallic gold frame
  DrawHexLozenge(
    ABmp,
    MakeRectF(PanelS.Left + VS(ACtx, 5), PanelS.Top + VS(ACtx, 5),
              PanelS.Width - VS(ACtx, 10), PanelS.Height - VS(ACtx, 10)),
    VS(ACtx, 31.0),
    BGRA(0, 0, 0, 0),
    BGRA(0, 0, 0, 0),
    BGRA(255, 224, 128, 120),
    VS(ACtx, 1.1),
    BGRA(0, 0, 0, 0),
    0.0
  );

  // Question body text (auto-wrapped and centered)
  TextR := Rect(
    Round(PanelS.Left + VS(ACtx, 46)),
    Round(PanelS.Top + VS(ACtx, 22)),
    Round(PanelS.Left + PanelS.Width - VS(ACtx, 46)),
    Round(PanelS.Top + PanelS.Height - VS(ACtx, 14))
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 27)), True);
  ABmp.TextRect(TextR, AQuestionText, taCenter, BGRABitmapTypes.tlCenter, UITheme.TextPrimary);

  // Top header badge pill: "• LEVEL X • CATEGORY • PRIZE"
  PillV := MakeRectF(314.0, 191.0 + SlideOffset, 340.0, 32.0);
  PillS := VirtualToScreenRectF(ACtx, PillV);
  DrawHexLozenge(
    ABmp, PillS, VS(ACtx, 14.0),
    BGRA(20, 48, 104, 255),
    BGRA(11, 26, 62, 255),
    UITheme.GoldMid,
    VS(ACtx, 1.8),
    UITheme.GoldLight,
    0.15
  );

  // Status indicator emerald dot inside header pill
  ABmp.FillEllipseAntialias(
    PillS.Left + VS(ACtx, 24),
    PillS.Top + (PillS.Height * 0.5),
    VS(ACtx, 4.2), VS(ACtx, 4.2),
    BGRA(68, 226, 134, 255)
  );

  PillR := Rect(
    Round(PillS.Left + VS(ACtx, 32)),
    Round(PillS.Top),
    Round(PillS.Left + PillS.Width - VS(ACtx, 16)),
    Round(PillS.Top + PillS.Height)
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 14.5)), True);
  ABmp.TextRect(PillR, AHeaderText, taCenter, BGRABitmapTypes.tlCenter, UITheme.GoldLight);
end;

procedure DrawOptionButton(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; AOpt: TValidAnswerOption; const AOptionText: string;
  AVisualState: TOptionVisualState; AShowFinalPrompt: Boolean;
  AHoverAlpha, AIntroProgress, APulseAlpha: Single; const AFontName: string);
var
  SRect: TUIRectF;
  TopCol, BotCol, BorderCol, GlowCol, LetterCol, TextCol: TBGRAPixel;
  GlowAmt, SlideY: Single;
  LetterStr: string;
  LetterR, BodyR, PromptR: TRect;
begin
  SlideY := (1.0 - AIntroProgress) * 14.0;
  SRect := VirtualToScreenRectF(
    ACtx,
    MakeRectF(AVRect.Left, AVRect.Top + SlideY, AVRect.Width, AVRect.Height)
  );

  GlowAmt := 0.0;
  GlowCol := UITheme.CyanBright;
  LetterCol := UITheme.GoldLight;
  TextCol := UITheme.TextPrimary;

  case AVisualState of
    osEliminated:
      begin
        TopCol := BGRA(10, 22, 48, 120);
        BotCol := BGRA(6, 14, 34, 120);
        BorderCol := BGRA(64, 86, 124, 100);
        LetterCol := BGRA(100, 120, 150, 90);
        TextCol := BGRA(100, 120, 150, 0);
      end;

    osSelectedLocked:
      begin
        TopCol := UITheme.AmberTop;
        BotCol := UITheme.AmberBottom;
        BorderCol := UITheme.GoldLight;
        GlowCol := UITheme.GoldLight;
        GlowAmt := 0.55 + (0.35 * APulseAlpha);
        LetterCol := BGRA(255, 250, 224, 255);
      end;

    osCorrect:
      begin
        TopCol := UITheme.EmeraldTop;
        BotCol := UITheme.EmeraldBottom;
        BorderCol := BGRA(160, 255, 192, 255);
        GlowCol := BGRA(80, 255, 150, 255);
        GlowAmt := 0.65 + (0.30 * APulseAlpha);
        LetterCol := BGRA(255, 255, 255, 255);
      end;

    osWrong:
      begin
        TopCol := UITheme.CrimsonTop;
        BotCol := UITheme.CrimsonBottom;
        BorderCol := BGRA(255, 160, 160, 255);
        GlowCol := BGRA(255, 80, 80, 255);
        GlowAmt := 0.55;
        LetterCol := BGRA(255, 235, 235, 255);
      end;

    osHover:
      begin
        TopCol := BGRA(28, 66, 134, 245);
        BotCol := BGRA(16, 38, 86, 248);
        BorderCol := UITheme.GoldLight;
        GlowCol := UITheme.CyanBright;
        GlowAmt := 0.35 + (0.40 * AHoverAlpha);
      end;
  else // osNormal
    begin
      TopCol := BGRA(16, 38, 84, 242);
      BotCol := BGRA(10, 22, 52, 245);
      BorderCol := BGRA(186, 154, 88, 225);
      if AHoverAlpha > 0.01 then
      begin
        GlowCol := UITheme.CyanBright;
        GlowAmt := AHoverAlpha * 0.45;
      end;
    end;
  end;

  DrawHexLozenge(
    ABmp, SRect, VS(ACtx, 22.0),
    TopCol, BotCol, BorderCol, VS(ACtx, 2.2),
    GlowCol, GlowAmt
  );

  // Skip text drawing when eliminated by 50:50
  if AVisualState = osEliminated then
    Exit;

  LetterStr := AnswerOptionToChar(AOpt) + ':';

  // Option prefix (e.g., "C:")
  LetterR := Rect(
    Round(SRect.Left + VS(ACtx, 26)),
    Round(SRect.Top),
    Round(SRect.Left + VS(ACtx, 60)),
    Round(SRect.Top + SRect.Height)
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 22)), True);
  ABmp.TextRect(LetterR, LetterStr, taLeftJustify, BGRABitmapTypes.tlCenter, LetterCol);

  // Option answer text (reserve right padding when showing "FINAL ANSWER?" padlock)
  BodyR := Rect(
    Round(SRect.Left + VS(ACtx, 58)),
    Round(SRect.Top + VS(ACtx, 4)),
    Round(SRect.Left + SRect.Width - VS(ACtx, IfThen(AShowFinalPrompt, 114, 24))),
    Round(SRect.Top + SRect.Height - VS(ACtx, 4))
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 21)), True);
  ABmp.TextRect(BodyR, AOptionText, taLeftJustify, BGRABitmapTypes.tlCenter, TextCol);

  // Draw "FINAL ANSWER?" badge and padlock icon on locked/pending selection
  if AShowFinalPrompt then
  begin
    PromptR := Rect(
      Round(SRect.Left + SRect.Width - VS(ACtx, 112)),
      Round(SRect.Top + VS(ACtx, 6)),
      Round(SRect.Left + SRect.Width - VS(ACtx, 46)),
      Round(SRect.Top + SRect.Height - VS(ACtx, 6))
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 11)), True);
    ABmp.TextRect(PromptR, 'FINAL' + LineEnding + 'ANSWER?', taRightJustify,
      BGRABitmapTypes.tlCenter, BGRA(255, 244, 200, 255));

    DrawPadlockIcon(
      ABmp,
      SRect.Left + SRect.Width - VS(ACtx, 30),
      SRect.Top + (SRect.Height * 0.5),
      ACtx.UniformScale * 1.15,
      BGRA(255, 236, 178, 255)
    );
  end;
end;

procedure DrawLifelineVectorIcon(ABmp: TBGRABitmap; ALifeline: TLifelineType;
  CX, CY, AScale: Single; AColor: TBGRAPixel; const AFontName: string);
var
  R: TRect;
  StarPts: ArrayOfTPointF;
begin
  case ALifeline of
    ltFiftyFifty:
      begin
        R := Rect(
          Round(CX - 34 * AScale), Round(CY - 16 * AScale),
          Round(CX + 34 * AScale), Round(CY + 16 * AScale)
        );
        ApplyUIFont(ABmp, AFontName, Round(20 * AScale), True);
        ABmp.TextRect(R, '50:50', taCenter, BGRABitmapTypes.tlCenter, AColor);
      end;

    ltAskAudience:
      begin
        // 4 stylized studio bar-chart columns
        ABmp.FillRectAntialias(CX - 14 * AScale, CY + 2 * AScale,  CX - 9 * AScale,  CY + 10 * AScale, AColor);
        ABmp.FillRectAntialias(CX - 6 * AScale,  CY - 4 * AScale,  CX - 1 * AScale,  CY + 10 * AScale, AColor);
        ABmp.FillRectAntialias(CX + 2 * AScale,  CY - 11 * AScale, CX + 7 * AScale,  CY + 10 * AScale, AColor);
        ABmp.FillRectAntialias(CX + 10 * AScale, CY - 2 * AScale,  CX + 15 * AScale, CY + 10 * AScale, AColor);
      end;

    ltPhoneFriend:
      begin
        // Gemini-inspired 4-point star sparkle icon
        SetLength(StarPts, 8);
        StarPts[0] := PointF(CX,               CY - 13 * AScale);
        StarPts[1] := PointF(CX + 3.5 * AScale, CY - 3.5 * AScale);
        StarPts[2] := PointF(CX + 13 * AScale, CY);
        StarPts[3] := PointF(CX + 3.5 * AScale, CY + 3.5 * AScale);
        StarPts[4] := PointF(CX,               CY + 13 * AScale);
        StarPts[5] := PointF(CX - 3.5 * AScale, CY + 3.5 * AScale);
        StarPts[6] := PointF(CX - 13 * AScale, CY);
        StarPts[7] := PointF(CX - 3.5 * AScale, CY - 3.5 * AScale);
        ABmp.FillPolyAntialias(StarPts, AColor);
        ABmp.FillEllipseAntialias(CX + 11 * AScale, CY - 9 * AScale, 2.2 * AScale, 2.2 * AScale, UITheme.GoldLight);
      end;

    ltSwitchQuestion:
      begin
        // Double opposite horizontal swap arrows
        ABmp.DrawLineAntialias(CX - 12 * AScale, CY - 5 * AScale, CX + 10 * AScale, CY - 5 * AScale, AColor, 2.4 * AScale);
        ABmp.DrawLineAntialias(CX + 5 * AScale,  CY - 10 * AScale, CX + 11 * AScale, CY - 5 * AScale, AColor, 2.4 * AScale);
        ABmp.DrawLineAntialias(CX + 5 * AScale,  CY + 0 * AScale,  CX + 11 * AScale, CY - 5 * AScale, AColor, 2.4 * AScale);

        ABmp.DrawLineAntialias(CX + 12 * AScale, CY + 6 * AScale, CX - 10 * AScale, CY + 6 * AScale, AColor, 2.4 * AScale);
        ABmp.DrawLineAntialias(CX - 5 * AScale,  CY + 1 * AScale, CX - 11 * AScale, CY + 6 * AScale, AColor, 2.4 * AScale);
        ABmp.DrawLineAntialias(CX - 5 * AScale,  CY + 11 * AScale, CX - 11 * AScale, CY + 6 * AScale, AColor, 2.4 * AScale);
      end;
  end;
end;

procedure DrawLifelineButton(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; ALifeline: TLifelineType; const ALabel, ASubLabel: string;
  AUsed, AActive, AHovered: Boolean; APulseAlpha: Single; const AFontName: string);
var
  SRect: TUIRectF;
  TopCol, BotCol, BorderCol, GlowCol, IconCol: TBGRAPixel;
  GlowAmt: Single;
  LabelR: TRect;
  CX, CY: Single;
begin
  SRect := VirtualToScreenRectF(ACtx, AVRect);
  GlowAmt := 0.0;
  GlowCol := UITheme.CyanBright;

  if AActive then
  begin
    TopCol := BGRA(36, 78, 128, 250);
    BotCol := BGRA(18, 42, 82, 250);
    BorderCol := UITheme.GoldLight;
    GlowCol := UITheme.GoldLight;
    GlowAmt := 0.65 + (0.35 * APulseAlpha);
    IconCol := UITheme.CyanBright;
  end
  else if AUsed then
  begin
    TopCol := BGRA(14, 24, 46, 170);
    BotCol := BGRA(9, 16, 32, 170);
    BorderCol := BGRA(78, 96, 124, 130);
    IconCol := BGRA(110, 128, 152, 135);
  end
  else if AHovered then
  begin
    TopCol := BGRA(34, 86, 142, 245);
    BotCol := BGRA(18, 50, 96, 248);
    BorderCol := UITheme.CyanBright;
    GlowAmt := 0.55;
    IconCol := BGRA(255, 255, 255, 255);
  end
  else
  begin
    TopCol := BGRA(20, 56, 102, 238);
    BotCol := BGRA(12, 32, 66, 244);
    BorderCol := BGRA(96, 186, 220, 225);
    IconCol := BGRA(220, 242, 255, 255);
  end;

  DrawHexLozenge(
    ABmp, SRect, VS(ACtx, 16.0),
    TopCol, BotCol, BorderCol, VS(ACtx, 2.0),
    GlowCol, GlowAmt
  );

  CX := SRect.Left + (SRect.Width * 0.5);
  CY := SRect.Top + (SRect.Height * 0.5);
  DrawLifelineVectorIcon(ABmp, ALifeline, CX, CY, ACtx.UniformScale, IconCol, AFontName);

  // Red diagonal cross-out when consumed and no longer active
  if AUsed and (not AActive) then
  begin
    ABmp.DrawLineAntialias(
      SRect.Left + VS(ACtx, 18), SRect.Top + VS(ACtx, 10),
      SRect.Left + SRect.Width - VS(ACtx, 18), SRect.Top + SRect.Height - VS(ACtx, 10),
      BGRA(224, 68, 68, 210), VS(ACtx, 2.6)
    );
    ABmp.DrawLineAntialias(
      SRect.Left + SRect.Width - VS(ACtx, 18), SRect.Top + VS(ACtx, 10),
      SRect.Left + VS(ACtx, 18), SRect.Top + SRect.Height - VS(ACtx, 10),
      BGRA(224, 68, 68, 210), VS(ACtx, 2.6)
    );
  end;

  // Sub-label underneath lifeline hexagon
  if ALabel <> '' then
  begin
    LabelR := Rect(
      Round(SRect.Left - VS(ACtx, 16)),
      Round(SRect.Top + SRect.Height + VS(ACtx, 4)),
      Round(SRect.Left + SRect.Width + VS(ACtx, 16)),
      Round(SRect.Top + SRect.Height + VS(ACtx, 22))
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 10.5)), True);
    ABmp.TextRect(LabelR, ALabel, taCenter, BGRABitmapTypes.tlTop,
      IfThen(AUsed and not AActive, Ord(UITheme.TextMuted), Ord(UITheme.TextPrimary)));
    // Use explicit pixel assignment rather than Integer cast for safety
    ABmp.TextRect(LabelR, ALabel, taCenter, BGRABitmapTypes.tlTop, UITheme.TextPrimary);
  end;

  if ASubLabel <> '' then
  begin
    LabelR := Rect(
      Round(SRect.Left - VS(ACtx, 16)),
      Round(SRect.Top + SRect.Height + VS(ACtx, 18)),
      Round(SRect.Left + SRect.Width + VS(ACtx, 16)),
      Round(SRect.Top + SRect.Height + VS(ACtx, 34))
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 9.5)), False);
    ABmp.TextRect(LabelR, ASubLabel, taCenter, BGRABitmapTypes.tlTop, UITheme.TextSecondary);
  end;
end;

procedure DrawAdaptiveTimer(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  ACenterX, ACenterY, ARadius: Single; ATimeRemaining, ATimeLimit: Double;
  ALevel: Integer; AIsWarning: Boolean; APulseAlpha: Single;
  const ATitle, ASubTitle, AFontName: string);
const
  ARC_STEPS = 44;
var
  CX, CY, R, InnerR, Ratio, Ang, TickR1, TickR2: Single;
  ArcPts: ArrayOfTPointF;
  I, SecInt, SegCount: Integer;
  RingCol, TextCol: TBGRAPixel;
  TimeStr: string;
  TimeR, LabelR: TRect;
begin
  CX := VX(ACtx, ACenterX);
  CY := VY(ACtx, ACenterY);
  R  := VS(ACtx, ARadius);
  InnerR := R * 0.80;

  if ATimeLimit > 0.0 then
    Ratio := Single(ATimeRemaining / ATimeLimit)
  else
    Ratio := 0.0;
  if Ratio < 0.0 then Ratio := 0.0;
  if Ratio > 1.0 then Ratio := 1.0;

  if AIsWarning then
  begin
    RingCol := BGRA(255, 76, 76, 255);
    TextCol := BGRA(255, 196, 196, 255);
  end
  else
  begin
    RingCol := UITheme.GoldLight;
    TextCol := UITheme.TextPrimary;
  end;

  // Stopwatch crown stem on top
  ABmp.FillRoundRectAntialias(
    CX - VS(ACtx, 7), CY - R - VS(ACtx, 8),
    CX + VS(ACtx, 7), CY - R + VS(ACtx, 1),
    VS(ACtx, 2), VS(ACtx, 2), UITheme.GoldMid
  );

  // Outer metallic bezel & dark dial face
  ABmp.FillEllipseAntialias(CX, CY, R + VS(ACtx, 3), R + VS(ACtx, 3), UITheme.GoldDark);
  ABmp.FillEllipseAntialias(CX, CY, R, R, BGRA(14, 24, 48, 250));
  ABmp.EllipseAntialias(CX, CY, R, R, RingCol, VS(ACtx, 2.4));

  // Background track ring
  ABmp.EllipseAntialias(CX, CY, InnerR, InnerR, BGRA(56, 76, 114, 160), VS(ACtx, 4.0));

  // Fine dial tick marks (24 ticks around face)
  for I := 0 to 23 do
  begin
    Ang := (I / 24.0) * 2.0 * Pi;
    TickR1 := R * 0.66;
    TickR2 := R * 0.74;
    ABmp.DrawLineAntialias(
      CX + Cos(Ang) * TickR1, CY + Sin(Ang) * TickR1,
      CX + Cos(Ang) * TickR2, CY + Sin(Ang) * TickR2,
      BGRA(220, 180, 96, 130), VS(ACtx, 1.0)
    );
  end;

  // Active countdown progress arc (clockwise from 12 o'clock)
  SegCount := Round(Ratio * ARC_STEPS);
  if SegCount >= 1 then
  begin
    SetLength(ArcPts, SegCount + 1);
    for I := 0 to SegCount do
    begin
      Ang := (-Pi * 0.5) + ((I / ARC_STEPS) * 2.0 * Pi);
      ArcPts[I] := PointF(CX + Cos(Ang) * InnerR, CY + Sin(Ang) * InnerR);
    end;
    if AIsWarning then
      ABmp.DrawPolyLineAntialias(ArcPts, BGRA(255, 64, 64, Byte(Round(110 + 120 * APulseAlpha))), VS(ACtx, 7.0), False);
    ABmp.DrawPolyLineAntialias(ArcPts, RingCol, VS(ACtx, 4.2), False);
  end;

  // Digital countdown text (MM:SS)
  SecInt := Ceil(ATimeRemaining);
  if SecInt < 0 then SecInt := 0;
  TimeStr := Format('%.2d:%.2d', [SecInt div 60, SecInt mod 60]);

  TimeR := Rect(
    Round(CX - R), Round(CY - R * 0.5),
    Round(CX + R), Round(CY + R * 0.5)
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 18)), True);
  ABmp.TextRect(TimeR, TimeStr, taCenter, BGRABitmapTypes.tlCenter, TextCol);

  // Caption to the right of the circular gauge
  LabelR := Rect(
    Round(CX + R + VS(ACtx, 14)),
    Round(CY - VS(ACtx, 6)),
    Round(VX(ACtx, 1265)),
    Round(CY + VS(ACtx, 16))
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 13)), True);
  ABmp.TextRect(LabelR, ATitle, taLeftJustify, BGRABitmapTypes.tlTop,
    IfThen(AIsWarning, 0, 0) + 0); // clear no-op avoided below
  if AIsWarning then
    ABmp.TextRect(LabelR, ATitle, taLeftJustify, BGRABitmapTypes.tlTop, BGRA(255, 110, 110, 255))
  else
    ABmp.TextRect(LabelR, ATitle, taLeftJustify, BGRABitmapTypes.tlTop, UITheme.GoldLight);

  LabelR := Rect(
    Round(CX + R + VS(ACtx, 14)),
    Round(CY + VS(ACtx, 11)),
    Round(VX(ACtx, 1265)),
    Round(CY + VS(ACtx, 30))
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 11.5)), False);
  ABmp.TextRect(LabelR, ASubTitle, taLeftJustify, BGRABitmapTypes.tlTop, UITheme.TextSecondary);
end;

procedure DrawPrizeLadderItem(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; ALevel: Integer; const APrizeText, ASubBadge: string;
  AIsCurrent, AIsCleared, AIsSafeHaven: Boolean; APulseAlpha: Single;
  const AFontName: string);
var
  SRect: TUIRectF;
  TopCol, BotCol, BorderCol, GlowCol, TextCol, NumCol, DiamondCol: TBGRAPixel;
  GlowAmt, DiaCX, DiaCY, DiaR: Single;
  NumR, PrizeR, SubR: TRect;
  DiaPts: ArrayOfTPointF;
begin
  SRect := VirtualToScreenRectF(ACtx, AVRect);
  GlowAmt := 0.0;
  GlowCol := UITheme.GoldLight;
  TextCol := UITheme.TextPrimary;
  NumCol := UITheme.GoldLight;
  DiamondCol := UITheme.GoldMid;

  if AIsCurrent then
  begin
    TopCol := BGRA(224, 162, 54, 255);
    BotCol := BGRA(146, 94, 24, 255);
    BorderCol := UITheme.GoldLight;
    GlowAmt := 0.45 + (0.35 * APulseAlpha);
    NumCol := BGRA(255, 255, 255, 255);
    DiamondCol := BGRA(255, 244, 188, 255);
  end
  else if ALevel = MAX_LEVELS then
  begin
    TopCol := BGRA(176, 124, 34, 245);
    BotCol := BGRA(108, 70, 18, 248);
    BorderCol := UITheme.GoldLight;
    GlowAmt := 0.25;
    NumCol := BGRA(255, 244, 196, 255);
  end
  else if AIsSafeHaven then
  begin
    TopCol := BGRA(26, 126, 134, 242);
    BotCol := BGRA(14, 70, 88, 246);
    BorderCol := UITheme.CyanBright;
    GlowCol := UITheme.CyanBright;
    GlowAmt := IfThen(AIsCleared, 0.35, 0.14);
    NumCol := BGRA(255, 255, 255, 255);
  end
  else if AIsCleared then
  begin
    TopCol := BGRA(24, 58, 114, 236);
    BotCol := BGRA(14, 34, 72, 240);
    BorderCol := UITheme.GoldMid;
    TextCol := BGRA(236, 244, 255, 255);
  end
  else
  begin
    TopCol := BGRA(16, 36, 78, 232);
    BotCol := BGRA(10, 22, 50, 238);
    BorderCol := BGRA(144, 124, 82, 190);
    TextCol := BGRA(218, 230, 248, 240);
  end;

  DrawHexLozenge(
    ABmp, SRect, VS(ACtx, 14.0),
    TopCol, BotCol, BorderCol, VS(ACtx, 1.8),
    GlowCol, GlowAmt
  );

  // Grand Prize crown above Level 10
  if ALevel = MAX_LEVELS then
    DrawCrownIcon(
      ABmp,
      SRect.Left + (SRect.Width * 0.5),
      SRect.Top - VS(ACtx, 7.0),
      ACtx.UniformScale * 0.95,
      UITheme.GoldMid
    );

  // Level number (with small shield circle for Safe Havens 3 & 7)
  if AIsSafeHaven then
  begin
    ABmp.FillEllipseAntialias(
      SRect.Left + VS(ACtx, 26), SRect.Top + (SRect.Height * 0.5),
      VS(ACtx, 12), VS(ACtx, 12),
      BGRA(18, 72, 92, 245)
    );
    ABmp.EllipseAntialias(
      SRect.Left + VS(ACtx, 26), SRect.Top + (SRect.Height * 0.5),
      VS(ACtx, 12), VS(ACtx, 12),
      UITheme.GoldLight, VS(ACtx, 1.5)
    );
  end;

  NumR := Rect(
    Round(SRect.Left + VS(ACtx, 12)),
    Round(SRect.Top),
    Round(SRect.Left + VS(ACtx, 42)),
    Round(SRect.Top + SRect.Height)
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 15.5)), True);
  ABmp.TextRect(NumR, IntToStr(ALevel), taCenter, BGRABitmapTypes.tlCenter, NumCol);

  // Prize text (shift slightly upward when sub-badge is shown)
  if ASubBadge <> '' then
  begin
    PrizeR := Rect(
      Round(SRect.Left + VS(ACtx, 46)),
      Round(SRect.Top + VS(ACtx, 3)),
      Round(SRect.Left + SRect.Width - VS(ACtx, 34)),
      Round(SRect.Top + SRect.Height * 0.62)
    );
    SubR := Rect(
      Round(SRect.Left + VS(ACtx, 46)),
      Round(SRect.Top + SRect.Height * 0.56),
      Round(SRect.Left + SRect.Width - VS(ACtx, 20)),
      Round(SRect.Top + SRect.Height - VS(ACtx, 2))
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 17)), True);
    ABmp.TextRect(PrizeR, APrizeText, taLeftJustify, BGRABitmapTypes.tlCenter, TextCol);

    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 9.5)), True);
    ABmp.TextRect(SubR, ASubBadge, taLeftJustify, BGRABitmapTypes.tlCenter,
      BGRA(242, 232, 186, 245));
  end
  else
  begin
    PrizeR := Rect(
      Round(SRect.Left + VS(ACtx, 46)),
      Round(SRect.Top),
      Round(SRect.Left + SRect.Width - VS(ACtx, 34)),
      Round(SRect.Top + SRect.Height)
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 17.5)), True);
    ABmp.TextRect(PrizeR, APrizeText, taLeftJustify, BGRABitmapTypes.tlCenter, TextCol);
  end;

  // Right-side diamond status marker
  DiaCX := SRect.Left + SRect.Width - VS(ACtx, 20);
  DiaCY := SRect.Top + (SRect.Height * 0.5);
  DiaR  := VS(ACtx, 5.2);
  SetLength(DiaPts, 4);
  DiaPts[0] := PointF(DiaCX, DiaCY - DiaR);
  DiaPts[1] := PointF(DiaCX + DiaR, DiaCY);
  DiaPts[2] := PointF(DiaCX, DiaCY + DiaR);
  DiaPts[3] := PointF(DiaCX - DiaR, DiaCY);

  if AIsCleared or AIsCurrent or (ALevel = MAX_LEVELS) then
    ABmp.FillPolyAntialias(DiaPts, DiamondCol)
  else
    ABmp.DrawPolygonAntialias(DiaPts, BGRA(210, 170, 74, 170), VS(ACtx, 1.3));
end;

procedure DrawPhoneFriendPanel(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; const ATitle, AConfText, AToneText, AVisibleDialogue: string;
  const APhoneResult: TPhoneFriendResult; AAvatarImg: TBGRABitmap;
  APulseAlpha: Single; const AFontName: string);
var
  SRect, BubbleR: TUIRectF;
  TitleR, NameR, DialR, MetaR, AvatarDest: TRect;
  AvCX, AvCY, AvR: Single;
  DisplayText: string;
begin
  SRect := VirtualToScreenRectF(ACtx, AVRect);

  // Outer glass card with cyan accent border
  DrawGlassCard(
    ABmp, SRect, VS(ACtx, 10),
    UITheme.BgPanelGlass,
    BGRA(82, 188, 224, Byte(Round(175 + 50 * APulseAlpha))),
    VS(ACtx, 1.8)
  );

  // Header bar divider
  ABmp.DrawLineAntialias(
    SRect.Left + VS(ACtx, 12), SRect.Top + VS(ACtx, 30),
    SRect.Left + SRect.Width - VS(ACtx, 12), SRect.Top + VS(ACtx, 30),
    BGRA(82, 188, 224, 95), VS(ACtx, 1.0)
  );

  TitleR := Rect(
    Round(SRect.Left + VS(ACtx, 14)),
    Round(SRect.Top + VS(ACtx, 6)),
    Round(SRect.Left + SRect.Width - VS(ACtx, 14)),
    Round(SRect.Top + VS(ACtx, 28))
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 12.5)), True);
  ABmp.TextRect(TitleR, ATitle, taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.CyanBright);

  // Friend Avatar Circle
  AvCX := SRect.Left + VS(ACtx, 48);
  AvCY := SRect.Top + VS(ACtx, 76);
  AvR  := VS(ACtx, 26);

  ABmp.FillEllipseAntialias(AvCX, AvCY, AvR, AvR, BGRA(26, 62, 108, 255));
  if AAvatarImg <> nil then
  begin
    AvatarDest := Rect(
      Round(AvCX - AvR * 0.85), Round(AvCY - AvR * 0.85),
      Round(AvCX + AvR * 0.85), Round(AvCY + AvR * 0.85)
    );
    ABmp.StretchPutImage(AvatarDest, AAvatarImg, dmDrawWithTransparency);
  end
  else
  begin
    // Crisp vector silhouette fallback when avatar_friend.png is absent
    ABmp.FillEllipseAntialias(AvCX, AvCY - AvR * 0.22, AvR * 0.34, AvR * 0.34, UITheme.CyanBright);
    ABmp.FillEllipseAntialias(AvCX, AvCY + AvR * 0.56, AvR * 0.58, AvR * 0.38, UITheme.CyanMid);
  end;
  ABmp.EllipseAntialias(AvCX, AvCY, AvR, AvR, UITheme.CyanBright, VS(ACtx, 2.0));

  // Friend name under avatar
  NameR := Rect(
    Round(SRect.Left + VS(ACtx, 10)),
    Round(AvCY + AvR + VS(ACtx, 6)),
    Round(SRect.Left + VS(ACtx, 86)),
    Round(SRect.Top + SRect.Height - VS(ACtx, 6))
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 13)), True);
  ABmp.TextRect(NameR, APhoneResult.FriendName, taCenter, BGRABitmapTypes.tlTop, UITheme.TextPrimary);

  // Dialogue speech bubble
  BubbleR := MakeRectF(
    SRect.Left + VS(ACtx, 92),
    SRect.Top + VS(ACtx, 40),
    SRect.Width - VS(ACtx, 106),
    SRect.Height - VS(ACtx, 74)
  );
  DrawGlassCard(
    ABmp, BubbleR, VS(ACtx, 8),
    BGRA(20, 44, 86, 210),
    BGRA(96, 168, 214, 150),
    VS(ACtx, 1.2)
  );

  if APhoneResult.IsLoading then
    DisplayText := AVisibleDialogue
  else
    DisplayText := '"' + AVisibleDialogue + '"';

  DialR := Rect(
    Round(BubbleR.Left + VS(ACtx, 12)),
    Round(BubbleR.Top + VS(ACtx, 6)),
    Round(BubbleR.Left + BubbleR.Width - VS(ACtx, 12)),
    Round(BubbleR.Top + BubbleR.Height - VS(ACtx, 6))
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 13)), False);
  ABmp.TextRect(DialR, DisplayText, taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.TextPrimary);

  // Footer confidence & tone bar
  if not APhoneResult.IsLoading then
  begin
    MetaR := Rect(
      Round(BubbleR.Left + VS(ACtx, 4)),
      Round(SRect.Top + SRect.Height - VS(ACtx, 28)),
      Round(SRect.Left + SRect.Width - VS(ACtx, 14)),
      Round(SRect.Top + SRect.Height - VS(ACtx, 6))
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 11.5)), False);
    ABmp.TextRect(MetaR, AConfText + '  •  ' + AToneText, taLeftJustify,
      BGRABitmapTypes.tlCenter, UITheme.TextSecondary);
  end;
end;

procedure DrawAudiencePollPanel(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; const ATitle: string;
  const AAnimatedValues: array of Single; const AFinalValues: array of Integer;
  const AEliminated: array of Boolean; const AFontName: string);
const
  OPT_CHARS: array[0..3] of Char = ('A', 'B', 'C', 'D');
var
  SRect: TUIRectF;
  TitleR, PctR, LegendR: TRect;
  I, MaxIdx: Integer;
  MaxVal, BarW, Gap, StartX, BaseY, MaxBarH, BarX, BarH, Val: Single;
  TopCol, BotCol: TBGRAPixel;
  Grad: TBGRAGradientScanner;
begin
  SRect := VirtualToScreenRectF(ACtx, AVRect);

  DrawGlassCard(
    ABmp, SRect, VS(ACtx, 10),
    UITheme.BgPanelGlass,
    UITheme.BgPanelBorder,
    VS(ACtx, 1.6)
  );

  // Header
  ABmp.DrawLineAntialias(
    SRect.Left + VS(ACtx, 10), SRect.Top + VS(ACtx, 30),
    SRect.Left + SRect.Width - VS(ACtx, 10), SRect.Top + VS(ACtx, 30),
    BGRA(96, 152, 212, 95), VS(ACtx, 1.0)
  );

  TitleR := Rect(
    Round(SRect.Left + VS(ACtx, 10)),
    Round(SRect.Top + VS(ACtx, 6)),
    Round(SRect.Left + SRect.Width - VS(ACtx, 10)),
    Round(SRect.Top + VS(ACtx, 28))
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 12)), True);
  ABmp.TextRect(TitleR, ATitle, taCenter, BGRABitmapTypes.tlCenter, UITheme.TextPrimary);

  // Find dominant bar for gold highlight
  MaxIdx := -1;
  MaxVal := -1.0;
  for I := 0 to 3 do
  begin
    if (I <= High(AFinalValues)) and (AFinalValues[I] > MaxVal) and (not AEliminated[I]) then
    begin
      MaxVal := AFinalValues[I];
      MaxIdx := I;
    end;
  end;

  BarW := VS(ACtx, 36);
  Gap := VS(ACtx, 18);
  StartX := SRect.Left + (SRect.Width - (4 * BarW + 3 * Gap)) * 0.5;
  BaseY := SRect.Top + SRect.Height - VS(ACtx, 32);
  MaxBarH := SRect.Height - VS(ACtx, 86);

  // Baseline axis
  ABmp.DrawLineAntialias(
    SRect.Left + VS(ACtx, 16), BaseY,
    SRect.Left + SRect.Width - VS(ACtx, 16), BaseY,
    BGRA(120, 164, 214, 150), VS(ACtx, 1.2)
  );

  for I := 0 to 3 do
  begin
    BarX := StartX + I * (BarW + Gap);

    if (I <= High(AAnimatedValues)) and (not AEliminated[I]) then
      Val := AAnimatedValues[I]
    else
      Val := 0.0;
    if Val < 0.0 then Val := 0.0;
    if Val > 100.0 then Val := 100.0;

    BarH := (Val / 100.0) * MaxBarH;
    if (Val > 0.5) and (BarH < VS(ACtx, 4)) then
      BarH := VS(ACtx, 4);

    // Distinct colors matching GUI mockup (Cyan, Emerald, Gold Winner, Purple)
    if I = MaxIdx then
    begin
      TopCol := UITheme.GoldLight;
      BotCol := UITheme.AmberBottom;
    end
    else
    begin
      case I of
        0: begin TopCol := BGRA(76, 174, 255, 255); BotCol := BGRA(32, 92, 184, 255); end;
        1: begin TopCol := BGRA(64, 216, 168, 255); BotCol := BGRA(24, 122, 98, 255); end;
        2: begin TopCol := BGRA(255, 198, 72, 255); BotCol := BGRA(176, 108, 24, 255); end;
      else
           begin TopCol := BGRA(172, 114, 248, 255); BotCol := BGRA(94, 48, 166, 255); end;
      end;
    end;

    if BarH >= 1.0 then
    begin
      Grad := TBGRAGradientScanner.Create(
        TopCol, BotCol, gtLinear,
        PointF(BarX, BaseY - BarH), PointF(BarX, BaseY), True, True
      );
      try
        ABmp.FillRoundRectAntialias(
          BarX, BaseY - BarH, BarX + BarW, BaseY,
          VS(ACtx, 3), VS(ACtx, 3), Grad
        );
      finally
        Grad.Free;
      end;
      ABmp.RoundRectAntialias(
        BarX, BaseY - BarH, BarX + BarW, BaseY,
        VS(ACtx, 3), VS(ACtx, 3), BGRA(255, 255, 255, 90), VS(ACtx, 1.0)
      );
    end;

    // Percentage above each column
    PctR := Rect(
      Round(BarX - VS(ACtx, 8)),
      Round(BaseY - BarH - VS(ACtx, 20)),
      Round(BarX + BarW + VS(ACtx, 8)),
      Round(BaseY - BarH - VS(ACtx, 2))
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 12)), True);
    ABmp.TextRect(PctR, Format('%d%%', [Round(Val)]), taCenter, BGRABitmapTypes.tlBottom,
      IfThen(I = MaxIdx, 0, 0) + 0); // clean pixel pass below
    if I = MaxIdx then
      ABmp.TextRect(PctR, Format('%d%%', [Round(Val)]), taCenter, BGRABitmapTypes.tlBottom, UITheme.GoldLight)
    else
      ABmp.TextRect(PctR, Format('%d%%', [Round(Val)]), taCenter, BGRABitmapTypes.tlBottom, UITheme.TextPrimary);

    // Bottom axis label ("A: 12%")
    LegendR := Rect(
      Round(BarX - VS(ACtx, 9)),
      Round(BaseY + VS(ACtx, 4)),
      Round(BarX + BarW + VS(ACtx, 9)),
      Round(SRect.Top + SRect.Height - VS(ACtx, 4))
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 10.5)), False);
    ABmp.TextRect(LegendR, Format('%s: %d%%', [OPT_CHARS[I], Round(Val)]),
      taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);
  end;
end;

procedure DrawActionPillButton(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; const ACaption: string; APrimaryGold, AEnabled,
  AHovered: Boolean; const AFontName: string; AFontSizeV: Single);
var
  SRect: TUIRectF;
  TopCol, BotCol, BorderCol, TextCol: TBGRAPixel;
  TextR: TRect;
begin
  SRect := VirtualToScreenRectF(ACtx, AVRect);

  if not AEnabled then
  begin
    TopCol := BGRA(14, 26, 52, 165);
    BotCol := BGRA(9, 18, 38, 165);
    BorderCol := BGRA(74, 92, 124, 130);
    TextCol := UITheme.TextMuted;
  end
  else if APrimaryGold then
  begin
    if AHovered then
    begin
      TopCol := BGRA(212, 128, 38, 250);
      BotCol := BGRA(146, 72, 18, 250);
      BorderCol := UITheme.GoldLight;
    end
    else
    begin
      TopCol := BGRA(156, 86, 26, 240);
      BotCol := BGRA(104, 48, 14, 245);
      BorderCol := UITheme.GoldMid;
    end;
    TextCol := BGRA(255, 246, 214, 255);
  end
  else
  begin
    if AHovered then
    begin
      TopCol := BGRA(32, 74, 136, 248);
      BotCol := BGRA(18, 46, 94, 250);
      BorderCol := UITheme.CyanBright;
    end
    else
    begin
      TopCol := BGRA(20, 46, 92, 236);
      BotCol := BGRA(12, 28, 60, 242);
      BorderCol := BGRA(98, 146, 206, 205);
    end;
    TextCol := UITheme.TextPrimary;
  end;

  DrawHexLozenge(
    ABmp, SRect, VS(ACtx, 8.0),
    TopCol, BotCol, BorderCol, VS(ACtx, 1.6),
    BorderCol, IfThen(AHovered and AEnabled, 0.35, 0.0)
  );

  TextR := Rect(
    Round(SRect.Left + VS(ACtx, 10)),
    Round(SRect.Top),
    Round(SRect.Left + SRect.Width - VS(ACtx, 10)),
    Round(SRect.Top + SRect.Height)
  );
  ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, AFontSizeV)), True);
  ABmp.TextRect(TextR, ACaption, taCenter, BGRABitmapTypes.tlCenter, TextCol);
end;

procedure DrawToolbarControl(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; AKind: TUIControlID; AActive, AHovered: Boolean;
  AVolumePercent: Integer);
var
  SRect: TUIRectF;
  FillCol, BorderCol, IconCol: TBGRAPixel;
  CX, CY, S, TrackL, TrackR, KnobX, Ang, GearR1, GearR2: Single;
  I: Integer;
begin
  SRect := VirtualToScreenRectF(ACtx, AVRect);
  CX := SRect.Left + (SRect.Width * 0.5);
  CY := SRect.Top + (SRect.Height * 0.5);
  S  := ACtx.UniformScale;

  if AHovered then
  begin
    FillCol := BGRA(30, 68, 124, 235);
    BorderCol := UITheme.CyanBright;
    IconCol := BGRA(255, 255, 255, 255);
  end
  else
  begin
    FillCol := BGRA(16, 36, 76, 215);
    BorderCol := BGRA(84, 134, 194, 175);
    IconCol := UITheme.TextSecondary;
  end;

  DrawGlassCard(ABmp, SRect, VS(ACtx, 6), FillCol, BorderCol, VS(ACtx, 1.3));

  case AKind of
    ucAudioMute:
      begin
        // Speaker cone
        ABmp.FillRectAntialias(CX - 7 * S, CY - 3 * S, CX - 3 * S, CY + 3 * S, IconCol);
        ABmp.DrawLineAntialias(CX - 3 * S, CY - 3 * S, CX + 2 * S, CY - 7 * S, IconCol, 1.8 * S);
        ABmp.DrawLineAntialias(CX - 3 * S, CY + 3 * S, CX + 2 * S, CY + 7 * S, IconCol, 1.8 * S);
        ABmp.DrawLineAntialias(CX + 2 * S, CY - 7 * S, CX + 2 * S, CY + 7 * S, IconCol, 1.8 * S);

        if AActive then // Muted cross
        begin
          ABmp.DrawLineAntialias(CX + 5 * S, CY - 4 * S, CX + 10 * S, CY + 4 * S, BGRA(255, 96, 96, 255), 1.8 * S);
          ABmp.DrawLineAntialias(CX + 10 * S, CY - 4 * S, CX + 5 * S, CY + 4 * S, BGRA(255, 96, 96, 255), 1.8 * S);
        end
        else // Sound waves
        begin
          ABmp.DrawLineAntialias(CX + 5 * S, CY - 3 * S, CX + 5 * S, CY + 3 * S, UITheme.CyanBright, 1.6 * S);
          ABmp.DrawLineAntialias(CX + 8 * S, CY - 5 * S, CX + 8 * S, CY + 5 * S, UITheme.CyanBright, 1.6 * S);
        end;
      end;

    ucVolumeSlider:
      begin
        TrackL := SRect.Left + (10 * S);
        TrackR := SRect.Left + SRect.Width - (10 * S);
        if AVolumePercent < 0 then AVolumePercent := 0;
        if AVolumePercent > 100 then AVolumePercent := 100;
        KnobX := TrackL + ((TrackR - TrackL) * (AVolumePercent / 100.0));

        ABmp.DrawLineAntialias(TrackL, CY, TrackR, CY, BGRA(64, 96, 146, 200), 3.0 * S);
        ABmp.DrawLineAntialias(TrackL, CY, KnobX, CY, UITheme.CyanBright, 3.0 * S);
        ABmp.FillEllipseAntialias(KnobX, CY, 4.5 * S, 4.5 * S, BGRA(235, 248, 255, 255));
      end;

    ucFullscreen:
      begin
        // 4 corner bracket marks
        ABmp.DrawLineAntialias(CX - 7 * S, CY - 6 * S, CX - 3 * S, CY - 6 * S, IconCol, 1.7 * S);
        ABmp.DrawLineAntialias(CX - 7 * S, CY - 6 * S, CX - 7 * S, CY - 2 * S, IconCol, 1.7 * S);

        ABmp.DrawLineAntialias(CX + 7 * S, CY - 6 * S, CX + 3 * S, CY - 6 * S, IconCol, 1.7 * S);
        ABmp.DrawLineAntialias(CX + 7 * S, CY - 6 * S, CX + 7 * S, CY - 2 * S, IconCol, 1.7 * S);

        ABmp.DrawLineAntialias(CX - 7 * S, CY + 6 * S, CX - 3 * S, CY + 6 * S, IconCol, 1.7 * S);
        ABmp.DrawLineAntialias(CX - 7 * S, CY + 6 * S, CX - 7 * S, CY + 2 * S, IconCol, 1.7 * S);

        ABmp.DrawLineAntialias(CX + 7 * S, CY + 6 * S, CX + 3 * S, CY + 6 * S, IconCol, 1.7 * S);
        ABmp.DrawLineAntialias(CX + 7 * S, CY + 6 * S, CX + 7 * S, CY + 2 * S, IconCol, 1.7 * S);
      end;

    ucSettings:
      begin
        // Gear ring + 8 teeth
        GearR1 := 5.2 * S;
        GearR2 := 8.2 * S;
        for I := 0 to 7 do
        begin
          Ang := (I / 8.0) * 2.0 * Pi;
          ABmp.DrawLineAntialias(
            CX + Cos(Ang) * GearR1, CY + Sin(Ang) * GearR1,
            CX + Cos(Ang) * GearR2, CY + Sin(Ang) * GearR2,
            IconCol, 2.2 * S
          );
        end;
        ABmp.EllipseAntialias(CX, CY, GearR1, GearR1, IconCol, 2.2 * S);
        ABmp.FillEllipseAntialias(CX, CY, 2.2 * S, 2.2 * S, FillCol);
      end;
  end;
end;

procedure DrawMenuHexButton(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
  const AVRect: TUIRectF; const ACaption, ASubCaption: string;
  AAccentGold, AHovered, AEnabled: Boolean; const AFontName: string);
var
  SRect: TUIRectF;
  TopCol, BotCol, BorderCol, GlowCol, TextCol: TBGRAPixel;
  MainR, SubR: TRect;
begin
  SRect := VirtualToScreenRectF(ACtx, AVRect);

  if not AEnabled then
  begin
    TopCol := BGRA(14, 24, 48, 170);
    BotCol := BGRA(9, 16, 36, 170);
    BorderCol := BGRA(74, 92, 126, 140);
    GlowCol := BGRA(0, 0, 0, 0);
    TextCol := UITheme.TextMuted;
  end
  else if AAccentGold then
  begin
    TopCol := BGRA(IfThen(AHovered, 232, 198), IfThen(AHovered, 162, 134), IfThen(AHovered, 48, 34), 250);
    BotCol := BGRA(138, 82, 18, 250);
    BorderCol := UITheme.GoldLight;
    GlowCol := UITheme.GoldLight;
    TextCol := BGRA(255, 252, 236, 255);
  end
  else
  begin
    TopCol := BGRA(IfThen(AHovered, 30, 18), IfThen(AHovered, 72, 44), IfThen(AHovered, 144, 94), 245);
    BotCol := BGRA(11, 26, 62, 248);
    BorderCol := IfThen(AHovered, 0, 0) + 0;
    if AHovered then
      BorderCol := UITheme.CyanBright
    else
      BorderCol := UITheme.GoldMid;
    GlowCol := UITheme.CyanBright;
    TextCol := UITheme.TextPrimary;
  end;

  DrawHexLozenge(
    ABmp, SRect, VS(ACtx, 20.0),
    TopCol, BotCol, BorderCol, VS(ACtx, 2.2),
    GlowCol, IfThen(AHovered and AEnabled, 0.55, 0.10)
  );

  if ASubCaption <> '' then
  begin
    MainR := Rect(
      Round(SRect.Left + VS(ACtx, 24)),
      Round(SRect.Top + VS(ACtx, 6)),
      Round(SRect.Left + SRect.Width - VS(ACtx, 24)),
      Round(SRect.Top + SRect.Height * 0.62)
    );
    SubR := Rect(
      Round(SRect.Left + VS(ACtx, 24)),
      Round(SRect.Top + SRect.Height * 0.58),
      Round(SRect.Left + SRect.Width - VS(ACtx, 24)),
      Round(SRect.Top + SRect.Height - VS(ACtx, 5))
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 17.5)), True);
    ABmp.TextRect(MainR, ACaption, taCenter, BGRABitmapTypes.tlCenter, TextCol);

    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 11.5)), False);
    ABmp.TextRect(SubR, ASubCaption, taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);
  end
  else
  begin
    MainR := Rect(
      Round(SRect.Left + VS(ACtx, 24)),
      Round(SRect.Top),
      Round(SRect.Left + SRect.Width - VS(ACtx, 24)),
      Round(SRect.Top + SRect.Height)
    );
    ApplyUIFont(ABmp, AFontName, Round(VS(ACtx, 17.5)), True);
    ABmp.TextRect(MainR, ACaption, taCenter, BGRABitmapTypes.tlCenter, TextCol);
  end;
end;

initialization
  InitThemePalette;

end.

