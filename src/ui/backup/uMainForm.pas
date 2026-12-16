unit uMainForm;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  Types,
  Math,
  IniFiles,
  Forms,
  Controls,
  Graphics,
  Dialogs,
  ExtCtrls,
  LCLType, Menus,
  BGRABitmap,
  BGRAVirtualScreen,
  uGameTypes,
  uSecurity,
  uLocalization,
  uDatabaseManager,
  uAudioManager,
  uGeminiService,
  uGameEngine,
  uAnimationEngine,
  uUIElements,
  uGameRenderer,
  uSettingsForm,
  UnitAbout,
  uEditorForm;

type
  { TMainForm }
  TMainForm = class(TForm)
    MainMenu1: TMainMenu;
    MenuItem1: TMenuItem;
    MenuItem2: TMenuItem;
    MenuItem3: TMenuItem;
    mnAbout: TMenuItem;
    mnHelp: TMenuItem;
    mnTerminate: TMenuItem;
    Separator1: TMenuItem;
    tmrGameLoop: TTimer;
    vsGameCanvas: TBGRAVirtualScreen;
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormShow(Sender: TObject);
    procedure mnAboutClick( Sender: TObject) ;
    procedure mnTerminateClick( Sender: TObject) ;
    procedure tmrGameLoopTimer(Sender: TObject);
    procedure vsGameCanvasMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure vsGameCanvasMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure vsGameCanvasMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure vsGameCanvasRedraw(Sender: TObject; Bitmap: TBGRABitmap);
    procedure vsGameCanvasResize(Sender: TObject);
  private
    FConfig: TAppConfig;
    FConfigPath: string;
    FEngine: TGameEngine;
    FAnim: TAnimationEngine;
    FRenderer: TGameRenderer;

    // 60 FPS delta-time & FPS telemetry
    FLastTickMs: QWord;
    FFpsAccumSec: Double;
    FFpsFrameCount: Integer;

    // Window & input tracking
    FIsFullscreen: Boolean;
    FSavedBounds: TRect;
    FSavedWindowState: TWindowState;
    FDraggingVolume: Boolean;
    FInitializedAudio: Boolean;

    // Lifeline animation latches per question
    FAudienceAnimTriggered: Boolean;
    FPhoneTypewriterTriggered: Boolean;

    procedure InitDefaultConfig;
    procedure LoadConfigFromINI;
    procedure SaveConfigToINI;
    procedure ApplyConfigToSubsystems(AReloadAssets: Boolean = False);

    procedure PauseGameAndLoop(out APrevPaused, APrevTimerEnabled: Boolean);
    procedure ResumeGameAndLoop(APrevPaused, APrevTimerEnabled: Boolean);

    procedure SetFullscreenMode(AEnable: Boolean);
    procedure ToggleFullscreen;
    procedure UpdateVolumeFromMouseX(AX: Integer);
    procedure OpenSettingsDialog;
    procedure OpenEditorDialog;
    procedure PromptCustomTopic;
    procedure PromptWalkAway;
    procedure HandleControlClick(ACtrl: TUIControlID; AX: Integer);

    // Engine & service event hooks
    procedure HandleLanguageChanged(Sender: TObject);
    procedure HandleEngineStateChanged(AOldState, ANewState: TGameState);
    procedure HandleEngineQuestionChanged(Sender: TObject);
    procedure HandleEngineMessage(const AMessage: string; AIsError: Boolean);
    procedure HandleEngineAnswerEvaluated(ACorrect: Boolean;
      ACorrectOpt, ASelectedOpt: TAnswerOption);
  public
  end;

var
  MainForm: TMainForm;

implementation

{$R *.lfm}

{ TMainForm }

procedure TMainForm.InitDefaultConfig;
var
  ExeDir: string;
begin
  ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  FConfig := Default(TAppConfig);

  FConfig.Language := 'en';
  FConfig.PlayerName := 'Player 1';
  FConfig.DefaultMode := gmClassic10;
  FConfig.ShowFactCard := True;
  FConfig.CurrencySymbol := 'Rp';

  FConfig.Fullscreen := False;
  FConfig.TargetFPS := 60;
  FConfig.VSync := True;

  FConfig.Muted := False;
  FConfig.MasterVolume := 100;
  FConfig.BGMVolume := 80;
  FConfig.SFXVolume := 100;
  FConfig.DuckingLevel := 30;

  FConfig.EncryptedApiKey := '';
  FConfig.DecryptedApiKey := '';
  FConfig.AIModel := 'gemini-2.5-flash';
  FConfig.AIEndpoint := 'https://generativelanguage.googleapis.com/v1beta/models/';
  FConfig.AITimeoutMs := 10000;
  FConfig.EnableOfflineFallback := True;

  FConfig.DatabasePath := 'asset' + PathDelim + 'data' + PathDelim + 'game_database.db';
  FConfig.ConfigDir    := 'asset' + PathDelim + 'config';
  FConfig.AudioDir     := 'asset' + PathDelim + 'audio';
  FConfig.FontsDir     := 'asset' + PathDelim + 'fonts';
  FConfig.ImagesDir    := 'asset' + PathDelim + 'images';

  FConfigPath := ExeDir + 'asset' + PathDelim + 'config' + PathDelim + 'config.ini';
end;

procedure TMainForm.LoadConfigFromINI;
var
  Ini: TIniFile;
  TargetDir: string;
begin
  InitDefaultConfig;

  if not FileExists(FConfigPath) then
  begin
    TargetDir := ExtractFileDir(FConfigPath);
    if (TargetDir <> '') and not DirectoryExists(TargetDir) then
      ForceDirectories(TargetDir);
    SaveConfigToINI;
    Exit;
  end;

  Ini := TIniFile.Create(FConfigPath);
  try
    FConfig.Language := Ini.ReadString('General', 'Language', FConfig.Language);
    FConfig.PlayerName := Ini.ReadString('General', 'PlayerName', FConfig.PlayerName);
    FConfig.DefaultMode := StrToGameMode(Ini.ReadString('General', 'DefaultMode', GameModeToStr(FConfig.DefaultMode)));
    FConfig.ShowFactCard := Ini.ReadBool('General', 'ShowFactCard', FConfig.ShowFactCard);
    FConfig.CurrencySymbol := Ini.ReadString('General', 'CurrencySymbol', FConfig.CurrencySymbol);

    FConfig.Fullscreen := Ini.ReadBool('Display', 'Fullscreen', FConfig.Fullscreen);
    FConfig.TargetFPS := Ini.ReadInteger('Display', 'TargetFPS', FConfig.TargetFPS);
    FConfig.VSync := Ini.ReadBool('Display', 'VSync', FConfig.VSync);

    FConfig.Muted := Ini.ReadBool('Audio', 'Muted', FConfig.Muted);
    FConfig.MasterVolume := Ini.ReadInteger('Audio', 'MasterVolume', FConfig.MasterVolume);
    FConfig.BGMVolume := Ini.ReadInteger('Audio', 'BGMVolume', FConfig.BGMVolume);
    FConfig.SFXVolume := Ini.ReadInteger('Audio', 'SFXVolume', FConfig.SFXVolume);
    FConfig.DuckingLevel := Ini.ReadInteger('Audio', 'DuckingLevel', FConfig.DuckingLevel);

    FConfig.EncryptedApiKey := Ini.ReadString('AI', 'ApiKeyEncrypted', '');
    FConfig.DecryptedApiKey := DecryptApiKey(FConfig.EncryptedApiKey);
    FConfig.AIModel := Ini.ReadString('AI', 'Model', FConfig.AIModel);
    FConfig.AIEndpoint := Ini.ReadString('AI', 'Endpoint', FConfig.AIEndpoint);
    FConfig.AITimeoutMs := Ini.ReadInteger('AI', 'TimeoutMs', FConfig.AITimeoutMs);
    FConfig.EnableOfflineFallback := Ini.ReadBool('AI', 'EnableOfflineFallback', FConfig.EnableOfflineFallback);

    FConfig.DatabasePath := Ini.ReadString('Paths', 'DatabasePath', FConfig.DatabasePath);
    FConfig.ConfigDir := Ini.ReadString('Paths', 'ConfigDir', FConfig.ConfigDir);
    FConfig.AudioDir := Ini.ReadString('Paths', 'AudioDir', FConfig.AudioDir);
    FConfig.FontsDir := Ini.ReadString('Paths', 'FontsDir', FConfig.FontsDir);
    FConfig.ImagesDir := Ini.ReadString('Paths', 'ImagesDir', FConfig.ImagesDir);
  finally
    Ini.Free;
  end;
end;

procedure TMainForm.SaveConfigToINI;
var
  Ini: TIniFile;
  TargetDir: string;
begin
  TargetDir := ExtractFileDir(FConfigPath);
  if (TargetDir <> '') and not DirectoryExists(TargetDir) then
    ForceDirectories(TargetDir);

  if (FConfig.DecryptedApiKey <> '') and (FConfig.EncryptedApiKey = '') then
    FConfig.EncryptedApiKey := EncryptApiKey(FConfig.DecryptedApiKey);

  Ini := TIniFile.Create(FConfigPath);
  try
    Ini.WriteString('General', 'Language', FConfig.Language);
    Ini.WriteString('General', 'PlayerName', FConfig.PlayerName);
    Ini.WriteString('General', 'DefaultMode', GameModeToStr(FConfig.DefaultMode));
    Ini.WriteBool('General', 'ShowFactCard', FConfig.ShowFactCard);
    Ini.WriteString('General', 'CurrencySymbol', FConfig.CurrencySymbol);

    Ini.WriteBool('Display', 'Fullscreen', FConfig.Fullscreen);
    Ini.WriteInteger('Display', 'TargetFPS', FConfig.TargetFPS);
    Ini.WriteBool('Display', 'VSync', FConfig.VSync);

    Ini.WriteBool('Audio', 'Muted', FConfig.Muted);
    Ini.WriteInteger('Audio', 'MasterVolume', FConfig.MasterVolume);
    Ini.WriteInteger('Audio', 'BGMVolume', FConfig.BGMVolume);
    Ini.WriteInteger('Audio', 'SFXVolume', FConfig.SFXVolume);
    Ini.WriteInteger('Audio', 'DuckingLevel', FConfig.DuckingLevel);

    Ini.WriteString('AI', 'ApiKeyEncrypted', FConfig.EncryptedApiKey);
    Ini.WriteString('AI', 'Model', FConfig.AIModel);
    Ini.WriteString('AI', 'Endpoint', FConfig.AIEndpoint);
    Ini.WriteInteger('AI', 'TimeoutMs', FConfig.AITimeoutMs);
    Ini.WriteBool('AI', 'EnableOfflineFallback', FConfig.EnableOfflineFallback);

    Ini.WriteString('Paths', 'DatabasePath', FConfig.DatabasePath);
    Ini.WriteString('Paths', 'ConfigDir', FConfig.ConfigDir);
    Ini.WriteString('Paths', 'AudioDir', FConfig.AudioDir);
    Ini.WriteString('Paths', 'FontsDir', FConfig.FontsDir);
    Ini.WriteString('Paths', 'ImagesDir', FConfig.ImagesDir);
    Ini.UpdateFile;
  finally
    Ini.Free;
  end;
end;

procedure TMainForm.ApplyConfigToSubsystems(AReloadAssets: Boolean);
var
  FrameMs: Integer;
begin
  Loc.ConfigDir := FConfig.ConfigDir;
  Loc.LoadLanguage(FConfig.Language);
  Caption := _T('app.window_title', 'THE GOLDEN LADDER - 10 Levels to the Grand Prize');

  Audio.ApplyConfig(FConfig);
  Gemini.ApplyConfig(FConfig);
  FEngine.ApplyConfig(FConfig);

  if AReloadAssets and (FRenderer <> nil) then
    FRenderer.InitializeAssets(FConfig);

  if FConfig.TargetFPS < 30 then
    FConfig.TargetFPS := 60;
  FrameMs := Max(8, Round(1000.0 / FConfig.TargetFPS));
  tmrGameLoop.Interval := FrameMs;
end;

procedure TMainForm.PauseGameAndLoop(out APrevPaused, APrevTimerEnabled: Boolean);
begin
  APrevTimerEnabled := tmrGameLoop.Enabled;
  tmrGameLoop.Enabled := False;

  if FEngine <> nil then
  begin
    APrevPaused := FEngine.Paused;
    FEngine.Paused := True;
  end
  else
    APrevPaused := False;
end;

procedure TMainForm.ResumeGameAndLoop(APrevPaused, APrevTimerEnabled: Boolean);
begin
  if FEngine <> nil then
    FEngine.Paused := APrevPaused;

  FLastTickMs := GetTickCount64;
  tmrGameLoop.Enabled := APrevTimerEnabled;
  if vsGameCanvas <> nil then
    vsGameCanvas.RedrawBitmap;
end;

procedure TMainForm.FormCreate(Sender: TObject);
begin
  Randomize;

  FIsFullscreen := False;
  FSavedBounds := BoundsRect;
  FSavedWindowState := wsNormal;
  FDraggingVolume := False;
  FInitializedAudio := False;
  FAudienceAnimTriggered := False;
  FPhoneTypewriterTriggered := False;

  FLastTickMs := GetTickCount64;
  FFpsAccumSec := 0.0;
  FFpsFrameCount := 0;

  LoadConfigFromINI;

  // Connect SQLite3 and seed bilingual starter questions if empty
  if DB.Connect(FConfig.DatabasePath) then
    DB.SeedIfEmpty;

  Loc.OnLanguageChanged := @HandleLanguageChanged;

  // Instantiate core engine, delta-time animation controller, and BGRABitmap renderer
  FEngine := TGameEngine.Create;
  FEngine.OnStateChanged := @HandleEngineStateChanged;
  FEngine.OnQuestionChanged := @HandleEngineQuestionChanged;
  FEngine.OnMessage := @HandleEngineMessage;
  FEngine.OnAnswerEvaluated := @HandleEngineAnswerEvaluated;

  FAnim := TAnimationEngine.Create;
  FRenderer := TGameRenderer.Create;

  ApplyConfigToSubsystems(True);

  WindowState:=wsMaximized;
end;

procedure TMainForm.FormShow(Sender: TObject);
begin
  if not FInitializedAudio then
  begin
    FInitializedAudio := True;
    Audio.Initialize(Handle, FConfig.AudioDir);
    Audio.ApplyConfig(FConfig);
    FEngine.ReturnToMainMenu;

    if not DB.IsConnected then
      FRenderer.ShowStatusBanner('SQLite DB Warning: ' + DB.LastError, True, 6.0);
  end;

  if FConfig.Fullscreen and (not FIsFullscreen) then
    SetFullscreenMode(True);

  FLastTickMs := GetTickCount64;
  tmrGameLoop.Enabled := True;
end;

procedure TMainForm.mnAboutClick( Sender: TObject) ;
var
  PrevPaused, PrevTimer: Boolean;
  Frm: TFormAbout;
begin
  FDraggingVolume := False;
  PauseGameAndLoop(PrevPaused, PrevTimer);
  try
    Frm := TAboutForm.Create(Self);
    try
      Frm.PopupParent := Self;
      Frm.Position := poMainFormCenter;
      Frm.ShowModal;
    finally
      Frm.Free;
    end;
  finally
    ResumeGameAndLoop(PrevPaused, PrevTimer);
  end;
end;

procedure TMainForm.mnTerminateClick( Sender: TObject) ;
begin
  FormDestroy(sender);
  Application.Terminate;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
var
  PrevPaused, PrevTimer: Boolean;
begin
  CanClose := True;
  if (FEngine <> nil) and
     (FEngine.State in [gsQuestionIntro, gsWaitingAnswer, gsLifelineActive, gsAnswerLocked, gsRevealResult]) then
  begin
    PauseGameAndLoop(PrevPaused, PrevTimer);
    try
      CanClose := MessageDlg(
        _T('dialogs.confirm_exit', 'Exit the game now?'),
        mtConfirmation, [mbYes, mbNo], 0
      ) = mrYes;
    finally
      if not CanClose then
        ResumeGameAndLoop(PrevPaused, PrevTimer);
    end;
  end;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
begin
  tmrGameLoop.Enabled := False;
  Loc.OnLanguageChanged := nil;

  // Sync live audio changes back to config.ini on clean shutdown
  FConfig.Muted := Audio.Muted;
  FConfig.MasterVolume := Audio.MasterVolume;
  FConfig.Language := Loc.LangCode;
  SaveConfigToINI;

  FreeAndNil(FRenderer);
  FreeAndNil(FAnim);
  FreeAndNil(FEngine);

  Audio.Shutdown;
  DB.Disconnect;
end;

procedure TMainForm.SetFullscreenMode(AEnable: Boolean);
begin
  if FIsFullscreen = AEnable then
    Exit;

  if AEnable then
  begin
    FSavedWindowState := WindowState;
    if WindowState = wsNormal then
      FSavedBounds := BoundsRect;

    BorderStyle := bsNone;
    WindowState := wsFullScreen;
    FIsFullscreen := True;
  end
  else
  begin
    WindowState := wsNormal;
    BorderStyle := bsSizeable;
    if (FSavedBounds.Right - FSavedBounds.Left >= 960) and
       (FSavedBounds.Bottom - FSavedBounds.Top >= 540) then
      BoundsRect := FSavedBounds
    else
      SetBounds(Left, Top, VIRTUAL_WIDTH, VIRTUAL_HEIGHT);

    if FSavedWindowState = wsMaximized then
      WindowState := wsMaximized;
    FIsFullscreen := False;
  end;

  FConfig.Fullscreen := FIsFullscreen;
  if FRenderer <> nil then
    FRenderer.IsFullscreen := FIsFullscreen;
  vsGameCanvas.RedrawBitmap;
end;

procedure TMainForm.ToggleFullscreen;
begin
  SetFullscreenMode(not FIsFullscreen);
end;

procedure TMainForm.tmrGameLoopTimer(Sender: TObject);
var
  NowMs: QWord;
  DeltaSec: Double;
begin
  if (FEngine = nil) or (FAnim = nil) or (FRenderer = nil) then
    Exit;

  if FEngine.Paused then
    Exit;

  NowMs := GetTickCount64;
  if NowMs >= FLastTickMs then
    DeltaSec := (NowMs - FLastTickMs) / 1000.0
  else
    DeltaSec := 0.016;
  FLastTickMs := NowMs;

  // Measure real-time FPS once per second for top telemetry bar
  Inc(FFpsFrameCount);
  FFpsAccumSec := FFpsAccumSec + DeltaSec;
  if FFpsAccumSec >= 1.0 then
  begin
    FRenderer.CurrentFPS := Round(FFpsFrameCount / FFpsAccumSec);
    FFpsFrameCount := 0;
    FFpsAccumSec := 0.0;
  end;

  // Advance pure-Pascal engine, animation tweens, and toast timers
  FEngine.Update(DeltaSec);
  FAnim.Update(DeltaSec, FEngine.IsTimerWarning, FEngine.HoveredOption);
  FRenderer.UpdateUI(DeltaSec);

  // Trigger rising bar chart animation once Ask Audience activates
  if (not FAudienceAnimTriggered) and FEngine.Lifelines.State.AudiencePoll.Active then
  begin
    FAudienceAnimTriggered := True;
    FAnim.StartAudiencePollAnim(FEngine.Lifelines.State.AudiencePoll);
  end;

  // Trigger typewriter dialogue once Gemini AI / fallback finishes loading
  if (not FPhoneTypewriterTriggered) and
     FEngine.Lifelines.State.PhoneFriend.Active and
     (not FEngine.Lifelines.State.PhoneFriend.IsLoading) then
  begin
    FPhoneTypewriterTriggered := True;
    FAnim.StartPhoneTypewriter(FEngine.Lifelines.State.PhoneFriend.FullDialogue, 56.0);
  end;

  // Render full 5-layer BGRABitmap scene
  vsGameCanvas.RedrawBitmap;
end;

procedure TMainForm.vsGameCanvasRedraw(Sender: TObject; Bitmap: TBGRABitmap);
begin
  if (FRenderer <> nil) and (FEngine <> nil) and (FAnim <> nil) then
    FRenderer.Render(Bitmap, FEngine, FAnim);
end;

procedure TMainForm.vsGameCanvasResize(Sender: TObject);
begin
  if FRenderer <> nil then
    vsGameCanvas.RedrawBitmap;
end;

procedure TMainForm.UpdateVolumeFromMouseX(AX: Integer);
var
  SliderR: TRect;
  Pad, TrackW, Pct: Integer;
begin
  if not FRenderer.GetControlRect(ucVolumeSlider, SliderR) then
    Exit;

  Pad := Max(4, Round(10.0 * FRenderer.LastScaleCtx.UniformScale));
  TrackW := (SliderR.Right - SliderR.Left) - (Pad * 2);
  if TrackW <= 1 then
    Exit;

  Pct := Round(((AX - (SliderR.Left + Pad)) / TrackW) * 100.0);
  if Pct < 0 then Pct := 0;
  if Pct > 100 then Pct := 100;

  if Audio.Muted and (Pct > 0) then
    Audio.Muted := False;

  Audio.MasterVolume := Pct;
  FConfig.MasterVolume := Pct;
  FConfig.Muted := Audio.Muted;
end;

procedure TMainForm.vsGameCanvasMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  Hit: TUIControlID;
  Opt: TAnswerOption;
begin
  if (FRenderer = nil) or (FEngine = nil) or FEngine.Paused then
    Exit;

  if FDraggingVolume then
  begin
    UpdateVolumeFromMouseX(X);
    Exit;
  end;

  Hit := FRenderer.HitTest(X, Y);
  FRenderer.HoveredControl := Hit;

  case Hit of
    ucOptionA: Opt := aoA;
    ucOptionB: Opt := aoB;
    ucOptionC: Opt := aoC;
    ucOptionD: Opt := aoD;
  else
    Opt := aoNone;
  end;
  FEngine.SetHoveredOption(Opt);

  if Hit <> ucNone then
    vsGameCanvas.Cursor := crHandPoint
  else
    vsGameCanvas.Cursor := crDefault;
end;

procedure TMainForm.vsGameCanvasMouseDown(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Hit: TUIControlID;
begin
  if (Button <> mbLeft) or (FRenderer = nil) or (FEngine = nil) or FEngine.Paused then
    Exit;

  Hit := FRenderer.HitTest(X, Y);
  if Hit = ucVolumeSlider then
  begin
    FDraggingVolume := True;
    UpdateVolumeFromMouseX(X);
    Exit;
  end;

  if Hit <> ucNone then
    HandleControlClick(Hit, X);
end;

procedure TMainForm.vsGameCanvasMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and FDraggingVolume then
  begin
    FDraggingVolume := False;
    SaveConfigToINI;
  end;
end;

procedure TMainForm.HandleControlClick(ACtrl: TUIControlID; AX: Integer);
begin
  case ACtrl of
    // Answer selections
    ucOptionA: FEngine.SelectOrConfirmOption(aoA);
    ucOptionB: FEngine.SelectOrConfirmOption(aoB);
    ucOptionC: FEngine.SelectOrConfirmOption(aoC);
    ucOptionD: FEngine.SelectOrConfirmOption(aoD);

    // Lifelines
    ucLifeline5050:    FEngine.TriggerLifeline(ltFiftyFifty);
    ucLifelineAudience: FEngine.TriggerLifeline(ltAskAudience);
    ucLifelinePhone:   FEngine.TriggerLifeline(ltPhoneFriend);
    ucLifelineSwitch:  FEngine.TriggerLifeline(ltSwitchQuestion);

    // Top-right toolbar & instant language toggle
    ucAudioMute:
      begin
        Audio.ToggleMute;
        FConfig.Muted := Audio.Muted;
        SaveConfigToINI;
      end;

    ucVolumeSlider:
      UpdateVolumeFromMouseX(AX);

    ucFullscreen:
      ToggleFullscreen;

    ucSettings, ucMenuSettings:
      OpenSettingsDialog;

    ucLanguageToggle:
      begin
        Loc.ToggleLanguage;
        FConfig.Language := Loc.LangCode;
        SaveConfigToINI;
      end;

    // Gameplay bottom dock
    ucWalkAway:
      PromptWalkAway;

    ucFactCard:
      FEngine.ToggleFactCard;

    ucNextQuestion:
      FEngine.ProceedAfterReveal;

    // Main Menu modes & tools
    ucMenuClassic:
      begin
        FAnim.ResetAll;
        FEngine.StartNewGame(gmClassic10, FConfig.PlayerName);
      end;

    ucMenuMarathon:
      begin
        FAnim.ResetAll;
        FEngine.StartNewGame(gmMarathon100, FConfig.PlayerName);
      end;

    ucMenuCustomAI:
      PromptCustomTopic;

    ucMenuEditor:
      OpenEditorDialog;

    ucMenuLeaderboard:
      FRenderer.OpenLeaderboard;

    ucMenuExit:
      Close;

    // Modals & End Game controls
    ucPlayAgain:
      begin
        FAnim.ResetAll;
        FEngine.RestartCurrentMode;
      end;

    ucBackToMenu:
      begin
        FAnim.ResetAll;
        FEngine.ReturnToMainMenu;
      end;

    ucCloseOverlay:
      begin
        if FRenderer.ShowLeaderboard then
          FRenderer.CloseLeaderboard
        else if FEngine.FactCardVisible then
          FEngine.ToggleFactCard;
      end;
  end;
end;

procedure TMainForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
var
  PrevPaused, PrevTimer: Boolean;
begin
  if (FEngine = nil) or (FRenderer = nil) or FEngine.Paused then
    Exit;

  // Global shortcuts
  if Key = VK_F11 then
  begin
    ToggleFullscreen;
    Key := 0;
    Exit;
  end;

  if FRenderer.ShowLeaderboard then
  begin
    if (Key = VK_ESCAPE) or (Key = VK_RETURN) or (Key = VK_SPACE) then
    begin
      FRenderer.CloseLeaderboard;
      Key := 0;
    end;
    Exit;
  end;

  case Key of
    VK_M:
      if Shift = [] then
      begin
        Audio.ToggleMute;
        FConfig.Muted := Audio.Muted;
        Key := 0;
      end;

    VK_L:
      if Shift = [] then
      begin
        Loc.ToggleLanguage;
        FConfig.Language := Loc.LangCode;
        SaveConfigToINI;
        Key := 0;
      end;

    VK_A, VK_1:
      if FEngine.State = gsWaitingAnswer then
      begin
        FEngine.SelectOrConfirmOption(aoA);
        Key := 0;
      end;

    VK_B, VK_2:
      if FEngine.State = gsWaitingAnswer then
      begin
        FEngine.SelectOrConfirmOption(aoB);
        Key := 0;
      end;

    VK_C, VK_3:
      if FEngine.State = gsWaitingAnswer then
      begin
        FEngine.SelectOrConfirmOption(aoC);
        Key := 0;
      end;

    VK_D, VK_4:
      if FEngine.State = gsWaitingAnswer then
      begin
        FEngine.SelectOrConfirmOption(aoD);
        Key := 0;
      end;

    VK_F1:
      if FEngine.State = gsWaitingAnswer then
      begin
        FEngine.TriggerLifeline(ltFiftyFifty);
        Key := 0;
      end;

    VK_F2:
      if FEngine.State = gsWaitingAnswer then
      begin
        FEngine.TriggerLifeline(ltAskAudience);
        Key := 0;
      end;

    VK_F3:
      if FEngine.State = gsWaitingAnswer then
      begin
        FEngine.TriggerLifeline(ltPhoneFriend);
        Key := 0;
      end;

    VK_F4:
      if FEngine.State = gsWaitingAnswer then
      begin
        FEngine.TriggerLifeline(ltSwitchQuestion);
        Key := 0;
      end;

    VK_F:
      if FEngine.CanToggleFactCard then
      begin
        FEngine.ToggleFactCard;
        Key := 0;
      end;

    VK_W:
      if FEngine.CanWalkAway then
      begin
        PromptWalkAway;
        Key := 0;
      end;

    VK_RETURN, VK_SPACE:
      begin
        if (FEngine.State = gsWaitingAnswer) and (FEngine.PendingOption <> aoNone) then
          FEngine.ConfirmPendingOption
        else if FEngine.State = gsRevealResult then
          FEngine.ProceedAfterReveal;
        Key := 0;
      end;

    VK_ESCAPE:
      begin
        if FEngine.FactCardVisible then
          FEngine.ToggleFactCard
        else if (FEngine.State = gsWaitingAnswer) and (FEngine.PendingOption <> aoNone) then
          FEngine.CancelPendingOption
        else if FEngine.State in [gsGameOver, gsVictory] then
          FEngine.ReturnToMainMenu
        else if FEngine.State <> gsMainMenu then
        begin
          PauseGameAndLoop(PrevPaused, PrevTimer);
          try
            if MessageDlg('Return to Main Menu? Current session progress will be abandoned.',
              mtConfirmation, [mbYes, mbNo], 0) = mrYes then
              FEngine.ReturnToMainMenu;
          finally
            ResumeGameAndLoop(PrevPaused, PrevTimer);
          end;
        end;
        Key := 0;
      end;
  end;
end;

procedure TMainForm.OpenSettingsDialog;
var
  PrevPaused, PrevTimer, WantFullscreen: Boolean;
begin
  FDraggingVolume := False;
  PauseGameAndLoop(PrevPaused, PrevTimer);
  try
    if TSettingsForm.Execute(FConfig, Self) then
    begin
      WantFullscreen := FConfig.Fullscreen;
      SaveConfigToINI;
      ApplyConfigToSubsystems(False);
      if WantFullscreen <> FIsFullscreen then
        SetFullscreenMode(WantFullscreen);
      FRenderer.ShowStatusBanner('Settings saved and applied.', False, 2.5);
    end;
  finally
    ResumeGameAndLoop(PrevPaused, PrevTimer);
  end;
end;

procedure TMainForm.OpenEditorDialog;
var
  PrevPaused, PrevTimer: Boolean;
begin
  FDraggingVolume := False;
  PauseGameAndLoop(PrevPaused, PrevTimer);
  try
    TEditorForm.Execute(Self);
  finally
    ResumeGameAndLoop(PrevPaused, PrevTimer);
  end;
end;

procedure TMainForm.PromptCustomTopic;
var
  Topic: string;
  PrevPaused, PrevTimer: Boolean;
begin
  if not Gemini.IsConfigured then
  begin
    FRenderer.ShowStatusBanner('Configure your Gemini API Key in Settings to use Custom AI Topics.', True, 4.5);
    OpenSettingsDialog;
    if not Gemini.IsConfigured then
      Exit;
  end;

  Topic := '';
  PauseGameAndLoop(PrevPaused, PrevTimer);
  try
    if InputQuery(
      _T('menu.play_custom_ai', 'INSTANT CUSTOM TOPIC (GEMINI AI)'),
      _T('menu.enter_custom_topic', 'Enter Custom Quiz Topic (e.g., Astronomy, World History):'),
      Topic
    ) then
    begin
      Topic := Trim(Topic);
      if Topic <> '' then
      begin
        FAnim.ResetAll;
        FEngine.StartCustomTopicGame(Topic, FConfig.PlayerName);
      end;
    end;
  finally
    ResumeGameAndLoop(PrevPaused, PrevTimer);
  end;
end;

procedure TMainForm.PromptWalkAway;
var
  PrevPaused, PrevTimer: Boolean;
  Msg: string;
begin
  if not FEngine.CanWalkAway then
    Exit;

  PauseGameAndLoop(PrevPaused, PrevTimer);
  try
    Msg := _TF('dialogs.confirm_walk_away',
      [FEngine.Score.FormatWalkAwayPrize(FEngine.CurrencySymbol)],
      'Are you sure you want to walk away and take %s?');
    if MessageDlg(Msg, mtConfirmation, [mbYes, mbNo], 0) = mrYes then
      FEngine.WalkAway;
  finally
    ResumeGameAndLoop(PrevPaused, PrevTimer);
  end;
end;

procedure TMainForm.HandleLanguageChanged(Sender: TObject);
begin
  Caption := _T('app.window_title', 'THE GOLDEN LADDER - 10 Levels to the Grand Prize');
  if (FEngine <> nil) and (Trim(Loc.CurrencySymbol) <> '') then
    FEngine.CurrencySymbol := FConfig.CurrencySymbol;
end;

procedure TMainForm.HandleEngineStateChanged(AOldState, ANewState: TGameState);
begin
  if ANewState = gsVictory then
  begin
    FAnim.SpawnCelebrationBurst(360.0, 280.0, 48, True);
    FAnim.SpawnCelebrationBurst(920.0, 280.0, 48, True);
  end
  else if ANewState = gsMainMenu then
  begin
    FAudienceAnimTriggered := False;
    FPhoneTypewriterTriggered := False;
  end;
end;

procedure TMainForm.HandleEngineQuestionChanged(Sender: TObject);
begin
  FAudienceAnimTriggered := False;
  FPhoneTypewriterTriggered := False;
  FAnim.StartQuestionIntro;
end;

procedure TMainForm.HandleEngineMessage(const AMessage: string; AIsError: Boolean);
begin
  if FRenderer <> nil then
    FRenderer.ShowStatusBanner(AMessage, AIsError, 4.5);
end;

procedure TMainForm.HandleEngineAnswerEvaluated(ACorrect: Boolean;
  ACorrectOpt, ASelectedOpt: TAnswerOption);
begin
  if ACorrect then
  begin
    if FEngine.Score.JustUnlockedSafeHaven or FEngine.Score.IsSessionVictory then
      FAnim.SpawnCelebrationBurst(480.0, 320.0, 64, FEngine.Score.IsSessionVictory)
    else
      FAnim.SpawnCelebrationBurst(480.0, 360.0, 24, False);
  end;
end;

end.
