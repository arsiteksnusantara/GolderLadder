unit uAudioManager;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  {$IFDEF MSWINDOWS}
  Windows,
  {$ENDIF}
  BASS,
  uGameTypes;

type
  { TAudioManager
    Multi-channel audio engine built on Un4seen BASS 2.4 for Win32.
    Supports crossfaded tiered BGM streams, zero-latency memory-preloaded SFX,
    automatic BGM ducking, and graceful degradation when hardware/files are absent. }
  TAudioManager = class
  private
    FInitialized: Boolean;
    FAudioDir: string;
    FLastError: string;

    // Active and fading-out BGM stream handles for glitch-free crossfades
    FCurrentBGM: HSTREAM;
    FFadingBGM: HSTREAM;
    FCurrentTier: TBGMTier;

    // Memory-resident SFX sample handles for zero-latency playback
    FSFXSamples: array[TSFXType] of HSAMPLE;

    // Volume & ducking state (0..100 scale)
    FMuted: Boolean;
    FMasterVolume: Integer;
    FBGMVolume: Integer;
    FSFXVolume: Integer;
    FDuckingLevel: Integer;
    FDucked: Boolean;

    function ClampPercent(AValue: Integer): Integer; inline;
    function ResolveAudioDir(const ADir: string): string;
    function GetBGMFileName(ATier: TBGMTier): string;
    function GetSFXFileName(ASFX: TSFXType): string;
    function GetEffectiveBGMVolume: Single; inline;
    function GetEffectiveSFXVolume: Single; inline;

    procedure PreloadAllSFX;
    procedure FreeAllSFX;
    procedure FreeFadingBGMNow;
    procedure ApplyBGMVolume(AFadeMs: DWORD = 0);

    procedure SetMuted(AValue: Boolean);
    procedure SetMasterVolume(AValue: Integer);
    procedure SetBGMVolume(AValue: Integer);
    procedure SetSFXVolume(AValue: Integer);
    procedure SetDuckingLevel(AValue: Integer);
  public
    constructor Create(const AAudioDir: string = '');
    destructor Destroy; override;

    // Initializes BASS device and preloads SFX samples into RAM
    function Initialize(AWindowHandle: PtrUInt = 0; const AAudioDir: string = ''): Boolean;
    procedure Shutdown;

    // Applies volume, mute, ducking, and path settings from TAppConfig
    procedure ApplyConfig(const AConfig: TAppConfig);

    // Call periodically (e.g., from 60 FPS loop) to release completed fade-out streams
    procedure Update;

    // Tiered BGM controls with smooth crossfading
    procedure PlayBGM(ATier: TBGMTier; ACrossfadeMs: DWORD = 750);
    procedure PlayBGMForLevel(ALevel: Integer; ACrossfadeMs: DWORD = 750);
    procedure StopBGM(AFadeOutMs: DWORD = 400);
    procedure PauseBGM;
    procedure ResumeBGM;

    // Zero-latency SFX playback (supports overlapping polyphony)
    procedure PlaySFX(ASFX: TSFXType; AVolumeScale: Single = 1.0);
    procedure StopAllSFX;

    // Automatic audio ducking (e.g., lowers BGM to 30% during Phone a Friend)
    procedure SetDucking(AActive: Boolean; AFadeMs: DWORD = 300);
    procedure ToggleMute;

    // Returns human-readable tier label for the HUD status bar
    function GetCurrentBGMName: string;

    property Initialized: Boolean read FInitialized;
    property AudioDir: string read FAudioDir write FAudioDir;
    property CurrentTier: TBGMTier read FCurrentTier;
    property Muted: Boolean read FMuted write SetMuted;
    property MasterVolume: Integer read FMasterVolume write SetMasterVolume;
    property BGMVolume: Integer read FBGMVolume write SetBGMVolume;
    property SFXVolume: Integer read FSFXVolume write SetSFXVolume;
    property DuckingLevel: Integer read FDuckingLevel write SetDuckingLevel;
    property Ducked: Boolean read FDucked;
    property LastError: string read FLastError;
  end;

// Global lazy-initialized singleton accessor
function Audio: TAudioManager;

implementation

const
  SFX_MAX_POLYPHONY = 8;

var
  GAudioManager: TAudioManager = nil;

function Audio: TAudioManager;
begin
  if GAudioManager = nil then
    GAudioManager := TAudioManager.Create;
  Result := GAudioManager;
end;

{ TAudioManager }

constructor TAudioManager.Create(const AAudioDir: string);
var
  S: TSFXType;
begin
  inherited Create;
  FInitialized := False;
  FAudioDir := ResolveAudioDir(AAudioDir);
  FLastError := '';

  FCurrentBGM := 0;
  FFadingBGM := 0;
  FCurrentTier := bgmNone;

  for S := Low(TSFXType) to High(TSFXType) do
    FSFXSamples[S] := 0;

  FMuted := False;
  FMasterVolume := 100;
  FBGMVolume := 80;
  FSFXVolume := 100;
  FDuckingLevel := 30;
  FDucked := False;
end;

destructor TAudioManager.Destroy;
begin
  Shutdown;
  inherited Destroy;
end;

function TAudioManager.ClampPercent(AValue: Integer): Integer;
begin
  if AValue < 0 then
    Result := 0
  else if AValue > 100 then
    Result := 100
  else
    Result := AValue;
end;

function TAudioManager.ResolveAudioDir(const ADir: string): string;
var
  ExeDir, CleanDir: string;
begin
  ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  CleanDir := Trim(ADir);
  if CleanDir = '' then
    Result := ExeDir + 'asset' + PathDelim + 'audio' + PathDelim
  else if (Length(CleanDir) >= 2) and ((CleanDir[2] = ':') or (CleanDir[1] = PathDelim)) then
    Result := IncludeTrailingPathDelimiter(CleanDir)
  else
    Result := IncludeTrailingPathDelimiter(ExeDir + CleanDir);
end;

function TAudioManager.GetBGMFileName(ATier: TBGMTier): string;
begin
  case ATier of
    bgmMenu:  Result := 'bgm_menu.mp3';
    bgmTier1: Result := 'bgm_tier1.mp3';
    bgmTier2: Result := 'bgm_tier2.mp3';
    bgmTier3: Result := 'bgm_tier3.mp3';
  else
    Result := '';
  end;
end;

function TAudioManager.GetSFXFileName(ASFX: TSFXType): string;
begin
  case ASFX of
    sfxHover:    Result := 'sfx_hover.mp3';
    sfxLock:     Result := 'sfx_lock.mp3';
    sfxCorrect:  Result := 'sfx_correct.mp3';
    sfxWrong:    Result := 'sfx_wrong.mp3';
    sfxLifeline: Result := 'sfx_lifeline.mp3';
    sfxTick:     Result := 'sfx_tick.mp3';
  else
    Result := '';
  end;
end;

function TAudioManager.GetEffectiveBGMVolume: Single;
begin
  if FMuted then
  begin
    Result := 0.0;
    Exit;
  end;

  Result := (FMasterVolume / 100.0) * (FBGMVolume / 100.0);
  if FDucked then
    Result := Result * (FDuckingLevel / 100.0);
end;

function TAudioManager.GetEffectiveSFXVolume: Single;
begin
  if FMuted then
    Result := 0.0
  else
    Result := (FMasterVolume / 100.0) * (FSFXVolume / 100.0);
end;

function TAudioManager.Initialize(AWindowHandle: PtrUInt;
  const AAudioDir: string): Boolean;
begin
  Result := False;
  FLastError := '';

  if Trim(AAudioDir) <> '' then
    FAudioDir := ResolveAudioDir(AAudioDir);

  if FInitialized then
  begin
    Result := True;
    Exit;
  end;

  try
    // Verify loaded bass.dll major/minor API version matches bass.pas (2.4)
    if (BASS_GetVersion shr 16) <> BASSVERSION then
    begin
      FLastError := 'Incompatible BASS library version detected.';
      Exit;
    end;

    // Initialize default output device (-1) at 44.1 kHz stereo
    {$IFDEF MSWINDOWS}
    if not BASS_Init(-1, 44100, 0, HWND(AWindowHandle), nil) then
    {$ELSE}
    if not BASS_Init(-1, 44100, 0, Pointer(AWindowHandle), nil) then
    {$ENDIF}
    begin
      // BASS_ERROR_ALREADY means device was initialized previously
      if BASS_ErrorGetCode <> BASS_ERROR_ALREADY then
      begin
        FLastError := Format('BASS_Init failed (error code %d).', [BASS_ErrorGetCode]);
        Exit;
      end;
    end;

    // Use logarithmic volume curve for natural perceptual fading
    BASS_SetConfig(BASS_CONFIG_CURVE_VOL, 1);

    FInitialized := True;
    PreloadAllSFX;
    Result := True;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      FInitialized := False;
      Result := False;
    end;
  end;
end;

procedure TAudioManager.Shutdown;
begin
  if not FInitialized then
    Exit;

  FreeFadingBGMNow;

  if FCurrentBGM <> 0 then
  begin
    BASS_ChannelStop(FCurrentBGM);
    BASS_StreamFree(FCurrentBGM);
    FCurrentBGM := 0;
  end;

  FCurrentTier := bgmNone;
  FreeAllSFX;

  BASS_Free;
  FInitialized := False;
end;

procedure TAudioManager.ApplyConfig(const AConfig: TAppConfig);
begin
  if Trim(AConfig.AudioDir) <> '' then
    FAudioDir := ResolveAudioDir(AConfig.AudioDir);

  FMuted := AConfig.Muted;
  FMasterVolume := ClampPercent(AConfig.MasterVolume);
  FBGMVolume := ClampPercent(AConfig.BGMVolume);
  FSFXVolume := ClampPercent(AConfig.SFXVolume);
  FDuckingLevel := ClampPercent(AConfig.DuckingLevel);

  ApplyBGMVolume(120);
end;

procedure TAudioManager.PreloadAllSFX;
var
  S: TSFXType;
  FilePath: string;
  {$IFDEF MSWINDOWS}
  WPath: UnicodeString;
  {$ENDIF}
begin
  if not FInitialized then
    Exit;

  FreeAllSFX;

  for S := Low(TSFXType) to High(TSFXType) do
  begin
    FilePath := IncludeTrailingPathDelimiter(FAudioDir) + GetSFXFileName(S);
    if not FileExists(FilePath) then
      Continue;

    // Load short WAV clips completely into RAM for zero-latency triggering
    {$IFDEF MSWINDOWS}
    WPath := UnicodeString(FilePath);
    FSFXSamples[S] := BASS_SampleLoad(
      False,
      PWideChar(WPath),
      0,
      0,
      SFX_MAX_POLYPHONY,
      BASS_SAMPLE_OVER_POS or BASS_UNICODE
    );
    {$ELSE}
    FSFXSamples[S] := BASS_SampleLoad(
      False,
      PAnsiChar(FilePath),
      0,
      0,
      SFX_MAX_POLYPHONY,
      BASS_SAMPLE_OVER_POS
    );
    {$ENDIF}
  end;
end;

procedure TAudioManager.FreeAllSFX;
var
  S: TSFXType;
begin
  for S := Low(TSFXType) to High(TSFXType) do
  begin
    if FSFXSamples[S] <> 0 then
    begin
      BASS_SampleStop(FSFXSamples[S]);
      BASS_SampleFree(FSFXSamples[S]);
      FSFXSamples[S] := 0;
    end;
  end;
end;

procedure TAudioManager.FreeFadingBGMNow;
begin
  if FFadingBGM <> 0 then
  begin
    BASS_ChannelStop(FFadingBGM);
    BASS_StreamFree(FFadingBGM);
    FFadingBGM := 0;
  end;
end;

procedure TAudioManager.ApplyBGMVolume(AFadeMs: DWORD);
var
  TargetVol: Single;
begin
  if (not FInitialized) or (FCurrentBGM = 0) then
    Exit;

  TargetVol := GetEffectiveBGMVolume;
  if AFadeMs > 0 then
    BASS_ChannelSlideAttribute(FCurrentBGM, BASS_ATTRIB_VOL, TargetVol, AFadeMs)
  else
    BASS_ChannelSetAttribute(FCurrentBGM, BASS_ATTRIB_VOL, TargetVol);
end;

procedure TAudioManager.Update;
begin
  if (not FInitialized) or (FFadingBGM = 0) then
    Exit;

  // Release outgoing crossfade stream cleanly once its volume slide completes
  if not BASS_ChannelIsSliding(FFadingBGM, BASS_ATTRIB_VOL) then
    FreeFadingBGMNow;
end;

procedure TAudioManager.PlayBGM(ATier: TBGMTier; ACrossfadeMs: DWORD);
var
  FilePath: string;
  NewStream: HSTREAM;
  TargetVol: Single;
  {$IFDEF MSWINDOWS}
  WPath: UnicodeString;
  {$ENDIF}
begin
  if not FInitialized then
    Exit;

  if ATier = bgmNone then
  begin
    StopBGM(ACrossfadeMs);
    Exit;
  end;

  // Avoid restarting stream if requested tier is already playing
  if (ATier = FCurrentTier) and (FCurrentBGM <> 0) and
     (BASS_ChannelIsActive(FCurrentBGM) = BASS_ACTIVE_PLAYING) then
    Exit;

  FilePath := IncludeTrailingPathDelimiter(FAudioDir) + GetBGMFileName(ATier);
  if not FileExists(FilePath) then
  begin
    FCurrentTier := ATier;
    Exit;
  end;

  // Open looping BGM stream
  {$IFDEF MSWINDOWS}
  WPath := UnicodeString(FilePath);
  NewStream := BASS_StreamCreateFile(
    False,
    PWideChar(WPath),
    0,
    0,
    BASS_SAMPLE_LOOP or BASS_UNICODE
  );
  {$ELSE}
  NewStream := BASS_StreamCreateFile(
    False,
    PAnsiChar(FilePath),
    0,
    0,
    BASS_SAMPLE_LOOP
  );
  {$ENDIF}

  if NewStream = 0 then
  begin
    FLastError := Format('Failed to open BGM "%s" (BASS error %d).',
      [ExtractFileName(FilePath), BASS_ErrorGetCode]);
    Exit;
  end;

  // Move currently playing BGM into the fade-out slot for seamless crossfading
  if FCurrentBGM <> 0 then
  begin
    FreeFadingBGMNow;
    if ACrossfadeMs > 0 then
    begin
      FFadingBGM := FCurrentBGM;
      BASS_ChannelSlideAttribute(FFadingBGM, BASS_ATTRIB_VOL, 0.0, ACrossfadeMs);
    end
    else
    begin
      BASS_ChannelStop(FCurrentBGM);
      BASS_StreamFree(FCurrentBGM);
    end;
  end;

  FCurrentBGM := NewStream;
  FCurrentTier := ATier;
  TargetVol := GetEffectiveBGMVolume;

  if ACrossfadeMs > 0 then
  begin
    BASS_ChannelSetAttribute(FCurrentBGM, BASS_ATTRIB_VOL, 0.0);
    BASS_ChannelPlay(FCurrentBGM, False);
    BASS_ChannelSlideAttribute(FCurrentBGM, BASS_ATTRIB_VOL, TargetVol, ACrossfadeMs);
  end
  else
  begin
    BASS_ChannelSetAttribute(FCurrentBGM, BASS_ATTRIB_VOL, TargetVol);
    BASS_ChannelPlay(FCurrentBGM, False);
  end;
end;

procedure TAudioManager.PlayBGMForLevel(ALevel: Integer; ACrossfadeMs: DWORD);
begin
  PlayBGM(GetBGMTierForLevel(ALevel), ACrossfadeMs);
end;

procedure TAudioManager.StopBGM(AFadeOutMs: DWORD);
begin
  if not FInitialized then
    Exit;

  FCurrentTier := bgmNone;
  if FCurrentBGM = 0 then
    Exit;

  if AFadeOutMs > 0 then
  begin
    FreeFadingBGMNow;
    FFadingBGM := FCurrentBGM;
    FCurrentBGM := 0;
    BASS_ChannelSlideAttribute(FFadingBGM, BASS_ATTRIB_VOL, 0.0, AFadeOutMs);
  end
  else
  begin
    BASS_ChannelStop(FCurrentBGM);
    BASS_StreamFree(FCurrentBGM);
    FCurrentBGM := 0;
  end;
end;

procedure TAudioManager.PauseBGM;
begin
  if FInitialized and (FCurrentBGM <> 0) then
    BASS_ChannelPause(FCurrentBGM);
end;

procedure TAudioManager.ResumeBGM;
begin
  if FInitialized and (FCurrentBGM <> 0) then
    BASS_ChannelPlay(FCurrentBGM, False);
end;

procedure TAudioManager.PlaySFX(ASFX: TSFXType; AVolumeScale: Single);
var
  Chan: HCHANNEL;
  Vol: Single;
begin
  if (not FInitialized) or FMuted then
    Exit;

  if FSFXSamples[ASFX] = 0 then
    Exit;

  Vol := GetEffectiveSFXVolume * AVolumeScale;
  if Vol <= 0.001 then
    Exit;
  if Vol > 1.0 then
    Vol := 1.0;

  Chan := BASS_SampleGetChannel(FSFXSamples[ASFX], False);
  if Chan <> 0 then
  begin
    BASS_ChannelSetAttribute(Chan, BASS_ATTRIB_VOL, Vol);
    BASS_ChannelPlay(Chan, True);
  end;
end;

procedure TAudioManager.StopAllSFX;
var
  S: TSFXType;
begin
  if not FInitialized then
    Exit;

  for S := Low(TSFXType) to High(TSFXType) do
    if FSFXSamples[S] <> 0 then
      BASS_SampleStop(FSFXSamples[S]);
end;

procedure TAudioManager.SetDucking(AActive: Boolean; AFadeMs: DWORD);
begin
  if FDucked = AActive then
    Exit;

  FDucked := AActive;
  ApplyBGMVolume(AFadeMs);
end;

procedure TAudioManager.ToggleMute;
begin
  SetMuted(not FMuted);
end;

procedure TAudioManager.SetMuted(AValue: Boolean);
begin
  if FMuted = AValue then
    Exit;

  FMuted := AValue;
  ApplyBGMVolume(80);
end;

procedure TAudioManager.SetMasterVolume(AValue: Integer);
begin
  FMasterVolume := ClampPercent(AValue);
  ApplyBGMVolume(50);
end;

procedure TAudioManager.SetBGMVolume(AValue: Integer);
begin
  FBGMVolume := ClampPercent(AValue);
  ApplyBGMVolume(50);
end;

procedure TAudioManager.SetSFXVolume(AValue: Integer);
begin
  FSFXVolume := ClampPercent(AValue);
end;

procedure TAudioManager.SetDuckingLevel(AValue: Integer);
begin
  FDuckingLevel := ClampPercent(AValue);
  if FDucked then
    ApplyBGMVolume(120);
end;

function TAudioManager.GetCurrentBGMName: string;
begin
  if FMuted then
  begin
    Result := 'Muted';
    Exit;
  end;

  case FCurrentTier of
    bgmMenu:  Result := 'BGM Menu';
    bgmTier1: Result := 'BGM Tier 1';
    bgmTier2: Result := 'BGM Tier 2';
    bgmTier3: Result := 'BGM Tier 3';
  else
    Result := 'Idle';
  end;
end;

finalization
  FreeAndNil(GAudioManager);

end.

