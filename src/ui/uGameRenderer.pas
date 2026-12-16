unit uGameRenderer;

{$mode objfpc}{$H+}

interface

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ENDIF}
  Classes,
  SysUtils,
  Types,
  Math,
  Graphics,
  BGRABitmap,
  BGRABitmapTypes,
  BGRAGradientScanner,
  uGameTypes,
  uGameEngine,
  uAnimationEngine,
  uUIElements,
  uLocalization,
  uAudioManager,
  uGeminiService,
  uHistoryRepo;

type
  { TGameRenderer
    60 FPS proportional BGRABitmap rendering engine (1280x720 virtual design space).
    Follows strict 5-layer Z-order composition:
      1. Cached studio backdrop + animated sweeping spotlights
      2. Top header, lifelines, adaptive timer, toolbar & right prize ladder
      3. Question hexagon & 4 option lozenges
      4. Interactive overlays (Phone AI, Ask Audience, Fact Card, Leaderboard, Modals)
      5. Warning vignette & celebration particle layer }
  TGameRenderer = class
  private
    FFontName: string;
    FLoadedFontFiles: TStringList;

    // Preloaded visual assets (graceful vector fallback when PNGs are absent)
    FStudioBgSrc: TBGRABitmap;
    FStudioBgCache: TBGRABitmap;
    FCachedWidth: Integer;
    FCachedHeight: Integer;
    FLogoImg: TBGRABitmap;
    FAvatarImg: TBGRABitmap;

    // Unified hit-testing & hover tracking
    FHitRegistry: TUIHitRegistry;
    FHoveredControl: TUIControlID;
    FLastScaleCtx: TUIScaleContext;

    // HUD runtime telemetry & transient overlays
    FCurrentFPS: Integer;
    FIsFullscreen: Boolean;
    FStatusBannerText: string;
    FStatusBannerIsError: Boolean;
    FStatusBannerTimer: Single;

    // In-canvas Leaderboard overlay state
    FShowLeaderboard: Boolean;
    FLeaderboardCache: TGameSessionArray;

    function ResolveAssetDir(const ADir, ADefaultRel: string): string;
    procedure RegisterCustomFonts(const AFontsDir: string);
    procedure UnregisterCustomFonts;
    procedure LoadImages(const AImagesDir: string);
    procedure RebuildBackgroundCache(AWidth, AHeight: Integer);

    // Layer 1: Studio background & sweeping beams
    procedure DrawBackgroundLayer(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AAnim: TAnimationEngine);

    // Layer 2: Top bar, brand identity, lifelines, timer, toolbar & right prize ladder
    procedure DrawBrandHeader(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine);
    procedure DrawTopToolbar(ABmp: TBGRABitmap; const ACtx: TUIScaleContext);
    procedure DrawLifelineBar(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine; AAnim: TAnimationEngine);
    procedure DrawPrizeLadderSidebar(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine; AAnim: TAnimationEngine);

    // Layer 3: Gameplay stage (Question, Options A-D, Footer)
    procedure DrawGameplayStage(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine; AAnim: TAnimationEngine);
    procedure DrawFooterBar(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine);

    // Layer 4: Interactive & Modal Overlays
    procedure DrawMainMenuScreen(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine; AAnim: TAnimationEngine);
    procedure DrawLifelineResultPanels(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine; AAnim: TAnimationEngine);
    procedure DrawFactCardModal(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine);
    procedure DrawEndGameModal(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine; AAnim: TAnimationEngine);
    procedure DrawLeaderboardModal(ABmp: TBGRABitmap; const ACtx: TUIScaleContext);
    procedure DrawCustomPackLoadingModal(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AEngine: TGameEngine; AAnim: TAnimationEngine);
    procedure DrawStatusToast(ABmp: TBGRABitmap; const ACtx: TUIScaleContext);

    // Layer 5: Tension vignette & victory/milestone particles
    procedure DrawWarningVignette(ABmp: TBGRABitmap; AAlpha: Single);
    procedure DrawParticlesLayer(ABmp: TBGRABitmap; const ACtx: TUIScaleContext;
      AAnim: TAnimationEngine);
  public
    constructor Create;
    destructor Destroy; override;

    // Loads fonts and bitmap assets based on TAppConfig paths
    procedure InitializeAssets(const AConfig: TAppConfig);

    // Per-frame lightweight UI timer tick (toast fadeout)
    procedure UpdateUI(ADeltaSec: Double);

    // Main 60 FPS render entry point called from TBGRAVirtualScreen.OnRedraw
    procedure Render(ABmp: TBGRABitmap; AEngine: TGameEngine; AAnim: TAnimationEngine);

    // Unified hit-testing helpers for uMainForm mouse handlers
    function HitTest(AX, AY: Integer): TUIControlID; inline;
    function GetControlRect(AID: TUIControlID; out ARect: TRect): Boolean; inline;

    // Transient notification toast & Leaderboard modal controls
    procedure ShowStatusBanner(const AMessage: string; AIsError: Boolean = False;
      ADurationSec: Single = 4.0);
    procedure OpenLeaderboard;
    procedure CloseLeaderboard;

    property FontName: string read FFontName write FFontName;
    property HoveredControl: TUIControlID read FHoveredControl write FHoveredControl;
    property CurrentFPS: Integer read FCurrentFPS write FCurrentFPS;
    property IsFullscreen: Boolean read FIsFullscreen write FIsFullscreen;
    property ShowLeaderboard: Boolean read FShowLeaderboard;
    property LastScaleCtx: TUIScaleContext read FLastScaleCtx;
  end;

implementation

{$IFDEF MSWINDOWS}
const
  FR_PRIVATE = $10;

function AddFontResourceExA(lpszFilename: LPCSTR; fl: DWORD; pdv: Pointer): Integer;
  stdcall; external 'gdi32.dll' name 'AddFontResourceExA';
function RemoveFontResourceExA(lpFileName: LPCSTR; fl: DWORD; pdv: Pointer): BOOL;
  stdcall; external 'gdi32.dll' name 'RemoveFontResourceExA';
{$ENDIF}

const
  // Virtual 1280x720 Layout Coordinates (synchronized with GUI mockup)
  STAGE_DIVIDER_X  = 962.0;

  // 2x2 Option Grid coordinates
  OPTION_RECTS: array[TValidAnswerOption] of TUIRectF = (
    (Left: 54.0;  Top: 344.0; Width: 416.0; Height: 54.0), // A
    (Left: 498.0; Top: 344.0; Width: 416.0; Height: 54.0), // B
    (Left: 54.0;  Top: 418.0; Width: 416.0; Height: 54.0), // C
    (Left: 498.0; Top: 418.0; Width: 416.0; Height: 54.0)  // D
  );

  // Top Lifeline Hex Pills
  LIFELINE_RECTS: array[TLifelineType] of TUIRectF = (
    (Left: 518.0; Top: 32.0; Width: 88.0; Height: 48.0), // 50:50
    (Left: 630.0; Top: 32.0; Width: 88.0; Height: 48.0), // Ask Audience
    (Left: 742.0; Top: 32.0; Width: 88.0; Height: 48.0), // Phone a Friend
    (Left: 854.0; Top: 32.0; Width: 88.0; Height: 48.0)  // Switch Question
  );

{ TGameRenderer }

constructor TGameRenderer.Create;
begin
  inherited Create;
  FFontName := 'Segoe UI';
  FLoadedFontFiles := TStringList.Create;

  FStudioBgSrc := nil;
  FStudioBgCache := nil;
  FCachedWidth := 0;
  FCachedHeight := 0;
  FLogoImg := nil;
  FAvatarImg := nil;

  HitRegistryClear(FHitRegistry);
  FHoveredControl := ucNone;
  FCurrentFPS := 60;
  FIsFullscreen := False;
  FStatusBannerText := '';
  FStatusBannerIsError := False;
  FStatusBannerTimer := 0.0;

  FShowLeaderboard := False;
  FLeaderboardCache := nil;
end;

destructor TGameRenderer.Destroy;
begin
  UnregisterCustomFonts;
  FreeAndNil(FLoadedFontFiles);
  FreeAndNil(FAvatarImg);
  FreeAndNil(FLogoImg);
  FreeAndNil(FStudioBgCache);
  FreeAndNil(FStudioBgSrc);
  inherited Destroy;
end;

function TGameRenderer.ResolveAssetDir(const ADir, ADefaultRel: string): string;
var
  ExeDir, CleanDir: string;
begin
  ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  CleanDir := Trim(ADir);
  if CleanDir = '' then
    Result := ExeDir + ADefaultRel
  else if (Length(CleanDir) >= 2) and ((CleanDir[2] = ':') or (CleanDir[1] = PathDelim)) then
    Result := IncludeTrailingPathDelimiter(CleanDir)
  else
    Result := IncludeTrailingPathDelimiter(ExeDir + CleanDir);
end;

procedure TGameRenderer.RegisterCustomFonts(const AFontsDir: string);
{$IFDEF MSWINDOWS}
var
  RegPath, BoldPath: string;
  AddedCount: Integer;
begin
  UnregisterCustomFonts;
  AddedCount := 0;

  RegPath := IncludeTrailingPathDelimiter(AFontsDir) + 'Montserrat-Regular.ttf';
  if FileExists(RegPath) and (AddFontResourceExA(PAnsiChar(RegPath), FR_PRIVATE, nil) > 0) then
  begin
    FLoadedFontFiles.Add(RegPath);
    Inc(AddedCount);
  end;

  BoldPath := IncludeTrailingPathDelimiter(AFontsDir) + 'Montserrat-Bold.ttf';
  if FileExists(BoldPath) and (AddFontResourceExA(PAnsiChar(BoldPath), FR_PRIVATE, nil) > 0) then
  begin
    FLoadedFontFiles.Add(BoldPath);
    Inc(AddedCount);
  end;

  if AddedCount > 0 then
    FFontName := 'Montserrat'
  else
    FFontName := 'Segoe UI';
end;
{$ELSE}
begin
  FFontName := 'Sans';
end;
{$ENDIF}

procedure TGameRenderer.UnregisterCustomFonts;
{$IFDEF MSWINDOWS}
var
  I: Integer;
begin
  if FLoadedFontFiles = nil then
    Exit;
  for I := 0 to FLoadedFontFiles.Count - 1 do
    RemoveFontResourceExA(PAnsiChar(FLoadedFontFiles[I]), FR_PRIVATE, nil);
  FLoadedFontFiles.Clear;
end;
{$ELSE}
begin
  if FLoadedFontFiles <> nil then
    FLoadedFontFiles.Clear;
end;
{$ENDIF}

procedure TGameRenderer.LoadImages(const AImagesDir: string);
var
  Dir, Path: string;
begin
  Dir := IncludeTrailingPathDelimiter(AImagesDir);

  FreeAndNil(FStudioBgSrc);
  FreeAndNil(FStudioBgCache);
  FCachedWidth := 0;
  FCachedHeight := 0;

  Path := Dir + 'bg_studio.png';
  if FileExists(Path) then
  begin
    try
      FStudioBgSrc := TBGRABitmap.Create(Path);
    except
      FreeAndNil(FStudioBgSrc);
    end;
  end;

  FreeAndNil(FLogoImg);
  Path := Dir + 'logo_golden_ladder.png';
  if not FileExists(Path) then
    Path := Dir + 'logo_millionaire.png';
  if FileExists(Path) then
  begin
    try
      FLogoImg := TBGRABitmap.Create(Path);
    except
      FreeAndNil(FLogoImg);
    end;
  end;

  FreeAndNil(FAvatarImg);
  Path := Dir + 'avatar_friend.png';
  if FileExists(Path) then
  begin
    try
      FAvatarImg := TBGRABitmap.Create(Path);
    except
      FreeAndNil(FAvatarImg);
    end;
  end;
end;

procedure TGameRenderer.InitializeAssets(const AConfig: TAppConfig);
begin
  RegisterCustomFonts(ResolveAssetDir(AConfig.FontsDir, 'asset' + PathDelim + 'fonts' + PathDelim));
  LoadImages(ResolveAssetDir(AConfig.ImagesDir, 'asset' + PathDelim + 'images' + PathDelim));
end;

procedure TGameRenderer.RebuildBackgroundCache(AWidth, AHeight: Integer);
var
  Grad: TBGRAGradientScanner;
  CX, CY, MaxR: Single;
  RingIdx: Integer;
  Resampled: TBGRABitmap;
begin
  if (AWidth <= 0) or (AHeight <= 0) then
    Exit;

  FreeAndNil(FStudioBgCache);
  FStudioBgCache := TBGRABitmap.Create(AWidth, AHeight, UITheme.BgNavyDark);
  FCachedWidth := AWidth;
  FCachedHeight := AHeight;

  if FStudioBgSrc <> nil then
  begin
    Resampled := FStudioBgSrc.Resample(AWidth, AHeight, rmFineResample) as TBGRABitmap;
    try
      FStudioBgCache.PutImage(0, 0, Resampled, dmSet);
      // Apply subtle navy studio tint so UI hexagons remain high-contrast
      FStudioBgCache.FillRect(0, 0, AWidth, AHeight, BGRA(8, 18, 42, 118), dmDrawWithTransparency);
    finally
      Resampled.Free;
    end;
  end
  else
  begin
    // Procedural TV studio dome gradient fallback
    CX := AWidth * 0.42;
    CY := AHeight * 0.36;
    MaxR := Sqrt(Sqr(AWidth) + Sqr(AHeight)) * 0.72;

    Grad := TBGRAGradientScanner.Create(
      BGRA(22, 54, 114, 255),
      BGRA(6, 13, 34, 255),
      gtRadial,
      PointF(CX, CY),
      PointF(CX + MaxR, CY),
      True, True
    );
    try
      FStudioBgCache.FillRect(0, 0, AWidth, AHeight, Grad, dmSet);
    finally
      Grad.Free;
    end;

    // Subtle concentric architectural studio arches
    for RingIdx := 1 to 4 do
      FStudioBgCache.EllipseAntialias(
        CX, CY,
        MaxR * (0.18 * RingIdx), MaxR * (0.14 * RingIdx),
        BGRA(88, 152, 230, 18), 2.0
      );
  end;
end;

procedure TGameRenderer.UpdateUI(ADeltaSec: Double);
begin
  if FStatusBannerTimer > 0.0 then
  begin
    FStatusBannerTimer := FStatusBannerTimer - Single(ADeltaSec);
    if FStatusBannerTimer <= 0.0 then
    begin
      FStatusBannerTimer := 0.0;
      FStatusBannerText := '';
    end;
  end;
end;

procedure TGameRenderer.ShowStatusBanner(const AMessage: string;
  AIsError: Boolean; ADurationSec: Single);
begin
  FStatusBannerText := Trim(AMessage);
  FStatusBannerIsError := AIsError;
  FStatusBannerTimer := ADurationSec;
end;

procedure TGameRenderer.OpenLeaderboard;
begin
  FLeaderboardCache := HistoryRepo.GetLeaderboard(10);
  FShowLeaderboard := True;
end;

procedure TGameRenderer.CloseLeaderboard;
begin
  FShowLeaderboard := False;
end;

function TGameRenderer.HitTest(AX, AY: Integer): TUIControlID;
begin
  Result := HitRegistryTest(FHitRegistry, AX, AY);
end;

function TGameRenderer.GetControlRect(AID: TUIControlID; out ARect: TRect): Boolean;
begin
  Result := HitRegistryGetRect(FHitRegistry, AID, ARect);
end;

procedure TGameRenderer.DrawBackgroundLayer(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AAnim: TAnimationEngine);
var
  BeamPts: ArrayOfTPointF;
  Sway1, Sway2: Single;
  Grad: TBGRAGradientScanner;
begin
  if (FStudioBgCache = nil) or (FCachedWidth <> ABmp.Width) or (FCachedHeight <> ABmp.Height) then
    RebuildBackgroundCache(ABmp.Width, ABmp.Height);

  ABmp.PutImage(0, 0, FStudioBgCache, dmSet);

  // Subtle animated studio ceiling spotlights (2 diagonal light cones)
  Sway1 := Sin(AAnim.SpotlightPhase) * 90.0;
  Sway2 := Cos(AAnim.SpotlightPhase * 0.85) * 85.0;

  SetLength(BeamPts, 4);

  // Left cyan spotlight cone
  BeamPts[0] := PointF(VX(ACtx, 85), VY(ACtx, 140));
  BeamPts[1] := PointF(VX(ACtx, 125), VY(ACtx, 140));
  BeamPts[2] := PointF(VX(ACtx, 430 + Sway1), VY(ACtx, 660));
  BeamPts[3] := PointF(VX(ACtx, 210 + Sway1), VY(ACtx, 660));
  Grad := TBGRAGradientScanner.Create(
    BGRA(88, 198, 255, 34), BGRA(88, 198, 255, 0),
    gtLinear, BeamPts[0], BeamPts[2], True, True
  );
  try
    ABmp.FillPolyAntialias(BeamPts, Grad);
  finally
    Grad.Free;
  end;

  // Right gold/blue spotlight cone
  BeamPts[0] := PointF(VX(ACtx, 845), VY(ACtx, 140));
  BeamPts[1] := PointF(VX(ACtx, 885), VY(ACtx, 140));
  BeamPts[2] := PointF(VX(ACtx, 740 + Sway2), VY(ACtx, 660));
  BeamPts[3] := PointF(VX(ACtx, 520 + Sway2), VY(ACtx, 660));
  Grad := TBGRAGradientScanner.Create(
    BGRA(124, 186, 255, 30), BGRA(124, 186, 255, 0),
    gtLinear, BeamPts[0], BeamPts[3], True, True
  );
  try
    ABmp.FillPolyAntialias(BeamPts, Grad);
  finally
    Grad.Free;
  end;
end;

procedure TGameRenderer.DrawBrandHeader(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine);
var
  LogoCX, LogoCY, LogoR: Single;
  LogoRect, TitleR, SubR, TechR, LangPillR: TRect;
  LangV, LangS: TUIRectF;
  ApiStatus, TechLine: string;
  OnlineCol: TBGRAPixel;
begin
  // Top-left header dark bar gradient
  ABmp.FillRectAntialias(
    VX(ACtx, 0), VY(ACtx, 0), VX(ACtx, STAGE_DIVIDER_X), VY(ACtx, 148),
    BGRA(8, 18, 44, 195)
  );

  // Circular Golden Ladder Emblem
  LogoCX := VX(ACtx, 58);
  LogoCY := VY(ACtx, 64);
  LogoR  := VS(ACtx, 36);

  if FLogoImg <> nil then
  begin
    LogoRect := Rect(
      Round(LogoCX - LogoR), Round(LogoCY - LogoR),
      Round(LogoCX + LogoR), Round(LogoCY + LogoR)
    );
    ABmp.StretchPutImage(LogoRect, FLogoImg, dmDrawWithTransparency);
  end
  else
  begin
    // Crisp vector Golden Ladder medallion fallback
    ABmp.FillEllipseAntialias(LogoCX, LogoCY, LogoR, LogoR, BGRA(26, 46, 108, 255));
    ABmp.EllipseAntialias(LogoCX, LogoCY, LogoR, LogoR, UITheme.GoldLight, VS(ACtx, 2.4));
    ABmp.EllipseAntialias(LogoCX, LogoCY, LogoR * 0.78, LogoR * 0.78, UITheme.CyanBright, VS(ACtx, 1.4));
    LogoRect := Rect(
      Round(LogoCX - LogoR), Round(LogoCY - LogoR * 0.55),
      Round(LogoCX + LogoR), Round(LogoCY + LogoR * 0.55)
    );
    ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 9.5)), True);
    ABmp.TextRect(LogoRect, 'GOLDEN' + LineEnding + 'LADDER', taCenter,
      BGRABitmapTypes.tlCenter, UITheme.GoldLight);
  end;

  // Main Title & Tagline ("THE GOLDEN LADDER" / "10 Levels to the Grand Prize")
  TitleR := Rect(Round(VX(ACtx, 104)), Round(VY(ACtx, 26)), Round(VX(ACtx, 504)), Round(VY(ACtx, 48)));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 14)), True);
  ABmp.TextRect(TitleR, UpperCase(_T('app.subtitle', '10 LEVELS TO THE GRAND PRIZE')),
    taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.CyanBright);

  TitleR := Rect(Round(VX(ACtx, 104)), Round(VY(ACtx, 46)), Round(VX(ACtx, 504)), Round(VY(ACtx, 82)));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 27)), True);
  ABmp.TextRect(TitleR, _T('app.title', 'THE GOLDEN LADDER'),
    taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.GoldLight);

  SubR := Rect(Round(VX(ACtx, 105)), Round(VY(ACtx, 83)), Round(VX(ACtx, 504)), Round(VY(ACtx, 103)));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 12)), True);
  ABmp.TextRect(SubR, _T('app.tagline', '10 Levels to the Grand Prize'),
    taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);

  // Horizontal tech telemetry separator
  ABmp.DrawLineAntialias(
    VX(ACtx, 22), VY(ACtx, 114), VX(ACtx, 504), VY(ACtx, 114),
    BGRA(88, 134, 194, 110), VS(ACtx, 1.0)
  );

  // Tech telemetry bar (FPC • BGRABitmap • BASS • SQLite3 • Gemini • FPS)
  if Gemini.IsOnline then
  begin
    ApiStatus := 'ONLINE';
    OnlineCol := BGRA(74, 232, 146, 255);
  end
  else
  begin
    ApiStatus := 'OFFLINE';
    OnlineCol := UITheme.TextMuted;
  end;

  TechLine := Format('FPC 3.2 • BGRABitmap • BASS Audio • SQLite3 • Gemini [%s] • %d FPS',
    [ApiStatus, FCurrentFPS]);
  TechR := Rect(Round(VX(ACtx, 22)), Round(VY(ACtx, 118)), Round(VX(ACtx, 434)), Round(VY(ACtx, 138)));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 10.5)), False);
  ABmp.TextRect(TechR, TechLine, taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);

  // Live API status LED dot
  ABmp.FillEllipseAntialias(VX(ACtx, 438), VY(ACtx, 128), VS(ACtx, 3.2), VS(ACtx, 3.2), OnlineCol);

  // Interactive Instant Language Switcher Pill: ID/EN [EN]
  LangV := MakeRectF(448.0, 118.0, 62.0, 20.0);
  LangS := VirtualToScreenRectF(ACtx, LangV);
  if FHoveredControl = ucLanguageToggle then
    DrawGlassCard(ABmp, LangS, VS(ACtx, 4), BGRA(34, 74, 136, 235), UITheme.CyanBright, VS(ACtx, 1.3))
  else
    DrawGlassCard(ABmp, LangS, VS(ACtx, 4), BGRA(18, 40, 82, 210), BGRA(92, 146, 206, 170), VS(ACtx, 1.0));

  LangPillR := VirtualToScreenRect(ACtx, LangV);
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 10)), True);
  ABmp.TextRect(LangPillR, 'ID/EN [' + UpperCase(Loc.LangCode) + ']',
    taCenter, BGRABitmapTypes.tlCenter, UITheme.GoldLight);
  HitRegistryAdd(FHitRegistry, ucLanguageToggle, LangPillR, True);

  // Avoid unused parameter hint when in menu
  if AEngine = nil then
    Exit;
end;

procedure TGameRenderer.DrawTopToolbar(ABmp: TBGRABitmap; const ACtx: TUIScaleContext);
var
  MuteV, VolV, FullV, SetV: TUIRectF;
begin
  // Top-right controls matching GUI mockup
  MuteV := MakeRectF(1082.0, 26.0, 32.0, 26.0);
  VolV  := MakeRectF(1118.0, 26.0, 64.0, 26.0);
  FullV := MakeRectF(1188.0, 26.0, 32.0, 26.0);
  SetV  := MakeRectF(1226.0, 26.0, 32.0, 26.0);

  DrawToolbarControl(ABmp, ACtx, MuteV, ucAudioMute, Audio.Muted,
    FHoveredControl = ucAudioMute);
  HitRegistryAdd(FHitRegistry, ucAudioMute, VirtualToScreenRect(ACtx, MuteV), True);

  DrawToolbarControl(ABmp, ACtx, VolV, ucVolumeSlider, False,
    FHoveredControl = ucVolumeSlider, Audio.MasterVolume);
  HitRegistryAdd(FHitRegistry, ucVolumeSlider, VirtualToScreenRect(ACtx, VolV), True);

  DrawToolbarControl(ABmp, ACtx, FullV, ucFullscreen, FIsFullscreen,
    FHoveredControl = ucFullscreen);
  HitRegistryAdd(FHitRegistry, ucFullscreen, VirtualToScreenRect(ACtx, FullV), True);

  DrawToolbarControl(ABmp, ACtx, SetV, ucSettings, False,
    FHoveredControl = ucSettings);
  HitRegistryAdd(FHitRegistry, ucSettings, VirtualToScreenRect(ACtx, SetV), True);
end;

procedure TGameRenderer.DrawLifelineBar(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine; AAnim: TAnimationEngine);
const
  CTRL_IDS: array[TLifelineType] of TUIControlID = (
    ucLifeline5050, ucLifelineAudience, ucLifelinePhone, ucLifelineSwitch
  );
var
  LT: TLifelineType;
  Lbl, SubLbl: string;
  IsUsed, IsActive, IsAvail, IsHovered: Boolean;
  YMid: Single;
begin
  // Horizontal studio rail linking the 4 lifeline pills
  YMid := VY(ACtx, 56.0);
  DrawStudioConnector(ABmp, VX(ACtx, 558), YMid, VX(ACtx, 900), YMid, BGRA(88, 178, 214, 150), VS(ACtx, 2.0));

  for LT := Low(TLifelineType) to High(TLifelineType) do
  begin
    IsUsed := AEngine.Lifelines.IsUsed(LT);
    IsAvail := (AEngine.State = gsWaitingAnswer) and (not IsUsed);
    IsHovered := IsAvail and (FHoveredControl = CTRL_IDS[LT]);
    IsActive := False;
    Lbl := '';
    SubLbl := '';

    case LT of
      ltFiftyFifty:
        begin
          Lbl := '';
          IsActive := AEngine.Lifelines.IsFiftyFiftyActiveOnQuestion;
        end;
      ltAskAudience:
        begin
          Lbl := _T('lifelines.ask_audience', 'ASK AUDIENCE');
          IsActive := AEngine.Lifelines.State.AudiencePoll.Active;
        end;
      ltPhoneFriend:
        begin
          Lbl := _T('lifelines.phone_friend', 'PHONE A FRIEND');
          SubLbl := _T('lifelines.phone_friend_sub', '(GEMINI AI)');
          IsActive := AEngine.Lifelines.State.PhoneFriend.Active;
        end;
      ltSwitchQuestion:
        begin
          Lbl := _T('lifelines.switch_question', 'SWITCH QUESTION');
        end;
    end;

    DrawLifelineButton(
      ABmp, ACtx, LIFELINE_RECTS[LT], LT, Lbl, SubLbl,
      IsUsed, IsActive, IsHovered, AAnim.PulseAlpha, FFontName
    );
    HitRegistryAdd(FHitRegistry, CTRL_IDS[LT], VirtualToScreenRect(ACtx, LIFELINE_RECTS[LT]), IsAvail);
  end;
end;

procedure TGameRenderer.DrawPrizeLadderSidebar(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine; AAnim: TAnimationEngine);
var
  Lvl, RowIdx: Integer;
  ItemV: TUIRectF;
  PrizeText, SubBadge, ModeText, CounterText: string;
  IsCurrent, IsCleared, IsSafe: Boolean;
  FootR: TRect;
begin
  // Right sidebar panel container
  ABmp.FillRectAntialias(
    VX(ACtx, STAGE_DIVIDER_X), VY(ACtx, 0),
    VX(ACtx, VIRTUAL_WIDTH), VY(ACtx, VIRTUAL_HEIGHT),
    BGRA(8, 18, 42, 212)
  );
  ABmp.DrawLineAntialias(
    VX(ACtx, STAGE_DIVIDER_X), VY(ACtx, 0),
    VX(ACtx, STAGE_DIVIDER_X), VY(ACtx, VIRTUAL_HEIGHT),
    BGRA(84, 134, 198, 135), VS(ACtx, 1.5)
  );

  // Horizontal divider separating timer/toolbar from ladder
  ABmp.DrawLineAntialias(
    VX(ACtx, STAGE_DIVIDER_X + 12), VY(ACtx, 146),
    VX(ACtx, VIRTUAL_WIDTH - 12), VY(ACtx, 146),
    BGRA(84, 134, 198, 110), VS(ACtx, 1.2)
  );

  // Top-right Adaptive Timer gauge
  DrawAdaptiveTimer(
    ABmp, ACtx,
    1026.0, 82.0, 40.0,
    AEngine.TimeRemaining, AEngine.TimeLimitSec,
    AEngine.Score.CurrentLevel, AEngine.IsTimerWarning, AAnim.PulseAlpha,
    _T('hud.adaptive_timer', 'ADAPTIVE TIMER'),
    _TF('hud.timer_sub', [AEngine.Score.CurrentLevel, GetAdaptiveTimeLimit(AEngine.Score.CurrentLevel)],
        'Level %d: %ds max'),
    FFontName
  );

  // 10 Prize Ladder hexagonal rows (Level 10 at top -> Level 1 at bottom)
  for Lvl := MAX_LEVELS downto MIN_LEVEL do
  begin
    RowIdx := MAX_LEVELS - Lvl; // 0..9
    ItemV := MakeRectF(982.0, 174.0 + (RowIdx * 49.5), 278.0, 42.0);

    IsCurrent := (Lvl = AEngine.Score.CurrentLevel);
    IsCleared := (Lvl <= AEngine.Score.HighestLevelCleared);
    IsSafe    := IsSafeHavenLevel(Lvl);

    PrizeText := FormatPrizeAmount(PRIZE_LADDER[Lvl], AEngine.CurrencySymbol);
    SubBadge := '';
    if IsCurrent then
      SubBadge := '◄ ' + _T('hud.current_level', 'CURRENT LEVEL')
    else if IsSafe then
      SubBadge := '★ ' + _T('hud.safe_haven', 'SAFE HAVEN');

    DrawPrizeLadderItem(
      ABmp, ACtx, ItemV, Lvl, PrizeText, SubBadge,
      IsCurrent, IsCleared, IsSafe, AAnim.PulseAlpha, FFontName
    );
  end;

  // Sidebar footer: MODE: CLASSIC LADDER • QUESTION X / Y
  case AEngine.GameMode of
    gmMarathon100: ModeText := _T('hud.mode_marathon', 'MODE: MARATHON 100');
    gmCustomAI:    ModeText := _T('hud.mode_custom', 'MODE: AI TOPIC');
  else
    ModeText := _T('hud.mode_classic', 'MODE: CLASSIC LADDER');
  end;

  CounterText := _TF('hud.question_counter',
    [AEngine.Score.GetCurrentQuestionNumber, AEngine.Score.GetTotalQuestionsForMode],
    'QUESTION %d / %d');

  FootR := Rect(
    Round(VX(ACtx, STAGE_DIVIDER_X + 10)),
    Round(VY(ACtx, 682)),
    Round(VX(ACtx, VIRTUAL_WIDTH - 10)),
    Round(VY(ACtx, 712))
  );
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 11.5)), True);
  ABmp.TextRect(FootR, ModeText + '  •  ' + CounterText,
    taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);
end;

procedure TGameRenderer.DrawGameplayStage(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine; AAnim: TAnimationEngine);
const
  OPT_CTRLS: array[TValidAnswerOption] of TUIControlID = (
    ucOptionA, ucOptionB, ucOptionC, ucOptionD
  );
var
  Trans: TQuestionTranslation;
  HeaderText: string;
  Opt: TValidAnswerOption;
  VisState: TOptionVisualState;
  ShowFinalPrompt, Clickable: Boolean;
  Row1Y, Row2Y: Single;
begin
  Trans := AEngine.GetActiveTranslation;

  // Top question header: LEVEL 5 • SCIENCE • Rp 32.000.000
  HeaderText := _TF('hud.level_header',
    [AEngine.Score.CurrentLevel, UpperCase(AEngine.CurrentQuestion.Category),
     AEngine.Score.FormatTargetPrize(AEngine.CurrencySymbol)],
    'LEVEL %d • %s • %s');

  DrawQuestionPanel(
    ABmp, ACtx, HeaderText, Trans.QuestionText, FFontName,
    AAnim.GetQuestionIntroProgress, AAnim.PulseAlpha
  );

  // Horizontal studio rails connecting option rows A-B and C-D
  Row1Y := VY(ACtx, OPTION_RECTS[aoA].Top + OPTION_RECTS[aoA].Height * 0.5);
  Row2Y := VY(ACtx, OPTION_RECTS[aoC].Top + OPTION_RECTS[aoC].Height * 0.5);

  DrawStudioConnector(ABmp, VX(ACtx, 0), Row1Y, VX(ACtx, STAGE_DIVIDER_X), Row1Y, UITheme.GoldMid, VS(ACtx, 2.0));
  DrawStudioConnector(ABmp, VX(ACtx, 0), Row2Y, VX(ACtx, STAGE_DIVIDER_X), Row2Y, UITheme.GoldMid, VS(ACtx, 2.0));

  // 4 Hexagonal Option Buttons (A, B, C, D)
  for Opt := aoA to aoD do
  begin
    VisState := AEngine.GetOptionVisualState(Opt);
    ShowFinalPrompt :=
      ((AEngine.State = gsWaitingAnswer) and (AEngine.PendingOption = Opt)) or
      ((AEngine.State = gsAnswerLocked) and (AEngine.SelectedOption = Opt));

    Clickable := (AEngine.State = gsWaitingAnswer) and
                 (not AEngine.Lifelines.IsOptionEliminated(Opt));

    DrawOptionButton(
      ABmp, ACtx, OPTION_RECTS[Opt], Opt, Trans.Options[Opt],
      VisState, ShowFinalPrompt,
      AAnim.GetOptionHoverAlpha(Opt),
      AAnim.GetOptionIntroProgress(Opt),
      AAnim.PulseAlpha, FFontName
    );

    HitRegistryAdd(FHitRegistry, OPT_CTRLS[Opt], VirtualToScreenRect(ACtx, OPTION_RECTS[Opt]), Clickable);
  end;

  // Interactive Lifeline Result Cards (Phone a Friend & Ask the Audience)
  DrawLifelineResultPanels(ABmp, ACtx, AEngine, AAnim);
end;

procedure TGameRenderer.DrawLifelineResultPanels(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine; AAnim: TAnimationEngine);
var
  PhoneV, AudV, CommV, CommS: TUIRectF;
  PhoneRes: TPhoneFriendResult;
  AudPoll: TAudiencePollResult;
  ToneKey, ToneStr, ConfStr, VisibleDlg: string;
  AnimVals: array[0..3] of Single;
  FinalVals: array[0..3] of Integer;
  ElimFlags: array[0..3] of Boolean;
  Opt: TValidAnswerOption;
  Idx: Integer;
  CommR: TRect;
begin
  PhoneRes := AEngine.Lifelines.State.PhoneFriend;
  AudPoll  := AEngine.Lifelines.State.AudiencePoll;

  PhoneV := MakeRectF(54.0, 502.0, 570.0, 152.0);
  AudV   := MakeRectF(638.0, 502.0, 276.0, 152.0);

  if PhoneRes.Active then
  begin
    case PhoneRes.Directive of
      pdConfidentCorrect: ToneKey := 'lifelines.tone_confident';
      pdPlausibleWrong:   ToneKey := 'lifelines.tone_wrong';
    else
      ToneKey := 'lifelines.tone_hesitant';
    end;

    ToneStr := _TF('lifelines.tone_label', [_T(ToneKey, PhoneRes.MoodTone)], 'Tone: %s');
    ConfStr := _TF('lifelines.confidence_label', [PhoneRes.ConfidencePercent], 'Confidence: %d%%');

    if PhoneRes.IsLoading then
      VisibleDlg := _T('lifelines.connecting_ai', 'Calling friend via Gemini AI...')
    else
      VisibleDlg := AAnim.GetVisiblePhoneText(PhoneRes.FullDialogue);

    DrawPhoneFriendPanel(
      ABmp, ACtx, PhoneV,
      _T('lifelines.active_phone_title', 'LIFELINE ACTIVE: PHONE A FRIEND (GEMINI AI)'),
      ConfStr, ToneStr, VisibleDlg,
      PhoneRes, FAvatarImg, AAnim.PulseAlpha, FFontName
    );
  end
  else if Trim(AEngine.HostCommentary) <> '' then
  begin
    // Dynamic Host Commentary card occupies the lower-left dock when Phone AI is inactive
    CommV := MakeRectF(54.0, 536.0, IfThen(AudPoll.Active, 570.0, 860.0), 84.0);
    CommS := VirtualToScreenRectF(ACtx, CommV);
    DrawGlassCard(
      ABmp, CommS, VS(ACtx, 10),
      BGRA(12, 26, 58, 195),
      BGRA(82, 134, 196, 155),
      VS(ACtx, 1.4)
    );
    CommR := Rect(
      Round(CommS.Left + VS(ACtx, 18)), Round(CommS.Top + VS(ACtx, 8)),
      Round(CommS.Left + CommS.Width - VS(ACtx, 18)), Round(CommS.Top + VS(ACtx, 26))
    );
    ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 11)), True);
    ABmp.TextRect(CommR, 'STUDIO HOST', taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.GoldLight);

    CommR := Rect(
      Round(CommS.Left + VS(ACtx, 18)), Round(CommS.Top + VS(ACtx, 28)),
      Round(CommS.Left + CommS.Width - VS(ACtx, 18)), Round(CommS.Top + CommS.Height - VS(ACtx, 10))
    );
    ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 14.5)), False);
    ABmp.TextRect(CommR, '"' + AEngine.HostCommentary + '"',
      taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.TextPrimary);
  end;

  if AudPoll.Active then
  begin
    for Opt := aoA to aoD do
    begin
      Idx := Ord(Opt) - Ord(aoA);
      AnimVals[Idx] := AAnim.GetAudienceBarValue(Opt);
      FinalVals[Idx] := AudPoll.Percentages[Opt];
      ElimFlags[Idx] := AEngine.Lifelines.IsOptionEliminated(Opt);
    end;

    DrawAudiencePollPanel(
      ABmp, ACtx, AudV,
      _T('lifelines.active_audience_title', 'ASK THE AUDIENCE (REMOTE POLL)'),
      AnimVals, FinalVals, ElimFlags, FFontName
    );
  end;
end;

procedure TGameRenderer.DrawFooterBar(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine);
var
  WalkV, FactV: TUIRectF;
  WalkText, FactText, Telemetry: string;
  CanWalk, CanFact: Boolean;
  TelR: TRect;
begin
  // Bottom studio dock bar
  ABmp.FillRectAntialias(
    VX(ACtx, 0), VY(ACtx, 672), VX(ACtx, STAGE_DIVIDER_X), VY(ACtx, VIRTUAL_HEIGHT),
    BGRA(7, 15, 36, 226)
  );
  ABmp.DrawLineAntialias(
    VX(ACtx, 0), VY(ACtx, 672), VX(ACtx, STAGE_DIVIDER_X), VY(ACtx, 672),
    BGRA(84, 134, 198, 125), VS(ACtx, 1.3)
  );

  // Left Action Pill 1: Walk Away
  WalkV := MakeRectF(18.0, 680.0, 260.0, 32.0);
  CanWalk := AEngine.CanWalkAway;
  WalkText := '[' + _TF('hud.walk_away',
    [AEngine.Score.FormatWalkAwayPrize(AEngine.CurrencySymbol)],
    'WALK AWAY (TAKE %s)') + ']';
  DrawActionPillButton(
    ABmp, ACtx, WalkV, WalkText, True, CanWalk,
    CanWalk and (FHoveredControl = ucWalkAway), FFontName, 12.0
  );
  HitRegistryAdd(FHitRegistry, ucWalkAway, VirtualToScreenRect(ACtx, WalkV), CanWalk);

  // Left Action Pill 2: Fact Card or Next Question during Reveal
  FactV := MakeRectF(290.0, 680.0, 224.0, 32.0);
  if (AEngine.State = gsRevealResult) and (not AEngine.FactCardVisible) then
  begin
    FactText := '[' + _T('result.next_question', 'NEXT QUESTION') + ' ►]';
    DrawActionPillButton(
      ABmp, ACtx, FactV, FactText, True, True,
      FHoveredControl = ucNextQuestion, FFontName, 12.0
    );
    HitRegistryAdd(FHitRegistry, ucNextQuestion, VirtualToScreenRect(ACtx, FactV), True);
  end
  else
  begin
    CanFact := AEngine.CanToggleFactCard;
    FactText := '[' + _T('hud.fact_card', 'FACT CARD: EXPLANATION') + ']';
    DrawActionPillButton(
      ABmp, ACtx, FactV, FactText, False, CanFact,
      CanFact and (FHoveredControl = ucFactCard), FFontName, 12.0
    );
    HitRegistryAdd(FHitRegistry, ucFactCard, VirtualToScreenRect(ACtx, FactV), CanFact);
  end;

  // Footer diagnostic telemetry matching mockup
  Telemetry := Format('STATE: %s  •  DB: game_database.db  •  AUDIO: %s',
    [Copy(GameStateToStr(AEngine.State), 7, MaxInt), Audio.GetCurrentBGMName]);
  TelR := Rect(
    Round(VX(ACtx, 526)), Round(VY(ACtx, 680)),
    Round(VX(ACtx, STAGE_DIVIDER_X - 10)), Round(VY(ACtx, 712))
  );
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 11)), False);
  ABmp.TextRect(TelR, Telemetry, taRightJustify, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);
end;

procedure TGameRenderer.DrawMainMenuScreen(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine; AAnim: TAnimationEngine);
var
  CardV, CardS, BtnV: TUIRectF;
  LogoCX, LogoCY, LogoR: Single;
  TitleR, TagR, PlayerR: TRect;
begin
  // Top brand header & toolbar remain accessible from Main Menu
  DrawBrandHeader(ABmp, ACtx, AEngine);
  DrawTopToolbar(ABmp, ACtx);

  // Centered glass command console
  CardV := MakeRectF(276.0, 152.0, 728.0, 524.0);
  CardS := VirtualToScreenRectF(ACtx, CardV);
  DrawGlassCard(
    ABmp, CardS, VS(ACtx, 16),
    BGRA(10, 22, 52, 225),
    UITheme.GoldMid,
    VS(ACtx, 2.2)
  );

  // Decorative studio emblem & welcome header inside menu panel
  LogoCX := VX(ACtx, 640);
  LogoCY := VY(ACtx, 206);
  LogoR  := VS(ACtx, 30);
  if FLogoImg <> nil then
    ABmp.StretchPutImage(
      Rect(Round(LogoCX - LogoR), Round(LogoCY - LogoR), Round(LogoCX + LogoR), Round(LogoCY + LogoR)),
      FLogoImg, dmDrawWithTransparency
    )
  else
  begin
    ABmp.FillEllipseAntialias(LogoCX, LogoCY, LogoR, LogoR, BGRA(24, 52, 116, 255));
    ABmp.EllipseAntialias(LogoCX, LogoCY, LogoR, LogoR, UITheme.GoldLight, VS(ACtx, 2.6));
    ABmp.EllipseAntialias(LogoCX, LogoCY, LogoR * 0.78, LogoR * 0.78,
      BGRA(82, 218, 236, Byte(Round(150 + 85 * AAnim.PulseAlpha))), VS(ACtx, 1.8));
  end;

  TitleR := Rect(Round(VX(ACtx, 310)), Round(VY(ACtx, 240)), Round(VX(ACtx, 970)), Round(VY(ACtx, 272)));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 26)), True);
  ABmp.TextRect(TitleR, _T('app.title', 'THE GOLDEN LADDER'),
    taCenter, BGRABitmapTypes.tlCenter, UITheme.GoldLight);

  TagR := Rect(Round(VX(ACtx, 310)), Round(VY(ACtx, 270)), Round(VX(ACtx, 970)), Round(VY(ACtx, 290)));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 13.5)), True);
  ABmp.TextRect(TagR, _T('app.tagline', '10 Levels to the Grand Prize'),
    taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);

  PlayerR := Rect(Round(VX(ACtx, 310)), Round(VY(ACtx, 292)), Round(VX(ACtx, 970)), Round(VY(ACtx, 312)));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 12.5)), False);
  ABmp.TextRect(PlayerR,
    Format('CONTESTANT: %s   •   HIGHEST PRIZE: %s',
      [UpperCase(AEngine.PlayerName),
       FormatPrizeAmount(HistoryRepo.GetHighestScore, AEngine.CurrencySymbol)]),
    taCenter, BGRABitmapTypes.tlCenter, UITheme.CyanBright);

  // Primary Play Modes (3 full-width hex buttons)
  BtnV := MakeRectF(352.0, 324.0, 576.0, 52.0);
  DrawMenuHexButton(ABmp, ACtx, BtnV,
    _T('menu.play_classic', 'PLAY CLASSIC LADDER (10 QUESTIONS)'),
    'Climb Levels 1-10 with Safe Havens at Level 3 & Level 7',
    True, FHoveredControl = ucMenuClassic, not AEngine.IsGeneratingCustomPack, FFontName);
  HitRegistryAdd(FHitRegistry, ucMenuClassic, VirtualToScreenRect(ACtx, BtnV), not AEngine.IsGeneratingCustomPack);

  BtnV := MakeRectF(352.0, 388.0, 576.0, 52.0);
  DrawMenuHexButton(ABmp, ACtx, BtnV,
    _T('menu.play_marathon', 'MARATHON MODE (100 QUESTIONS)'),
    'Master 10 questions per tier across all 10 difficulty levels',
    False, FHoveredControl = ucMenuMarathon, not AEngine.IsGeneratingCustomPack, FFontName);
  HitRegistryAdd(FHitRegistry, ucMenuMarathon, VirtualToScreenRect(ACtx, BtnV), not AEngine.IsGeneratingCustomPack);

  BtnV := MakeRectF(352.0, 452.0, 576.0, 52.0);
  DrawMenuHexButton(ABmp, ACtx, BtnV,
    _T('menu.play_custom_ai', 'INSTANT CUSTOM TOPIC (GEMINI AI)'),
    'Generate 10 leveled questions on any topic using Gemini REST API',
    False, FHoveredControl = ucMenuCustomAI, not AEngine.IsGeneratingCustomPack, FFontName);
  HitRegistryAdd(FHitRegistry, ucMenuCustomAI, VirtualToScreenRect(ACtx, BtnV), not AEngine.IsGeneratingCustomPack);

  // Secondary Tools Row (2x2 compact hex buttons)
  BtnV := MakeRectF(352.0, 522.0, 278.0, 44.0);
  DrawMenuHexButton(ABmp, ACtx, BtnV,
    _T('menu.question_editor', 'QUESTION BANK EDITOR'), '',
    False, FHoveredControl = ucMenuEditor, True, FFontName);
  HitRegistryAdd(FHitRegistry, ucMenuEditor, VirtualToScreenRect(ACtx, BtnV), True);

  BtnV := MakeRectF(650.0, 522.0, 278.0, 44.0);
  DrawMenuHexButton(ABmp, ACtx, BtnV,
    _T('menu.leaderboard', 'LEADERBOARD'), '',
    False, FHoveredControl = ucMenuLeaderboard, True, FFontName);
  HitRegistryAdd(FHitRegistry, ucMenuLeaderboard, VirtualToScreenRect(ACtx, BtnV), True);

  BtnV := MakeRectF(352.0, 578.0, 278.0, 44.0);
  DrawMenuHexButton(ABmp, ACtx, BtnV,
    _T('menu.settings', 'SETTINGS'), '',
    False, FHoveredControl = ucMenuSettings, True, FFontName);
  HitRegistryAdd(FHitRegistry, ucMenuSettings, VirtualToScreenRect(ACtx, BtnV), True);

  BtnV := MakeRectF(650.0, 578.0, 278.0, 44.0);
  DrawMenuHexButton(ABmp, ACtx, BtnV,
    _T('menu.exit', 'EXIT'), '',
    False, FHoveredControl = ucMenuExit, True, FFontName);
  HitRegistryAdd(FHitRegistry, ucMenuExit, VirtualToScreenRect(ACtx, BtnV), True);
end;

procedure TGameRenderer.DrawFactCardModal(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine);
var
  CardV, CardS, NextBtnV, CloseBtnV: TUIRectF;
  TitleR, BodyR: TRect;
  Trans: TQuestionTranslation;
begin
  // Dim underlying stage
  ABmp.FillRect(0, 0, ABmp.Width, ABmp.Height, BGRA(4, 10, 26, 155), dmDrawWithTransparency);

  CardV := MakeRectF(220.0, 218.0, 540.0, 270.0);
  CardS := VirtualToScreenRectF(ACtx, CardV);
  DrawGlassCard(
    ABmp, CardS, VS(ACtx, 14),
    BGRA(12, 28, 66, 248),
    UITheme.CyanBright,
    VS(ACtx, 2.2)
  );

  TitleR := Rect(
    Round(CardS.Left + VS(ACtx, 22)), Round(CardS.Top + VS(ACtx, 16)),
    Round(CardS.Left + CardS.Width - VS(ACtx, 22)), Round(CardS.Top + VS(ACtx, 46))
  );
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 16)), True);
  ABmp.TextRect(TitleR, _T('hud.fact_card', 'FACT CARD: EXPLANATION'),
    taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.GoldLight);

  ABmp.DrawLineAntialias(
    CardS.Left + VS(ACtx, 20), CardS.Top + VS(ACtx, 52),
    CardS.Left + CardS.Width - VS(ACtx, 20), CardS.Top + VS(ACtx, 52),
    BGRA(82, 218, 236, 120), VS(ACtx, 1.2)
  );

  Trans := AEngine.GetActiveTranslation;
  BodyR := Rect(
    Round(CardS.Left + VS(ACtx, 24)), Round(CardS.Top + VS(ACtx, 64)),
    Round(CardS.Left + CardS.Width - VS(ACtx, 24)), Round(CardS.Top + CardS.Height - VS(ACtx, 72))
  );
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 17)), False);
  ABmp.TextRect(BodyR, Trans.Explanation, taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.TextPrimary);

  if AEngine.State = gsRevealResult then
  begin
    NextBtnV := MakeRectF(360.0, 434.0, 260.0, 38.0);
    DrawActionPillButton(
      ABmp, ACtx, NextBtnV,
      _T('result.next_question', 'NEXT QUESTION') + '  ►',
      True, True, FHoveredControl = ucNextQuestion, FFontName, 14.0
    );
    HitRegistryAdd(FHitRegistry, ucNextQuestion, VirtualToScreenRect(ACtx, NextBtnV), True);
  end
  else
  begin
    CloseBtnV := MakeRectF(410.0, 434.0, 160.0, 38.0);
    DrawActionPillButton(
      ABmp, ACtx, CloseBtnV, 'CLOSE',
      False, True, FHoveredControl = ucCloseOverlay, FFontName, 14.0
    );
    HitRegistryAdd(FHitRegistry, ucCloseOverlay, VirtualToScreenRect(ACtx, CloseBtnV), True);
  end;
end;

procedure TGameRenderer.DrawEndGameModal(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine; AAnim: TAnimationEngine);
var
  CardV, CardS, PlayV, MenuV: TUIRectF;
  TitleStr, PrizeStr, LevelStr: string;
  TitleCol, BorderCol: TBGRAPixel;
  TitleR, PrizeR, StatR: TRect;
begin
  ABmp.FillRect(0, 0, ABmp.Width, ABmp.Height, BGRA(4, 10, 26, 175), dmDrawWithTransparency);

  CardV := MakeRectF(260.0, 178.0, 760.0, 356.0);
  CardS := VirtualToScreenRectF(ACtx, CardV);

  case AEngine.EndReason of
    gerVictory:
      begin
        TitleStr := _T('result.victory_title', 'CONGRATULATIONS! YOU REACHED THE TOP OF THE GOLDEN LADDER!');
        TitleCol := UITheme.GoldLight;
        BorderCol := UITheme.GoldLight;
      end;
    gerWalkAway:
      begin
        TitleStr := _T('result.walk_away_title', 'YOU WALKED AWAY!');
        TitleCol := UITheme.CyanBright;
        BorderCol := UITheme.CyanBright;
      end;
    gerTimeUp:
      begin
        TitleStr := _T('result.time_up_title', 'TIME IS UP!');
        TitleCol := BGRA(255, 118, 118, 255);
        BorderCol := UITheme.CrimsonTop;
      end;
  else
    begin
      TitleStr := _T('result.game_over_title', 'GAME OVER');
      TitleCol := BGRA(255, 138, 128, 255);
      BorderCol := UITheme.GoldMid;
    end;
  end;

  DrawGlassCard(ABmp, CardS, VS(ACtx, 16), BGRA(10, 24, 56, 248), BorderCol, VS(ACtx, 2.6));

  TitleR := Rect(
    Round(CardS.Left + VS(ACtx, 24)), Round(CardS.Top + VS(ACtx, 28)),
    Round(CardS.Left + CardS.Width - VS(ACtx, 24)), Round(CardS.Top + VS(ACtx, 84))
  );
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 22)), True);
  ABmp.TextRect(TitleR, TitleStr, taCenter, BGRABitmapTypes.tlCenter, TitleCol);

  // Highlighted Final Prize Banner
  DrawHexLozenge(
    ABmp,
    VirtualToScreenRectF(ACtx, MakeRectF(360.0, 276.0, 560.0, 74.0)),
    VS(ACtx, 24.0),
    BGRA(20, 48, 104, 245), BGRA(12, 26, 62, 250),
    UITheme.GoldMid, VS(ACtx, 2.2),
    UITheme.GoldLight, 0.25 + (0.25 * AAnim.PulseAlpha)
  );

  PrizeStr := FormatPrizeAmount(AEngine.FinalPrize, AEngine.CurrencySymbol);
  PrizeR := VirtualToScreenRect(ACtx, MakeRectF(380.0, 280.0, 520.0, 66.0));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 34)), True);
  ABmp.TextRect(PrizeR, PrizeStr, taCenter, BGRABitmapTypes.tlCenter, UITheme.GoldLight);

  LevelStr := Format('%s   •   %s   •   Avg Time: %.1fs', [
    _TF('result.highest_level', [AEngine.Score.HighestLevelCleared], 'Highest Level Reached: %d'),
    'Player: ' + AEngine.PlayerName,
    AEngine.Score.GetAverageAnswerTimeSec
  ]);
  StatR := Rect(
    Round(CardS.Left + VS(ACtx, 24)), Round(VY(ACtx, 368)),
    Round(CardS.Left + CardS.Width - VS(ACtx, 24)), Round(VY(ACtx, 412))
  );
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 15)), False);
  ABmp.TextRect(StatR, LevelStr, taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);

  // Bottom CTA buttons
  PlayV := MakeRectF(348.0, 444.0, 274.0, 46.0);
  DrawMenuHexButton(ABmp, ACtx, PlayV,
    _T('result.play_again', 'PLAY AGAIN'), '',
    True, FHoveredControl = ucPlayAgain, True, FFontName);
  HitRegistryAdd(FHitRegistry, ucPlayAgain, VirtualToScreenRect(ACtx, PlayV), True);

  MenuV := MakeRectF(658.0, 444.0, 274.0, 46.0);
  DrawMenuHexButton(ABmp, ACtx, MenuV,
    _T('result.back_to_menu', 'BACK TO MENU'), '',
    False, FHoveredControl = ucBackToMenu, True, FFontName);
  HitRegistryAdd(FHitRegistry, ucBackToMenu, VirtualToScreenRect(ACtx, MenuV), True);
end;

procedure TGameRenderer.DrawLeaderboardModal(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext);
var
  CardV, CardS, CloseV: TUIRectF;
  I: Integer;
  RowY: Single;
  ColR: TRect;
  RowFill: TBGRAPixel;
begin
  ABmp.FillRect(0, 0, ABmp.Width, ABmp.Height, BGRA(4, 10, 26, 185), dmDrawWithTransparency);

  CardV := MakeRectF(210.0, 118.0, 860.0, 520.0);
  CardS := VirtualToScreenRectF(ACtx, CardV);
  DrawGlassCard(ABmp, CardS, VS(ACtx, 16), BGRA(10, 22, 52, 248), UITheme.GoldMid, VS(ACtx, 2.2));

  ColR := Rect(Round(VX(ACtx, 240)), Round(VY(ACtx, 134)), Round(VX(ACtx, 1040)), Round(VY(ACtx, 174)));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 22)), True);
  ABmp.TextRect(ColR, 'HALL OF FAME  •  TOP 10 LEADERBOARD',
    taCenter, BGRABitmapTypes.tlCenter, UITheme.GoldLight);

  // Table header row
  RowY := 184.0;
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 12.5)), True);
  ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(236, RowY, 54, 28)), '#', taCenter, BGRABitmapTypes.tlCenter, UITheme.CyanBright);
  ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(294, RowY, 220, 28)), 'PLAYER', taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.CyanBright);
  ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(520, RowY, 130, 28)), 'MODE', taCenter, BGRABitmapTypes.tlCenter, UITheme.CyanBright);
  ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(654, RowY, 90, 28)), 'LEVEL', taCenter, BGRABitmapTypes.tlCenter, UITheme.CyanBright);
  ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(750, RowY, 290, 28)), 'FINAL PRIZE', taRightJustify, BGRABitmapTypes.tlCenter, UITheme.CyanBright);

  ABmp.DrawLineAntialias(
    VX(ACtx, 234), VY(ACtx, 214), VX(ACtx, 1046), VY(ACtx, 214),
    BGRA(88, 146, 206, 150), VS(ACtx, 1.2)
  );

  if Length(FLeaderboardCache) = 0 then
  begin
    ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 16)), False);
    ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(240, 320, 800, 48)),
      'No completed game sessions recorded yet.',
      taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);
  end
  else
  begin
    for I := 0 to Min(9, High(FLeaderboardCache)) do
    begin
      RowY := 222.0 + (I * 34.0);
      if (I mod 2) = 0 then
        RowFill := BGRA(18, 40, 86, 145)
      else
        RowFill := BGRA(12, 28, 64, 115);

      ABmp.FillRectAntialias(
        VX(ACtx, 234), VY(ACtx, RowY),
        VX(ACtx, 1046), VY(ACtx, RowY + 30.0), RowFill
      );

      ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 13.5)), I < 3);
      if I = 0 then
        ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(236, RowY, 54, 30)),
          '1', taCenter, BGRABitmapTypes.tlCenter, UITheme.GoldLight)
      else
        ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(236, RowY, 54, 30)),
          IntToStr(I + 1), taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);

      ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(294, RowY, 220, 30)),
        FLeaderboardCache[I].PlayerName, taLeftJustify, BGRABitmapTypes.tlCenter, UITheme.TextPrimary);
      ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(520, RowY, 130, 30)),
        GameModeToStr(FLeaderboardCache[I].GameMode), taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);
      ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(654, RowY, 90, 30)),
        Format('Lv %d', [FLeaderboardCache[I].HighestLevel]), taCenter, BGRABitmapTypes.tlCenter, UITheme.CyanBright);
      ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(750, RowY, 290, 30)),
        FormatPrizeAmount(FLeaderboardCache[I].FinalScore, Loc.CurrencySymbol),
        taRightJustify, BGRABitmapTypes.tlCenter, UITheme.GoldLight);
    end;
  end;

  CloseV := MakeRectF(540.0, 582.0, 200.0, 40.0);
  DrawActionPillButton(
    ABmp, ACtx, CloseV, 'CLOSE',
    True, True, FHoveredControl = ucCloseOverlay, FFontName, 14.0
  );
  HitRegistryAdd(FHitRegistry, ucCloseOverlay, VirtualToScreenRect(ACtx, CloseV), True);
end;

procedure TGameRenderer.DrawCustomPackLoadingModal(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AEngine: TGameEngine; AAnim: TAnimationEngine);
var
  CardV, CardS: TUIRectF;
  CX, CY, R, Ang: Single;
  I: Integer;
begin
  ABmp.FillRect(0, 0, ABmp.Width, ABmp.Height, BGRA(4, 10, 26, 175), dmDrawWithTransparency);

  CardV := MakeRectF(360.0, 250.0, 560.0, 200.0);
  CardS := VirtualToScreenRectF(ACtx, CardV);
  DrawGlassCard(ABmp, CardS, VS(ACtx, 14), BGRA(12, 28, 66, 248), UITheme.CyanBright, VS(ACtx, 2.2));

  // Animated 8-dot orbital spinner
  CX := VX(ACtx, 640);
  CY := VY(ACtx, 316);
  R  := VS(ACtx, 22);
  for I := 0 to 7 do
  begin
    Ang := Single(AAnim.GlobalTime * 4.5) + (I * (Pi * 0.25));
    ABmp.FillEllipseAntialias(
      CX + Cos(Ang) * R, CY + Sin(Ang) * R,
      VS(ACtx, 3.8), VS(ACtx, 3.8),
      BGRA(82, 218, 236, Byte(45 + I * 26))
    );
  end;

  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 17)), True);
  ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(384, 356, 512, 30)),
    _T('dialogs.ai_generating', 'Gemini AI is generating 10 leveled questions...'),
    taCenter, BGRABitmapTypes.tlCenter, UITheme.GoldLight);

  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 13.5)), False);
  ABmp.TextRect(VirtualToScreenRect(ACtx, MakeRectF(384, 390, 512, 28)),
    'Topic: ' + AEngine.CustomTopic,
    taCenter, BGRABitmapTypes.tlCenter, UITheme.TextSecondary);
end;

procedure TGameRenderer.DrawStatusToast(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext);
var
  ToastV, ToastS: TUIRectF;
  AlphaScale: Single;
  FillCol, BorderCol: TBGRAPixel;
begin
  if (FStatusBannerTimer <= 0.0) or (FStatusBannerText = '') then
    Exit;

  AlphaScale := Min(1.0, FStatusBannerTimer * 2.0);
  ToastV := MakeRectF(180.0, 148.0, 620.0, 34.0);
  ToastS := VirtualToScreenRectF(ACtx, ToastV);

  if FStatusBannerIsError then
  begin
    FillCol := BGRA(138, 26, 34, Byte(Round(235 * AlphaScale)));
    BorderCol := BGRA(255, 132, 132, Byte(Round(240 * AlphaScale)));
  end
  else
  begin
    FillCol := BGRA(16, 46, 98, Byte(Round(235 * AlphaScale)));
    BorderCol := BGRA(82, 218, 236, Byte(Round(240 * AlphaScale)));
  end;

  DrawGlassCard(ABmp, ToastS, VS(ACtx, 8), FillCol, BorderCol, VS(ACtx, 1.5));
  ApplyUIFont(ABmp, FFontName, Round(VS(ACtx, 13)), True);
  ABmp.TextRect(
    VirtualToScreenRect(ACtx, ToastV), FStatusBannerText,
    taCenter, BGRABitmapTypes.tlCenter,
    BGRA(255, 255, 255, Byte(Round(255 * AlphaScale)))
  );
end;

procedure TGameRenderer.DrawWarningVignette(ABmp: TBGRABitmap; AAlpha: Single);
var
  EdgeW, EdgeH: Integer;
  RedAlpha: Byte;
  Grad: TBGRAGradientScanner;
begin
  if AAlpha <= 0.01 then
    Exit;

  RedAlpha := Byte(Round(Min(1.0, AAlpha) * 115));
  EdgeW := Max(28, ABmp.Width div 11);
  EdgeH := Max(24, ABmp.Height div 11);

  // Left red vignette edge
  Grad := TBGRAGradientScanner.Create(
    BGRA(220, 20, 28, RedAlpha), BGRA(220, 20, 28, 0),
    gtLinear, PointF(0, 0), PointF(EdgeW, 0), True, True
  );
  try
    ABmp.FillRect(0, 0, EdgeW, ABmp.Height, Grad, dmDrawWithTransparency);
  finally
    Grad.Free;
  end;

  // Right red vignette edge
  Grad := TBGRAGradientScanner.Create(
    BGRA(220, 20, 28, RedAlpha), BGRA(220, 20, 28, 0),
    gtLinear, PointF(ABmp.Width, 0), PointF(ABmp.Width - EdgeW, 0), True, True
  );
  try
    ABmp.FillRect(ABmp.Width - EdgeW, 0, ABmp.Width, ABmp.Height, Grad, dmDrawWithTransparency);
  finally
    Grad.Free;
  end;

  // Top red vignette edge
  Grad := TBGRAGradientScanner.Create(
    BGRA(220, 20, 28, RedAlpha), BGRA(220, 20, 28, 0),
    gtLinear, PointF(0, 0), PointF(0, EdgeH), True, True
  );
  try
    ABmp.FillRect(0, 0, ABmp.Width, EdgeH, Grad, dmDrawWithTransparency);
  finally
    Grad.Free;
  end;

  // Bottom red vignette edge
  Grad := TBGRAGradientScanner.Create(
    BGRA(220, 20, 28, RedAlpha), BGRA(220, 20, 28, 0),
    gtLinear, PointF(0, ABmp.Height), PointF(0, ABmp.Height - EdgeH), True, True
  );
  try
    ABmp.FillRect(0, ABmp.Height - EdgeH, ABmp.Width, ABmp.Height, Grad, dmDrawWithTransparency);
  finally
    Grad.Free;
  end;
end;

procedure TGameRenderer.DrawParticlesLayer(ABmp: TBGRABitmap;
  const ACtx: TUIScaleContext; AAnim: TAnimationEngine);
var
  I: Integer;
  P: TCelebrationParticle;
  SX, SY, HalfS, C, S: Single;
  Quad: ArrayOfTPointF;
begin
  if AAnim.ActiveParticleCount <= 0 then
    Exit;

  SetLength(Quad, 4);
  for I := 0 to MAX_CELEBRATION_PARTICLES - 1 do
  begin
    P := AAnim.GetParticle(I);
    if not P.Active then
      Continue;

    SX := VX(ACtx, P.X);
    SY := VY(ACtx, P.Y);
    HalfS := VS(ACtx, P.Size * 0.5);
    C := Cos(P.Rotation) * HalfS;
    S := Sin(P.Rotation) * HalfS;

    // Rotated confetti diamond/rectangle
    Quad[0] := PointF(SX - C - S * 0.6, SY - S + C * 0.6);
    Quad[1] := PointF(SX + C - S * 0.6, SY + S + C * 0.6);
    Quad[2] := PointF(SX + C + S * 0.6, SY + S - C * 0.6);
    Quad[3] := PointF(SX - C + S * 0.6, SY - S - C * 0.6);

    ABmp.FillPolyAntialias(Quad, P.Color);
  end;
end;

procedure TGameRenderer.Render(ABmp: TBGRABitmap; AEngine: TGameEngine;
  AAnim: TAnimationEngine);
var
  Ctx: TUIScaleContext;
begin
  if (ABmp = nil) or (AEngine = nil) or (AAnim = nil) then
    Exit;

  Ctx := ComputeScaleContext(ABmp.Width, ABmp.Height);
  FLastScaleCtx := Ctx;
  HitRegistryClear(FHitRegistry);

  // Z-Layer 1: Cached studio background + subtle animated spotlights
  DrawBackgroundLayer(ABmp, Ctx, AAnim);

  if AEngine.State = gsMainMenu then
  begin
    DrawMainMenuScreen(ABmp, Ctx, AEngine, AAnim);
  end
  else
  begin
    // Z-Layer 2: Header, Lifelines, Right Prize Ladder, Adaptive Timer, Toolbar
    DrawBrandHeader(ABmp, Ctx, AEngine);
    DrawLifelineBar(ABmp, Ctx, AEngine, AAnim);
    DrawPrizeLadderSidebar(ABmp, Ctx, AEngine, AAnim);
    DrawTopToolbar(ABmp, Ctx);

    // Z-Layer 3: Question hexagon, 4 option lozenges, lifeline cards & footer bar
    if AEngine.HasQuestion then
      DrawGameplayStage(ABmp, Ctx, AEngine, AAnim);
    DrawFooterBar(ABmp, Ctx, AEngine);
  end;

  // Z-Layer 4: Modal overlays (Fact Card, End Game, Leaderboard, Custom Pack Loader)
  if AEngine.FactCardVisible and (AEngine.State in [gsRevealResult, gsGameOver, gsVictory]) then
    DrawFactCardModal(ABmp, Ctx, AEngine)
  else if AEngine.State in [gsGameOver, gsVictory] then
    DrawEndGameModal(ABmp, Ctx, AEngine, AAnim);

  if FShowLeaderboard then
    DrawLeaderboardModal(ABmp, Ctx);

  if AEngine.IsGeneratingCustomPack then
    DrawCustomPackLoadingModal(ABmp, Ctx, AEngine, AAnim);

  DrawStatusToast(ABmp, Ctx);

  // Z-Layer 5: Tension warning vignette & celebration particles
  DrawWarningVignette(ABmp, AAnim.WarningVignetteAlpha);
  DrawParticlesLayer(ABmp, Ctx, AAnim);
end;

end.
