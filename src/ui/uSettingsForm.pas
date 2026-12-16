unit uSettingsForm;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  Forms,
  Controls,
  Graphics,
  Dialogs,
  ExtCtrls,
  StdCtrls,
  ComCtrls,
  Spin,
  uGameTypes,
  uSecurity,
  uAudioManager,
  uGeminiService;

type
  { TSettingsForm }
  TSettingsForm = class(TForm)
    btnCancel: TButton;
    btnResetDefaults: TButton;
    btnSave: TButton;
    btnTestAI: TButton;
    btnTestSFX: TButton;
    chkFullscreen: TCheckBox;
    chkMuted: TCheckBox;
    chkOfflineFallback: TCheckBox;
    chkShowApiKey: TCheckBox;
    chkShowFactCard: TCheckBox;
    chkVSync: TCheckBox;
    cmbAIModel: TComboBox;
    cmbDefaultMode: TComboBox;
    cmbLanguage: TComboBox;
    edtAIEndpoint: TEdit;
    edtApiKey: TEdit;
    edtCurrencySymbol: TEdit;
    edtPlayerName: TEdit;
    lblAIEndpoint: TLabel;
    lblAIModel: TLabel;
    lblAIStatus: TLabel;
    lblApiKey: TLabel;
    lblBGMVal: TLabel;
    lblBGMVol: TLabel;
    lblCurrencySymbol: TLabel;
    lblDefaultMode: TLabel;
    lblDucking: TLabel;
    lblDuckingVal: TLabel;
    lblHeaderSubtitle: TLabel;
    lblHeaderTitle: TLabel;
    lblLanguage: TLabel;
    lblMasterVal: TLabel;
    lblMasterVol: TLabel;
    lblPlayerName: TLabel;
    lblSFXVal: TLabel;
    lblSFXVol: TLabel;
    lblTargetFPS: TLabel;
    lblTimeoutMs: TLabel;
    pcSettings: TPageControl;
    pnlBottom: TPanel;
    pnlHeader: TPanel;
    spnTargetFPS: TSpinEdit;
    spnTimeoutMs: TSpinEdit;
    tbBGMVolume: TTrackBar;
    tbDuckingLevel: TTrackBar;
    tbMasterVolume: TTrackBar;
    tbSFXVolume: TTrackBar;
    tsAudio: TTabSheet;
    tsGeminiAI: TTabSheet;
    tsGeneral: TTabSheet;
    procedure AudioControlChange(Sender: TObject);
    procedure btnResetDefaultsClick(Sender: TObject);
    procedure btnSaveClick(Sender: TObject);
    procedure btnTestAIClick(Sender: TObject);
    procedure btnTestSFXClick(Sender: TObject);
    procedure chkShowApiKeyChange(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
  private
    FConfig: TAppConfig;
    FOriginalConfig: TAppConfig;
    FUpdatingUI: Boolean;
    procedure PopulateUIFromConfig(const AConfig: TAppConfig);
    procedure ReadUIToConfig(var AConfig: TAppConfig);
    procedure UpdateAudioLabels;
    procedure PreviewAudioLive;
  public
    procedure LoadConfig(const AConfig: TAppConfig);
    function GetUpdatedConfig: TAppConfig;
    class function Execute(var AConfig: TAppConfig; AOwner: TComponent = nil): Boolean;
  end;

var
  SettingsForm: TSettingsForm;

implementation

{$R *.lfm}

const
  DEFAULT_ENDPOINT = 'https://generativelanguage.googleapis.com/v1beta/models/';

{ TSettingsForm }

procedure TSettingsForm.FormCreate(Sender: TObject);
begin
  FUpdatingUI := False;
  pcSettings.ActivePageIndex := 0;
end;

procedure TSettingsForm.FormShow(Sender: TObject);
begin
  lblAIStatus.Caption := 'Status: Not tested';
  lblAIStatus.Font.Color := clWindowText;
  chkShowApiKey.Checked := False;
  chkShowApiKeyChange(nil);
  UpdateAudioLabels;
end;

procedure TSettingsForm.UpdateAudioLabels;
begin
  lblMasterVal.Caption := IntToStr(tbMasterVolume.Position) + '%';
  lblBGMVal.Caption := IntToStr(tbBGMVolume.Position) + '%';
  lblSFXVal.Caption := IntToStr(tbSFXVolume.Position) + '%';
  lblDuckingVal.Caption := IntToStr(tbDuckingLevel.Position) + '%';

  tbMasterVolume.Enabled := not chkMuted.Checked;
  tbBGMVolume.Enabled := not chkMuted.Checked;
  tbSFXVolume.Enabled := not chkMuted.Checked;
  tbDuckingLevel.Enabled := not chkMuted.Checked;
end;

procedure TSettingsForm.PreviewAudioLive;
begin
  Audio.Muted := chkMuted.Checked;
  Audio.MasterVolume := tbMasterVolume.Position;
  Audio.BGMVolume := tbBGMVolume.Position;
  Audio.SFXVolume := tbSFXVolume.Position;
  Audio.DuckingLevel := tbDuckingLevel.Position;
end;

procedure TSettingsForm.PopulateUIFromConfig(const AConfig: TAppConfig);
var
  PlainKey: string;
begin
  FUpdatingUI := True;
  try
    // [General & Display]
    edtPlayerName.Text := AConfig.PlayerName;
    if SameText(AConfig.Language, 'id') then
      cmbLanguage.ItemIndex := 1
    else
      cmbLanguage.ItemIndex := 0;

    case AConfig.DefaultMode of
      gmMarathon100: cmbDefaultMode.ItemIndex := 1;
      gmCustomAI:    cmbDefaultMode.ItemIndex := 2;
    else
      cmbDefaultMode.ItemIndex := 0;
    end;

    edtCurrencySymbol.Text := AConfig.CurrencySymbol;
    if AConfig.TargetFPS < spnTargetFPS.MinValue then
      spnTargetFPS.Value := 60
    else if AConfig.TargetFPS > spnTargetFPS.MaxValue then
      spnTargetFPS.Value := spnTargetFPS.MaxValue
    else
      spnTargetFPS.Value := AConfig.TargetFPS;

    chkShowFactCard.Checked := AConfig.ShowFactCard;
    chkFullscreen.Checked := AConfig.Fullscreen;
    chkVSync.Checked := AConfig.VSync;

    // [Audio]
    chkMuted.Checked := AConfig.Muted;
    tbMasterVolume.Position := AConfig.MasterVolume;
    tbBGMVolume.Position := AConfig.BGMVolume;
    tbSFXVolume.Position := AConfig.SFXVolume;
    tbDuckingLevel.Position := AConfig.DuckingLevel;
    UpdateAudioLabels;

    // [Gemini AI]
    PlainKey := Trim(AConfig.DecryptedApiKey);
    if (PlainKey = '') and (Trim(AConfig.EncryptedApiKey) <> '') then
      PlainKey := DecryptApiKey(AConfig.EncryptedApiKey);
    edtApiKey.Text := PlainKey;

    if Trim(AConfig.AIModel) <> '' then
      cmbAIModel.Text := Trim(AConfig.AIModel)
    else
      cmbAIModel.Text := 'gemini-2.5-flash';

    if Trim(AConfig.AIEndpoint) <> '' then
      edtAIEndpoint.Text := Trim(AConfig.AIEndpoint)
    else
      edtAIEndpoint.Text := DEFAULT_ENDPOINT;

    if AConfig.AITimeoutMs < spnTimeoutMs.MinValue then
      spnTimeoutMs.Value := 10000
    else if AConfig.AITimeoutMs > spnTimeoutMs.MaxValue then
      spnTimeoutMs.Value := spnTimeoutMs.MaxValue
    else
      spnTimeoutMs.Value := AConfig.AITimeoutMs;

    chkOfflineFallback.Checked := AConfig.EnableOfflineFallback;
  finally
    FUpdatingUI := False;
  end;
end;

procedure TSettingsForm.ReadUIToConfig(var AConfig: TAppConfig);
var
  CleanPlayer, CleanCurrency, CleanKey, CleanModel, CleanEndpoint: string;
begin
  // [General & Display]
  CleanPlayer := Trim(edtPlayerName.Text);
  if CleanPlayer = '' then
    CleanPlayer := 'Player 1';
  AConfig.PlayerName := CleanPlayer;

  if cmbLanguage.ItemIndex = 1 then
    AConfig.Language := 'id'
  else
    AConfig.Language := 'en';

  case cmbDefaultMode.ItemIndex of
    1: AConfig.DefaultMode := gmMarathon100;
    2: AConfig.DefaultMode := gmCustomAI;
  else
    AConfig.DefaultMode := gmClassic10;
  end;

  CleanCurrency := Trim(edtCurrencySymbol.Text);
  if CleanCurrency = '' then
    CleanCurrency := 'Rp';
  AConfig.CurrencySymbol := CleanCurrency;

  AConfig.TargetFPS := spnTargetFPS.Value;
  AConfig.ShowFactCard := chkShowFactCard.Checked;
  AConfig.Fullscreen := chkFullscreen.Checked;
  AConfig.VSync := chkVSync.Checked;

  // [Audio]
  AConfig.Muted := chkMuted.Checked;
  AConfig.MasterVolume := tbMasterVolume.Position;
  AConfig.BGMVolume := tbBGMVolume.Position;
  AConfig.SFXVolume := tbSFXVolume.Position;
  AConfig.DuckingLevel := tbDuckingLevel.Position;

  // [Gemini AI]
  CleanKey := Trim(edtApiKey.Text);
  AConfig.DecryptedApiKey := CleanKey;
  AConfig.EncryptedApiKey := EncryptApiKey(CleanKey);

  CleanModel := Trim(cmbAIModel.Text);
  if CleanModel = '' then
    CleanModel := 'gemini-2.5-flash';
  AConfig.AIModel := CleanModel;

  CleanEndpoint := Trim(edtAIEndpoint.Text);
  if CleanEndpoint = '' then
    CleanEndpoint := DEFAULT_ENDPOINT;
  AConfig.AIEndpoint := CleanEndpoint;

  AConfig.AITimeoutMs := spnTimeoutMs.Value;
  AConfig.EnableOfflineFallback := chkOfflineFallback.Checked;
end;

procedure TSettingsForm.LoadConfig(const AConfig: TAppConfig);
begin
  FConfig := AConfig;
  FOriginalConfig := AConfig;
  PopulateUIFromConfig(FConfig);
end;

function TSettingsForm.GetUpdatedConfig: TAppConfig;
begin
  Result := FConfig;
end;

procedure TSettingsForm.AudioControlChange(Sender: TObject);
begin
  if FUpdatingUI then
    Exit;

  UpdateAudioLabels;
  PreviewAudioLive;
end;

procedure TSettingsForm.btnTestSFXClick(Sender: TObject);
begin
  PreviewAudioLive;
  Audio.PlaySFX(sfxCorrect);
end;

procedure TSettingsForm.chkShowApiKeyChange(Sender: TObject);
begin
  if chkShowApiKey.Checked then
  begin
    edtApiKey.EchoMode := emNormal;
    edtApiKey.PasswordChar := #0;
  end
  else
  begin
    edtApiKey.EchoMode := emPassword;
    edtApiKey.PasswordChar := '*';
  end;
end;

procedure TSettingsForm.btnTestAIClick(Sender: TObject);
var
  PrevEndpoint, StatusMsg: string;
  OK: Boolean;
begin
  btnTestAI.Enabled := False;
  lblAIStatus.Font.Color := clNavy;
  lblAIStatus.Caption := 'Testing connection to Gemini API...';
  Screen.Cursor := crHourGlass;
  Application.ProcessMessages;

  PrevEndpoint := Gemini.Endpoint;
  try
    if Trim(edtAIEndpoint.Text) <> '' then
      Gemini.Endpoint := Trim(edtAIEndpoint.Text);

    OK := Gemini.TestConnection(
      StatusMsg,
      Trim(edtApiKey.Text),
      Trim(cmbAIModel.Text)
    );

    if OK then
    begin
      lblAIStatus.Font.Color := clGreen;
      lblAIStatus.Caption := 'OK: ' + StatusMsg;
    end
    else
    begin
      lblAIStatus.Font.Color := clRed;
      lblAIStatus.Caption := StatusMsg;
    end;
  finally
    Gemini.Endpoint := PrevEndpoint;
    Screen.Cursor := crDefault;
    btnTestAI.Enabled := True;
  end;
end;

procedure TSettingsForm.btnResetDefaultsClick(Sender: TObject);
var
  DefCfg: TAppConfig;
begin
  DefCfg := FConfig;
  DefCfg.PlayerName := 'Player 1';
  DefCfg.Language := 'en';
  DefCfg.DefaultMode := gmClassic10;
  DefCfg.CurrencySymbol := 'Rp';
  DefCfg.TargetFPS := 60;
  DefCfg.ShowFactCard := True;
  DefCfg.Fullscreen := False;
  DefCfg.VSync := True;

  DefCfg.Muted := False;
  DefCfg.MasterVolume := 100;
  DefCfg.BGMVolume := 80;
  DefCfg.SFXVolume := 100;
  DefCfg.DuckingLevel := 30;

  DefCfg.AIModel := 'gemini-2.5-flash';
  DefCfg.AIEndpoint := DEFAULT_ENDPOINT;
  DefCfg.AITimeoutMs := 10000;
  DefCfg.EnableOfflineFallback := True;

  PopulateUIFromConfig(DefCfg);
  PreviewAudioLive;
end;

procedure TSettingsForm.btnSaveClick(Sender: TObject);
begin
  ReadUIToConfig(FConfig);
  ModalResult := mrOK;
end;

class function TSettingsForm.Execute(var AConfig: TAppConfig;
  AOwner: TComponent): Boolean;
var
  Dlg: TSettingsForm;
begin
  Dlg := TSettingsForm.Create(AOwner);
  try
    Dlg.LoadConfig(AConfig);
    if Dlg.ShowModal = mrOK then
    begin
      AConfig := Dlg.GetUpdatedConfig;
      Result := True;
    end
    else
    begin
      // Revert live audio preview when user cancels dialog
      Audio.ApplyConfig(Dlg.FOriginalConfig);
      Result := False;
    end;
  finally
    Dlg.Free;
  end;
end;

end.

