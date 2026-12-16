unit uEditorForm;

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
  uQuestionRepo,
  uGeminiService,
  uSecurity,
  uLocalization;

type
  { TEditorForm }
  TEditorForm = class(TForm)
    btnCancelEdit: TButton;
    btnClearStaging: TButton;
    btnClose: TButton;
    btnCommitStaging: TButton;
    btnDeleteQuestion: TButton;
    btnExportPackJSON: TButton;
    btnGenerateAI: TButton;
    btnLoadPackJSON: TButton;
    btnNewQuestion: TButton;
    btnRefresh: TButton;
    btnRefreshQuota: TButton;
    btnResetAllCycles: TButton;
    btnResetCycles: TButton;
    btnSaveQuestion: TButton;
    btnSelectAllStaging: TButton;
    btnSelectValidStaging: TButton;
    btnToggleActive: TButton;
    chkActiveOnly: TCheckBox;
    chkIsActive: TCheckBox;
    cmbAICategory: TComboBox;
    cmbCategory: TComboBox;
    cmbConflictAction: TComboBox;
    cmbCorrect: TComboBox;
    cmbFilterCategory: TComboBox;
    cmbFilterLang: TComboBox;
    cmbFilterLevel: TComboBox;
    cmbFilterSource: TComboBox;
    dlgOpenPack: TOpenDialog;
    dlgSavePack: TSaveDialog;
    edtAITopic: TEdit;
    edtOptAEN: TEdit;
    edtOptAID: TEdit;
    edtOptBEN: TEdit;
    edtOptBID: TEdit;
    edtOptCEN: TEdit;
    edtOptCID: TEdit;
    edtOptDEN: TEdit;
    edtOptDID: TEdit;
    edtSearch: TEdit;
    edtUUID: TEdit;
    lblAICategory: TLabel;
    lblAICount: TLabel;
    lblAILevel: TLabel;
    lblAIProgress: TLabel;
    lblAITopic: TLabel;
    lblCategory: TLabel;
    lblConflictAction: TLabel;
    lblCorrect: TLabel;
    lblExpEN: TLabel;
    lblExpENCount: TLabel;
    lblExpID: TLabel;
    lblExpIDCount: TLabel;
    lblFilterCategory: TLabel;
    lblFilterLang: TLabel;
    lblFilterLevel: TLabel;
    lblFilterSource: TLabel;
    lblHeaderSubtitle: TLabel;
    lblHeaderTitle: TLabel;
    lblLevel: TLabel;
    lblListCount: TLabel;
    lblOptAEN: TLabel;
    lblOptAID: TLabel;
    lblOptBEN: TLabel;
    lblOptBID: TLabel;
    lblOptCEN: TLabel;
    lblOptCID: TLabel;
    lblOptDEN: TLabel;
    lblOptDID: TLabel;
    lblQEN: TLabel;
    lblQENCount: TLabel;
    lblQID: TLabel;
    lblQIDCount: TLabel;
    lblQuotaSummary: TLabel;
    lblSearch: TLabel;
    lblUUID: TLabel;
    lblValidationStatus: TLabel;
    lvQuestions: TListView;
    lvQuota: TListView;
    lvStaging: TListView;
    memExpEN: TMemo;
    memExpID: TMemo;
    memQuestionEN: TMemo;
    memQuestionID: TMemo;
    pcEditor: TPageControl;
    pcLang: TPageControl;
    pnlAIGenControls: TPanel;
    pnlBankList: TPanel;
    pnlDetailBottom: TPanel;
    pnlFilter: TPanel;
    pnlHeader: TPanel;
    pnlListActions: TPanel;
    pnlMeta: TPanel;
    pnlQuestionDetail: TPanel;
    pnlQuotaTop: TPanel;
    pnlStagingBottom: TPanel;
    sbEditor: TStatusBar;
    splBank: TSplitter;
    spnAICount: TSpinEdit;
    spnAILevel: TSpinEdit;
    spnLevel: TSpinEdit;
    tsAIGenerator: TTabSheet;
    tsBank: TTabSheet;
    tsLangEN: TTabSheet;
    tsLangID: TTabSheet;
    tsQuota: TTabSheet;
    procedure btnCancelEditClick(Sender: TObject);
    procedure btnClearStagingClick(Sender: TObject);
    procedure btnCommitStagingClick(Sender: TObject);
    procedure btnDeleteQuestionClick(Sender: TObject);
    procedure btnExportPackJSONClick(Sender: TObject);
    procedure btnGenerateAIClick(Sender: TObject);
    procedure btnLoadPackJSONClick(Sender: TObject);
    procedure btnNewQuestionClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure btnRefreshQuotaClick(Sender: TObject);
    procedure btnResetAllCyclesClick(Sender: TObject);
    procedure btnResetCyclesClick(Sender: TObject);
    procedure btnSaveQuestionClick(Sender: TObject);
    procedure btnSelectAllStagingClick(Sender: TObject);
    procedure btnSelectValidStagingClick(Sender: TObject);
    procedure btnToggleActiveClick(Sender: TObject);
    procedure FilterControlChange(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure lvQuestionsSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure pcEditorChange(Sender: TObject);
    procedure TranslationTextChange(Sender: TObject);
  private
    FQuestions: TQuestionArray;
    FCurrentQuestion: TQuestionRecord;
    FStagingItems: TStagingQuestionArray;
    FUpdatingUI: Boolean;
    FIsGeneratingAI: Boolean;
    FStagingFromAI: Boolean;
    FLastAITopic: string;
    FLastAILevel: Integer;

    procedure SetStatus(const AText: string);
    procedure RefreshCategories;
    procedure LoadQuestionList(ASelectID: Int64 = 0);
    procedure PopulateDetail(const AQ: TQuestionRecord);
    procedure ReadDetailIntoQuestion(var AQ: TQuestionRecord);
    procedure UpdateCharCountersAndValidation;
    procedure RefreshStagingList;
    procedure SyncStagingCheckboxes;
    procedure RefreshQuotaDashboard;
    procedure HandleAIGenerateResult(const AQuestions: TQuestionArray; const AErrorMsg: string);
  public
    function CloseQuery: Boolean; override;
    class procedure Execute(AOwner: TComponent = nil);
  end;

var
  EditorForm: TEditorForm;

implementation

{$R *.lfm}

{ TEditorForm }

procedure TEditorForm.FormCreate(Sender: TObject);
begin
  FUpdatingUI := False;
  FIsGeneratingAI := False;
  FStagingFromAI := False;
  FLastAITopic := '';
  FLastAILevel := 1;
  ClearQuestionRecord(FCurrentQuestion);
  pcEditor.ActivePageIndex := 0;
  pcLang.ActivePageIndex := 0;
end;

procedure TEditorForm.FormShow(Sender: TObject);
begin
  RefreshCategories;
  LoadQuestionList;
  RefreshQuotaDashboard;
end;

function TEditorForm.CloseQuery: Boolean;
begin
  if FIsGeneratingAI then
  begin
    MessageDlg('Please wait for the active Gemini AI generation request to complete.',
      mtInformation, [mbOK], 0);
    Result := False;
    Exit;
  end;
  Result := inherited CloseQuery;
end;

procedure TEditorForm.SetStatus(const AText: string);
begin
  sbEditor.SimpleText := AText;
end;

procedure TEditorForm.RefreshCategories;
const
  DEFAULT_CATS: array[0..5] of string = (
    'General', 'Science', 'History', 'Geography', 'Technology', 'Culture'
  );
var
  Cats: TGameStringArray;
  I, Idx: Integer;
  PrevFilter, PrevEdit, PrevAI: string;

  procedure AddUnique(ACombo: TComboBox; const AVal: string);
  begin
    if (Trim(AVal) <> '') and (ACombo.Items.IndexOf(AVal) < 0) then
      ACombo.Items.Add(AVal);
  end;

begin
  FUpdatingUI := True;
  try
    PrevFilter := cmbFilterCategory.Text;
    PrevEdit := cmbCategory.Text;
    PrevAI := cmbAICategory.Text;

    cmbFilterCategory.Items.BeginUpdate;
    cmbCategory.Items.BeginUpdate;
    cmbAICategory.Items.BeginUpdate;
    try
      cmbFilterCategory.Items.Clear;
      cmbFilterCategory.Items.Add('All Categories');
      cmbCategory.Items.Clear;
      cmbAICategory.Items.Clear;

      for I := Low(DEFAULT_CATS) to High(DEFAULT_CATS) do
      begin
        AddUnique(cmbFilterCategory, DEFAULT_CATS[I]);
        AddUnique(cmbCategory, DEFAULT_CATS[I]);
        AddUnique(cmbAICategory, DEFAULT_CATS[I]);
      end;

      Cats := QuestionRepo.GetDistinctCategories;
      for I := 0 to High(Cats) do
      begin
        AddUnique(cmbFilterCategory, Cats[I]);
        AddUnique(cmbCategory, Cats[I]);
        AddUnique(cmbAICategory, Cats[I]);
      end;

      Idx := cmbFilterCategory.Items.IndexOf(PrevFilter);
      if Idx >= 0 then
        cmbFilterCategory.ItemIndex := Idx
      else
        cmbFilterCategory.ItemIndex := 0;

      if Trim(PrevEdit) <> '' then
        cmbCategory.Text := PrevEdit
      else
        cmbCategory.Text := 'General';

      if Trim(PrevAI) <> '' then
        cmbAICategory.Text := PrevAI
      else
        cmbAICategory.Text := 'Science';
    finally
      cmbAICategory.Items.EndUpdate;
      cmbCategory.Items.EndUpdate;
      cmbFilterCategory.Items.EndUpdate;
    end;
  finally
    FUpdatingUI := False;
  end;
end;

procedure TEditorForm.LoadQuestionList(ASelectID: Int64);
var
  Filter: TQuestionFilter;
  I: Integer;
  Item, SelectedItem: TListItem;
  LangBadge, SrcBadge, Preview: string;
  HasID, HasEN: Boolean;
begin
  Filter := Default(TQuestionFilter);
  Filter.Level := cmbFilterLevel.ItemIndex; // 0 = All Levels, 1..10 = Level 1..10
  if cmbFilterCategory.ItemIndex > 0 then
    Filter.Category := cmbFilterCategory.Text;
  if cmbFilterSource.ItemIndex > 0 then
    Filter.Source := cmbFilterSource.Text;
  if cmbFilterLang.ItemIndex > 0 then
    Filter.LangStatus := cmbFilterLang.Text;
  Filter.SearchText := Trim(edtSearch.Text);
  Filter.ActiveOnly := chkActiveOnly.Checked;

  FQuestions := QuestionRepo.SearchQuestions(Filter);
  SelectedItem := nil;

  FUpdatingUI := True;
  lvQuestions.Items.BeginUpdate;
  try
    lvQuestions.Items.Clear;
    for I := 0 to High(FQuestions) do
    begin
      HasID := HasValidTranslation(FQuestions[I].TransID);
      HasEN := HasValidTranslation(FQuestions[I].TransEN);

      if HasID and HasEN then
        LangBadge := 'ID+EN'
      else if HasID then
        LangBadge := 'ID'
      else if HasEN then
        LangBadge := 'EN'
      else
        LangBadge := '-';

      if FQuestions[I].Source = qsGeminiAI then
        SrcBadge := 'AI'
      else
        SrcBadge := 'MAN';

      if HasID then
        Preview := FQuestions[I].TransID.QuestionText
      else
        Preview := FQuestions[I].TransEN.QuestionText;

      Item := lvQuestions.Items.Add;
      Item.Caption := IntToStr(FQuestions[I].ID);
      Item.Data := Pointer(PtrInt(I));
      Item.SubItems.Add(IntToStr(FQuestions[I].Level));
      Item.SubItems.Add(FQuestions[I].Category);
      Item.SubItems.Add(AnswerOptionToChar(FQuestions[I].CorrectOption));
      Item.SubItems.Add(LangBadge);
      Item.SubItems.Add(SrcBadge);
      if FQuestions[I].IsActive then
        Item.SubItems.Add('Yes')
      else
        Item.SubItems.Add('No');
      Item.SubItems.Add(Preview);

      if (ASelectID > 0) and (FQuestions[I].ID = ASelectID) then
        SelectedItem := Item;
    end;
  finally
    lvQuestions.Items.EndUpdate;
    FUpdatingUI := False;
  end;

  lblListCount.Caption := Format('%d questions', [Length(FQuestions)]);
  SetStatus(Format('Loaded %d matching questions from SQLite.', [Length(FQuestions)]));

  if SelectedItem <> nil then
  begin
    SelectedItem.Selected := True;
    SelectedItem.Focused := True;
    SelectedItem.MakeVisible(False);
    PopulateDetail(FQuestions[PtrInt(SelectedItem.Data)]);
  end
  else if lvQuestions.Items.Count > 0 then
  begin
    lvQuestions.Items[0].Selected := True;
    lvQuestions.Items[0].Focused := True;
    PopulateDetail(FQuestions[0]);
  end
  else
  begin
    ClearQuestionRecord(FCurrentQuestion);
    FCurrentQuestion.UUID := GenerateUUIDv4;
    PopulateDetail(FCurrentQuestion);
  end;
end;

procedure TEditorForm.PopulateDetail(const AQ: TQuestionRecord);
begin
  FCurrentQuestion := AQ;
  FUpdatingUI := True;
  try
    edtUUID.Text := AQ.UUID;
    chkIsActive.Checked := AQ.IsActive;
    spnLevel.Value := AQ.Level;
    cmbCategory.Text := AQ.Category;
    cmbCorrect.ItemIndex := Ord(AQ.CorrectOption) - Ord(aoA);

    // Indonesian translation fields
    memQuestionID.Text := AQ.TransID.QuestionText;
    edtOptAID.Text := AQ.TransID.Options[aoA];
    edtOptBID.Text := AQ.TransID.Options[aoB];
    edtOptCID.Text := AQ.TransID.Options[aoC];
    edtOptDID.Text := AQ.TransID.Options[aoD];
    memExpID.Text := AQ.TransID.Explanation;

    // English translation fields
    memQuestionEN.Text := AQ.TransEN.QuestionText;
    edtOptAEN.Text := AQ.TransEN.Options[aoA];
    edtOptBEN.Text := AQ.TransEN.Options[aoB];
    edtOptCEN.Text := AQ.TransEN.Options[aoC];
    edtOptDEN.Text := AQ.TransEN.Options[aoD];
    memExpEN.Text := AQ.TransEN.Explanation;
  finally
    FUpdatingUI := False;
  end;

  UpdateCharCountersAndValidation;
end;

procedure TEditorForm.ReadDetailIntoQuestion(var AQ: TQuestionRecord);
begin
  AQ.UUID := Trim(edtUUID.Text);
  if AQ.UUID = '' then
    AQ.UUID := GenerateUUIDv4;

  AQ.IsActive := chkIsActive.Checked;
  AQ.Level := spnLevel.Value;
  AQ.Category := Trim(cmbCategory.Text);
  if AQ.Category = '' then
    AQ.Category := 'General';

  case cmbCorrect.ItemIndex of
    1: AQ.CorrectOption := aoB;
    2: AQ.CorrectOption := aoC;
    3: AQ.CorrectOption := aoD;
  else
    AQ.CorrectOption := aoA;
  end;

  AQ.TransID.LangCode := 'id';
  AQ.TransID.QuestionText := Trim(memQuestionID.Text);
  AQ.TransID.Options[aoA] := Trim(edtOptAID.Text);
  AQ.TransID.Options[aoB] := Trim(edtOptBID.Text);
  AQ.TransID.Options[aoC] := Trim(edtOptCID.Text);
  AQ.TransID.Options[aoD] := Trim(edtOptDID.Text);
  AQ.TransID.Explanation := Trim(memExpID.Text);

  AQ.TransEN.LangCode := 'en';
  AQ.TransEN.QuestionText := Trim(memQuestionEN.Text);
  AQ.TransEN.Options[aoA] := Trim(edtOptAEN.Text);
  AQ.TransEN.Options[aoB] := Trim(edtOptBEN.Text);
  AQ.TransEN.Options[aoC] := Trim(edtOptCEN.Text);
  AQ.TransEN.Options[aoD] := Trim(edtOptDEN.Text);
  AQ.TransEN.Explanation := Trim(memExpEN.Text);
end;

procedure TEditorForm.UpdateCharCountersAndValidation;
var
  Draft: TQuestionRecord;
  ErrMsg: string;
begin
  lblQIDCount.Caption := Format('%d / %d', [Length(Trim(memQuestionID.Text)), MAX_QUESTION_LEN]);
  lblExpIDCount.Caption := Format('%d / %d', [Length(Trim(memExpID.Text)), MAX_EXPLANATION_LEN]);
  lblQENCount.Caption := Format('%d / %d', [Length(Trim(memQuestionEN.Text)), MAX_QUESTION_LEN]);
  lblExpENCount.Caption := Format('%d / %d', [Length(Trim(memExpEN.Text)), MAX_EXPLANATION_LEN]);

  Draft := FCurrentQuestion;
  ReadDetailIntoQuestion(Draft);

  if QuestionRepo.ValidateQuestion(Draft, ErrMsg) then
  begin
    lblValidationStatus.Font.Color := clGreen;
    if Draft.ID > 0 then
      lblValidationStatus.Caption := Format('Valid (Editing Question #%d)', [Draft.ID])
    else
      lblValidationStatus.Caption := 'Valid (Ready to save new question)';
  end
  else
  begin
    lblValidationStatus.Font.Color := clMaroon;
    lblValidationStatus.Caption := ErrMsg;
  end;
end;

procedure TEditorForm.FilterControlChange(Sender: TObject);
begin
  if FUpdatingUI then
    Exit;
  LoadQuestionList;
end;

procedure TEditorForm.TranslationTextChange(Sender: TObject);
begin
  if FUpdatingUI then
    Exit;
  UpdateCharCountersAndValidation;
end;

procedure TEditorForm.lvQuestionsSelectItem(Sender: TObject; Item: TListItem;
  Selected: Boolean);
var
  Idx: PtrInt;
begin
  if FUpdatingUI or (not Selected) or (Item = nil) then
    Exit;

  Idx := PtrInt(Item.Data);
  if (Idx >= 0) and (Idx <= High(FQuestions)) then
    PopulateDetail(FQuestions[Idx]);
end;

procedure TEditorForm.btnRefreshClick(Sender: TObject);
begin
  RefreshCategories;
  LoadQuestionList(FCurrentQuestion.ID);
end;

procedure TEditorForm.btnNewQuestionClick(Sender: TObject);
var
  NewQ: TQuestionRecord;
begin
  ClearQuestionRecord(NewQ);
  NewQ.UUID := GenerateUUIDv4;
  if cmbFilterLevel.ItemIndex > 0 then
    NewQ.Level := cmbFilterLevel.ItemIndex;
  if cmbFilterCategory.ItemIndex > 0 then
    NewQ.Category := cmbFilterCategory.Text;

  lvQuestions.Selected := nil;
  PopulateDetail(NewQ);
  pcLang.ActivePage := tsLangID;
  if memQuestionID.CanFocus then
    memQuestionID.SetFocus;
  SetStatus('Creating new bilingual question...');
end;

procedure TEditorForm.btnSaveQuestionClick(Sender: TObject);
var
  Draft: TQuestionRecord;
  ErrMsg: string;
  IsDup: Boolean;
begin
  Draft := FCurrentQuestion;
  ReadDetailIntoQuestion(Draft);

  if not QuestionRepo.ValidateQuestion(Draft, ErrMsg) then
  begin
    MessageDlg('Validation Failed: ' + ErrMsg, mtWarning, [mbOK], 0);
    Exit;
  end;

  IsDup := QuestionRepo.IsDuplicateQuestion(Draft.TransID.QuestionText, Draft.ID) or
           QuestionRepo.IsDuplicateQuestion(Draft.TransEN.QuestionText, Draft.ID);
  if IsDup then
  begin
    if MessageDlg('A question with identical text already exists in SQLite. Save anyway?',
      mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
      Exit;
  end;

  if QuestionRepo.SaveQuestion(Draft) then
  begin
    FCurrentQuestion := Draft;
    RefreshCategories;
    LoadQuestionList(Draft.ID);
    RefreshQuotaDashboard;
    SetStatus(Format('Question #%d saved successfully.', [Draft.ID]));
  end
  else
    MessageDlg('Failed to save question: ' + QuestionRepo.LastError, mtError, [mbOK], 0);
end;

procedure TEditorForm.btnCancelEditClick(Sender: TObject);
var
  Reloaded: TQuestionRecord;
begin
  if (FCurrentQuestion.ID > 0) and
     QuestionRepo.GetQuestionByID(FCurrentQuestion.ID, Reloaded) then
    PopulateDetail(Reloaded)
  else
    PopulateDetail(FCurrentQuestion);
  SetStatus('Changes reverted.');
end;

procedure TEditorForm.btnDeleteQuestionClick(Sender: TObject);
begin
  if FCurrentQuestion.ID <= 0 then
    Exit;

  if MessageDlg(Format('Delete Question #%d permanently from SQLite?', [FCurrentQuestion.ID]),
    mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;

  if QuestionRepo.DeleteQuestion(FCurrentQuestion.ID) then
  begin
    LoadQuestionList;
    RefreshQuotaDashboard;
    SetStatus('Question deleted.');
  end
  else
    MessageDlg('Delete failed: ' + QuestionRepo.LastError, mtError, [mbOK], 0);
end;

procedure TEditorForm.btnToggleActiveClick(Sender: TObject);
var
  NewState: Boolean;
begin
  if FCurrentQuestion.ID <= 0 then
    Exit;

  NewState := not FCurrentQuestion.IsActive;
  if QuestionRepo.SetQuestionActive(FCurrentQuestion.ID, NewState) then
  begin
    LoadQuestionList(FCurrentQuestion.ID);
    RefreshQuotaDashboard;
    SetStatus(Format('Question #%d active status updated.', [FCurrentQuestion.ID]));
  end
  else
    MessageDlg('Update failed: ' + QuestionRepo.LastError, mtError, [mbOK], 0);
end;

procedure TEditorForm.btnResetCyclesClick(Sender: TObject);
var
  Lvl: Integer;
  Msg: string;
begin
  Lvl := cmbFilterLevel.ItemIndex; // 0 = All Levels
  if Lvl > 0 then
    Msg := Format('Reset shuffle-bag anti-repeat cycle for Level %d?', [Lvl])
  else
    Msg := 'Reset shuffle-bag anti-repeat cycles for ALL levels (1-10)?';

  if MessageDlg(Msg, mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;

  if QuestionRepo.ResetLevelCycle(Lvl) then
    SetStatus('Shuffle-bag deck cycles reset successfully.')
  else
    MessageDlg('Reset failed: ' + QuestionRepo.LastError, mtError, [mbOK], 0);
end;

procedure TEditorForm.RefreshStagingList;
var
  I, ValidCnt, DupCnt: Integer;
  Item: TListItem;
  StatusStr: string;
begin
  ValidCnt := 0;
  DupCnt := 0;

  lvStaging.Items.BeginUpdate;
  try
    lvStaging.Items.Clear;
    for I := 0 to High(FStagingItems) do
    begin
      if FStagingItems[I].ValidationError <> '' then
        StatusStr := 'ERR: ' + FStagingItems[I].ValidationError
      else if FStagingItems[I].IsDuplicate then
      begin
        StatusStr := 'DUPLICATE';
        Inc(DupCnt);
      end
      else
      begin
        StatusStr := 'VALID';
        Inc(ValidCnt);
      end;

      Item := lvStaging.Items.Add;
      Item.Caption := IntToStr(I + 1);
      Item.Checked := FStagingItems[I].Selected;
      Item.SubItems.Add(IntToStr(FStagingItems[I].Question.Level));
      Item.SubItems.Add(FStagingItems[I].Question.Category);
      Item.SubItems.Add(AnswerOptionToChar(FStagingItems[I].Question.CorrectOption));
      Item.SubItems.Add(StatusStr);
      Item.SubItems.Add(FStagingItems[I].Question.TransID.QuestionText);
      Item.SubItems.Add(FStagingItems[I].Question.TransEN.QuestionText);
    end;
  finally
    lvStaging.Items.EndUpdate;
  end;

  lblAIProgress.Caption := Format('Staging: %d total (%d valid, %d duplicates). Check rows and click Commit.',
    [Length(FStagingItems), ValidCnt, DupCnt]);
end;

procedure TEditorForm.SyncStagingCheckboxes;
var
  I, Limit: Integer;
begin
  Limit := lvStaging.Items.Count;
  if Limit > Length(FStagingItems) then
    Limit := Length(FStagingItems);

  for I := 0 to Limit - 1 do
    FStagingItems[I].Selected := lvStaging.Items[I].Checked;
end;

procedure TEditorForm.btnGenerateAIClick(Sender: TObject);
var
  Topic, Cat: string;
begin
  if FIsGeneratingAI then
    Exit;

  if not Gemini.IsConfigured then
  begin
    MessageDlg('Gemini API Key is not configured. Please enter your API Key in Settings first.',
      mtWarning, [mbOK], 0);
    Exit;
  end;

  Topic := Trim(edtAITopic.Text);
  if Topic = '' then
  begin
    MessageDlg('Please enter a prompt topic (e.g., Space Exploration, World History).',
      mtWarning, [mbOK], 0);
    if edtAITopic.CanFocus then
      edtAITopic.SetFocus;
    Exit;
  end;

  Cat := Trim(cmbAICategory.Text);
  if Cat = '' then
    Cat := 'General';

  FIsGeneratingAI := True;
  FStagingFromAI := True;
  FLastAITopic := Topic;
  FLastAILevel := spnAILevel.Value;

  btnGenerateAI.Enabled := False;
  btnCommitStaging.Enabled := False;
  lblAIProgress.Caption := Format('Requesting %d bilingual Level %d questions from Gemini AI...',
    [spnAICount.Value, spnAILevel.Value]);
  SetStatus('Gemini AI background request in progress...');

  Gemini.GenerateQuestionsAsync(
    Topic, Cat, spnAILevel.Value, spnAICount.Value, @HandleAIGenerateResult
  );
end;

procedure TEditorForm.HandleAIGenerateResult(const AQuestions: TQuestionArray;
  const AErrorMsg: string);
var
  I: Integer;
  ErrMsg: string;
begin
  FIsGeneratingAI := False;
  btnGenerateAI.Enabled := True;
  btnCommitStaging.Enabled := True;

  if (AErrorMsg <> '') or (Length(AQuestions) = 0) then
  begin
    lblAIProgress.Caption := 'Gemini AI error: ' + AErrorMsg;
    SetStatus('Gemini AI generation failed.');
    MessageDlg('Gemini AI Generation Failed:' + LineEnding + AErrorMsg, mtError, [mbOK], 0);
    Exit;
  end;

  SetLength(FStagingItems, Length(AQuestions));
  for I := 0 to High(AQuestions) do
  begin
    FStagingItems[I] := Default(TStagingQuestionItem);
    FStagingItems[I].Question := AQuestions[I];
    FStagingItems[I].IsDuplicate :=
      QuestionRepo.IsDuplicateQuestion(AQuestions[I].TransID.QuestionText) or
      QuestionRepo.IsDuplicateQuestion(AQuestions[I].TransEN.QuestionText);

    if QuestionRepo.ValidateQuestion(AQuestions[I], ErrMsg) then
    begin
      FStagingItems[I].ValidationError := '';
      FStagingItems[I].Selected := not FStagingItems[I].IsDuplicate;
    end
    else
    begin
      FStagingItems[I].ValidationError := ErrMsg;
      FStagingItems[I].Selected := False;
    end;
  end;

  RefreshStagingList;
  SetStatus(Format('Received %d AI-generated bilingual questions into staging.', [Length(AQuestions)]));
end;

procedure TEditorForm.btnLoadPackJSONClick(Sender: TObject);
begin
  if not dlgOpenPack.Execute then
    Exit;

  FStagingFromAI := False;
  FStagingItems := QuestionRepo.LoadPackFromJSON(dlgOpenPack.FileName);
  if (Length(FStagingItems) = 0) and (QuestionRepo.LastError <> '') then
  begin
    MessageDlg('Failed to load pack: ' + QuestionRepo.LastError, mtError, [mbOK], 0);
    Exit;
  end;

  RefreshStagingList;
  SetStatus(Format('Loaded %d questions from "%s" into staging.',
    [Length(FStagingItems), ExtractFileName(dlgOpenPack.FileName)]));
end;

procedure TEditorForm.btnExportPackJSONClick(Sender: TObject);
var
  ExportedCnt: Integer;
begin
  if not dlgSavePack.Execute then
    Exit;

  ExportedCnt := QuestionRepo.ExportPackToJSON(
    dlgSavePack.FileName,
    'pack-' + FormatDateTime('yyyymmdd-hhnnss', Now),
    'Millionaire Exported Question Bank',
    'Millionaire FPC Editor',
    'Exported bilingual SQLite question bank (.mqpack.json)',
    0
  );

  if ExportedCnt > 0 then
  begin
    SetStatus(Format('Exported %d questions to "%s".',
      [ExportedCnt, ExtractFileName(dlgSavePack.FileName)]));
    MessageDlg(Format('Successfully exported %d questions to:%s%s',
      [ExportedCnt, LineEnding, dlgSavePack.FileName]), mtInformation, [mbOK], 0);
  end
  else
    MessageDlg('Export failed: ' + QuestionRepo.LastError, mtError, [mbOK], 0);
end;

procedure TEditorForm.btnSelectAllStagingClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to lvStaging.Items.Count - 1 do
    lvStaging.Items[I].Checked := True;
  SyncStagingCheckboxes;
end;

procedure TEditorForm.btnSelectValidStagingClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to High(FStagingItems) do
  begin
    FStagingItems[I].Selected :=
      (FStagingItems[I].ValidationError = '') and (not FStagingItems[I].IsDuplicate);
    if I < lvStaging.Items.Count then
      lvStaging.Items[I].Checked := FStagingItems[I].Selected;
  end;
end;

procedure TEditorForm.btnClearStagingClick(Sender: TObject);
begin
  FStagingItems := nil;
  lvStaging.Items.Clear;
  lblAIProgress.Caption := 'Staging cleared.';
  SetStatus('Staging table cleared.');
end;

procedure TEditorForm.btnCommitStagingClick(Sender: TObject);
var
  AAction: TImportConflictAction;
  AddedCount: Integer;
begin
  if Length(FStagingItems) = 0 then
  begin
    MessageDlg('Staging table is empty.', mtInformation, [mbOK], 0);
    Exit;
  end;

  SyncStagingCheckboxes;

  if cmbConflictAction.ItemIndex = 1 then
    AAction := icaOverwrite
  else
    AAction := icaSkip;

  AddedCount := QuestionRepo.ImportStagingQuestions(FStagingItems, AAction);
  if (AddedCount = 0) and (QuestionRepo.LastError <> '') then
  begin
    MessageDlg('Commit failed: ' + QuestionRepo.LastError, mtError, [mbOK], 0);
    Exit;
  end;

  if FStagingFromAI and (AddedCount > 0) then
    QuestionRepo.LogAIGeneration(FLastAITopic, FLastAILevel, AddedCount);

  FStagingItems := nil;
  lvStaging.Items.Clear;
  RefreshCategories;
  LoadQuestionList;
  RefreshQuotaDashboard;

  lblAIProgress.Caption := Format('Committed %d questions to SQLite database.', [AddedCount]);
  SetStatus(Format('Committed %d staging questions to SQLite.', [AddedCount]));
  MessageDlg(Format('Successfully saved %d questions into SQLite database.', [AddedCount]),
    mtInformation, [mbOK], 0);
end;

procedure TEditorForm.RefreshQuotaDashboard;
var
  Quotas: TLevelQuotaArray;
  Lvl, TotalActive, TotalBilingual, ReadyLevels: Integer;
  Item: TListItem;
  StatusText: string;
begin
  Quotas := QuestionRepo.GetLevelQuotas;
  TotalActive := 0;
  TotalBilingual := 0;
  ReadyLevels := 0;

  lvQuota.Items.BeginUpdate;
  try
    lvQuota.Items.Clear;
    for Lvl := MIN_LEVEL to MAX_LEVELS do
    begin
      Inc(TotalActive, Quotas[Lvl].ActiveCount);
      Inc(TotalBilingual, Quotas[Lvl].BilingualCount);

      if Quotas[Lvl].ActiveCount >= QUESTIONS_PER_LEVEL then
      begin
        StatusText := 'READY (Marathon Quota Met)';
        Inc(ReadyLevels);
      end
      else if Quotas[Lvl].ActiveCount > 0 then
        StatusText := Format('NEEDS %d MORE FOR MARATHON', [QUESTIONS_PER_LEVEL - Quotas[Lvl].ActiveCount])
      else
        StatusText := 'CRITICAL: NO ACTIVE QUESTIONS';

      Item := lvQuota.Items.Add;
      Item.Caption := Format('Level %d', [Lvl]);
      Item.SubItems.Add(FormatPrizeAmount(PRIZE_LADDER[Lvl], Loc.CurrencySymbol));
      Item.SubItems.Add(IntToStr(Quotas[Lvl].TotalCount));
      Item.SubItems.Add(IntToStr(Quotas[Lvl].ActiveCount));
      Item.SubItems.Add(IntToStr(Quotas[Lvl].BilingualCount));
      Item.SubItems.Add(IntToStr(QUESTIONS_PER_LEVEL));
      Item.SubItems.Add(StatusText);
    end;
  finally
    lvQuota.Items.EndUpdate;
  end;

  lblQuotaSummary.Caption := Format(
    'Marathon 100 Readiness: %d / %d active questions (%d bilingual) • %d / %d levels at full quota',
    [TotalActive, MARATHON_TOTAL, TotalBilingual, ReadyLevels, MAX_LEVELS]
  );
end;

procedure TEditorForm.btnRefreshQuotaClick(Sender: TObject);
begin
  RefreshQuotaDashboard;
  SetStatus('10x10 Quota Dashboard refreshed.');
end;

procedure TEditorForm.btnResetAllCyclesClick(Sender: TObject);
begin
  if MessageDlg('Reset Shuffle-Bag anti-repeat cycles for all 10 levels?',
    mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;

  if QuestionRepo.ResetLevelCycle(0) then
  begin
    SetStatus('All level shuffle-bag cycles reset to Cycle 1.');
    MessageDlg('All shuffle-bag cycles have been reset.', mtInformation, [mbOK], 0);
  end
  else
    MessageDlg('Reset failed: ' + QuestionRepo.LastError, mtError, [mbOK], 0);
end;

procedure TEditorForm.pcEditorChange(Sender: TObject);
begin
  if pcEditor.ActivePage = tsQuota then
    RefreshQuotaDashboard;
end;

class procedure TEditorForm.Execute(AOwner: TComponent);
var
  Dlg: TEditorForm;
begin
  Dlg := TEditorForm.Create(AOwner);
  try
    Dlg.ShowModal;
  finally
    Dlg.Free;
  end;
end;

end.

