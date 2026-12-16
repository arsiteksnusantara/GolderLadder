unit uSecurity;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  Base64,
  sha1
  {$IFDEF MSWINDOWS}
  , Windows
  {$ENDIF};

// Returns a deterministic fingerprint bound to the local machine
function GetMachineFingerprint: string;

// Encrypts a Gemini API key using machine-bound XOR stream cipher + Base64
function EncryptApiKey(const APlainKey: string): string;

// Decrypts a stored API key; returns empty string if invalid or from another machine
function DecryptApiKey(const AEncryptedKey: string): string;

// Masks an API key for safe display in logs or UI (e.g., AIza****1234)
function MaskApiKey(const APlainKey: string): string;

// Generates an RFC 4122 compliant lowercase UUID v4 string without braces
function GenerateUUIDv4: string;

implementation

const
  APP_CRYPTO_SALT = 'MillionaireFPC_Win32_SecSalt_v1#2026';
  CIPHER_MAGIC    = 'MFPC';

function GetMachineFingerprint: string;
var
  CompName, UserName, ProcId: string;
  {$IFDEF MSWINDOWS}
  DriveRoot: string;
  VolSerial, MaxCompLen, FSFlags: DWORD;
  {$ENDIF}
begin
  CompName := UpperCase(Trim(SysUtils.GetEnvironmentVariable('COMPUTERNAME')));
  UserName := UpperCase(Trim(SysUtils.GetEnvironmentVariable('USERNAME')));
  ProcId   := UpperCase(Trim(SysUtils.GetEnvironmentVariable('PROCESSOR_IDENTIFIER')));

  {$IFDEF MSWINDOWS}
  DriveRoot := Trim(SysUtils.GetEnvironmentVariable('SystemDrive'));
  if DriveRoot = '' then
    DriveRoot := 'C:\'
  else
    DriveRoot := IncludeTrailingPathDelimiter(DriveRoot);

  VolSerial  := 0;
  MaxCompLen := 0;
  FSFlags    := 0;
  // Retrieve system drive volume serial number for Win32 machine binding
  GetVolumeInformationA(
    PAnsiChar(DriveRoot),
    nil, 0,
    @VolSerial,
    @MaxCompLen,
    @FSFlags,
    nil, 0
  );

  Result := CompName + '|' + UserName + '|' + IntToHex(VolSerial, 8) + '|' + ProcId + '|' + APP_CRYPTO_SALT;
  {$ELSE}
  Result := CompName + '|' + UserName + '|' + ProcId + '|' + APP_CRYPTO_SALT;
  {$ENDIF}
end;

function DeriveMachineKey: TSHA1Digest; inline;
begin
  // Hash machine fingerprint into a 20-byte uniform key digest
  Result := SHA1String(GetMachineFingerprint);
end;

function ApplyXorStream(const AInput: string; const AKey: TSHA1Digest): string;
var
  I, Len: Integer;
  KeyByte: Byte;
begin
  Len := Length(AInput);
  SetLength(Result, Len);
  for I := 1 to Len do
  begin
    // Mix digest byte with position-dependent mask to prevent trivial repetition
    KeyByte := AKey[(I - 1) mod SizeOf(TSHA1Digest)] xor Byte((I * 37) and $FF);
    Result[I] := Char(Ord(AInput[I]) xor KeyByte);
  end;
end;

function EncryptApiKey(const APlainKey: string): string;
var
  CleanKey, Payload, EncryptedRaw: string;
  KeyDigest: TSHA1Digest;
begin
  CleanKey := Trim(APlainKey);
  if CleanKey = '' then
  begin
    Result := '';
    Exit;
  end;

  KeyDigest := DeriveMachineKey;
  // Prepend magic header to validate decryption integrity later
  Payload := CIPHER_MAGIC + CleanKey;
  EncryptedRaw := ApplyXorStream(Payload, KeyDigest);
  Result := EncodeStringBase64(EncryptedRaw);
end;

function DecryptApiKey(const AEncryptedKey: string): string;
var
  CleanEnc, DecodedRaw, Payload: string;
  KeyDigest: TSHA1Digest;
begin
  Result := '';
  CleanEnc := Trim(AEncryptedKey);
  if CleanEnc = '' then
    Exit;

  try
    DecodedRaw := DecodeStringBase64(CleanEnc);
  except
    // Return empty string gracefully on malformed Base64 data
    Exit;
  end;

  if Length(DecodedRaw) <= Length(CIPHER_MAGIC) then
    Exit;

  KeyDigest := DeriveMachineKey;
  Payload := ApplyXorStream(DecodedRaw, KeyDigest);

  // Verify magic header to ensure key matches current machine and is uncorrupted
  if Copy(Payload, 1, Length(CIPHER_MAGIC)) = CIPHER_MAGIC then
    Result := Copy(Payload, Length(CIPHER_MAGIC) + 1, MaxInt);
end;

function MaskApiKey(const APlainKey: string): string;
var
  CleanKey: string;
  Len: Integer;
begin
  CleanKey := Trim(APlainKey);
  Len := Length(CleanKey);
  if Len = 0 then
    Result := '(Not Set)'
  else if Len <= 8 then
    Result := StringOfChar('*', Len)
  else
    Result := Copy(CleanKey, 1, 4) + StringOfChar('*', Len - 8) + Copy(CleanKey, Len - 3, 4);
end;

function GenerateUUIDv4: string;
var
  Guid: TGUID;
  RawStr: string;
begin
  if CreateGUID(Guid) <> 0 then
  begin
    // Fallback PRNG fill if OS GUID generation fails
    Guid.D1 := DWord(Random(MaxInt)) xor (DWord(Random(MaxInt)) shl 16);
    Guid.D2 := Word(Random($10000));
    Guid.D3 := Word(Random($10000));
    Guid.D4[0] := Byte(Random(256));
    Guid.D4[1] := Byte(Random(256));
    Guid.D4[2] := Byte(Random(256));
    Guid.D4[3] := Byte(Random(256));
    Guid.D4[4] := Byte(Random(256));
    Guid.D4[5] := Byte(Random(256));
    Guid.D4[6] := Byte(Random(256));
    Guid.D4[7] := Byte(Random(256));
  end;

  // Enforce RFC 4122 Version 4 and Variant 1 bits
  Guid.D3 := (Guid.D3 and $0FFF) or $4000;
  Guid.D4[0] := (Guid.D4[0] and $3F) or $80;

  // Convert to lowercase hyphenated UUID without enclosing braces
  RawStr := GUIDToString(Guid);
  Result := LowerCase(Copy(RawStr, 2, Length(RawStr) - 2));
end;

end.
