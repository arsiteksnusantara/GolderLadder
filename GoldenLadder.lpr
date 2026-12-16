program GoldenLadder;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  {$IFDEF HASAMIGA}
  athreads,
  {$ENDIF}
  Interfaces, // LCL widgetset interface
  Forms,
  // Core, Data, Services, and UI project units
  uGameTypes,
  uGameEngine,
  uLifelineManager,
  uScoreManager,
  uDatabaseManager,
  uQuestionRepo,
  uHistoryRepo,
  bass,
  uAudioManager,
  uGeminiService,
  uLocalization,
  uSecurity,
  uAnimationEngine,
  uUIElements,
  uGameRenderer,
  uMainForm,
  uSettingsForm,
  uEditorForm, UnitAbout;

{$R *.res}

begin
  // Initialize global PRNG for shuffle-bag selection and lifeline probabilities
  Randomize;

  RequireDerivedFormResource := True;
  Application.Title:='Who Wants to Be a Millionaire - Lazarus FPC Edition';
  Application.Scaled:=True;
  Application.Initialize;

  // Instantiate primary game canvas form and auxiliary management forms
  Application.CreateForm(TMainForm, MainForm);
  Application.CreateForm(TSettingsForm, SettingsForm);
  Application.CreateForm(TEditorForm, EditorForm);
  Application.CreateForm( TFormAbout, FormAbout) ;
  Application.Run;
end.

