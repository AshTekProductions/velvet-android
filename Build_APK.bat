@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem Velvet - build a signed release APK and prepare GitHub release files in .\Releases
rem Signing credentials are read from %VELVET_SIGNING_PROPERTIES% or
rem %USERPROFILE%\.velvet-signing\key.properties (never from this folder).
rem Usage: Build_APK.bat [--skip-tests]

cd /d "%~dp0"
where flutter >nul 2>nul || (echo [error] Flutter not found. Run Setup.bat first. & exit /b 1)
if not defined ANDROID_HOME (echo [error] ANDROID_HOME is not set. & exit /b 1)

set "SIGNING=%VELVET_SIGNING_PROPERTIES%"
if "%SIGNING%"=="" set "SIGNING=%USERPROFILE%\.velvet-signing\key.properties"
if not exist "%SIGNING%" (
  echo [error] Release signing is not configured: "%SIGNING%" not found.
  echo         See docs\RELEASE_SIGNING.md. An unsigned or debug-signed APK is never produced as a release.
  exit /b 1
)

rem Version from pubspec.yaml, e.g. "version: 1.0.0+1"
set "VERSION="
for /f "tokens=2 delims=: " %%v in ('findstr /b /c:"version:" pubspec.yaml') do set "VERSION=%%v"
for /f "tokens=1 delims=+" %%v in ("%VERSION%") do set "VERSION_NAME=%%v"
if "%VERSION_NAME%"=="" (echo [error] Could not read version from pubspec.yaml & exit /b 1)

if /i not "%~1"=="--skip-tests" (
  call "%~dp0Test.bat"
  if errorlevel 1 (echo [error] Quality checks failed; release not built. & exit /b 1)
)

echo === Building release %VERSION% ===
call flutter build apk --release
if errorlevel 1 (echo [error] Release build failed. & exit /b 1)

set "APK=build\app\outputs\flutter-apk\app-release.apk"
if not exist "%APK%" (echo [error] Build output missing: %APK% & exit /b 1)

rem Locate the newest build-tools for apksigner/aapt2.
set "BT="
for /f "delims=" %%d in ('dir /b /ad /o-n "%ANDROID_HOME%\build-tools" 2^>nul') do if not defined BT set "BT=%ANDROID_HOME%\build-tools\%%d"
if not defined BT (echo [error] Android build-tools not found. & exit /b 1)

rem ---- Trust anchors (public values, from android\gradle.properties) ----
set "TRUSTED_CERT="
for /f "tokens=2 delims==" %%c in ('findstr /b /c:"velvet.signing.certSha256=" android\gradle.properties') do set "TRUSTED_CERT=%%c"
if "%TRUSTED_CERT%"=="" (echo [error] velvet.signing.certSha256 missing from android\gradle.properties & exit /b 1)

echo === Verifying signature ===
call "%BT%\apksigner.bat" verify --print-certs "%APK%" > "%TEMP%\velvet_sig.txt" 2>&1
if errorlevel 1 (type "%TEMP%\velvet_sig.txt" & echo [error] APK signature verification failed. & exit /b 1)
findstr /c:"CN=Android Debug" "%TEMP%\velvet_sig.txt" >nul && (echo [error] APK is debug-signed; refusing to publish it as a release. & exit /b 1)
set "CERT="
for /f "tokens=2 delims=:" %%c in ('findstr /c:"Signer #1 certificate SHA-256 digest" "%TEMP%\velvet_sig.txt"') do set "CERT=%%c"
set "CERT=%CERT: =%"
if /i not "%CERT%"=="%TRUSTED_CERT%" (
  echo [error] APK signing certificate %CERT% is not Velvet's release certificate %TRUSTED_CERT%.
  exit /b 1
)
findstr /c:"Signer #2" "%TEMP%\velvet_sig.txt" >nul && (echo [error] Unexpected second signer. & exit /b 1)
echo Signed with Velvet's release certificate: %CERT%

echo === Checking permissions (explicit allowlist) ===
"%BT%\aapt2.exe" dump permissions "%APK%" > "%TEMP%\velvet_perms.txt"
type "%TEMP%\velvet_perms.txt"
set "PERM_FAIL="
for /f "tokens=2 delims='" %%p in ('findstr /c:"uses-permission: name=" "%TEMP%\velvet_perms.txt"') do (
  findstr /x /c:"%%p" tools\release\allowed-permissions.txt >nul || (echo [error] Unexpected permission: %%p & set "PERM_FAIL=1")
)
if defined PERM_FAIL (echo [error] The APK requests a permission that is not on tools\release\allowed-permissions.txt. & exit /b 1)
rem INTERNET is allowed only for the user-initiated updater, which is offline by default.
findstr /c:"ACCESS_NETWORK_STATE" "%TEMP%\velvet_perms.txt" >nul && (echo [error] ACCESS_NETWORK_STATE must not be requested. & exit /b 1)

echo === Checking update endpoints (no staging override in releases) ===
set "BCFG=build\app\generated\source\buildConfig\release\app\velvet\BuildConfig.java"
if not exist "%BCFG%" set "BCFG=android\app\build\generated\source\buildConfig\release\app\velvet\BuildConfig.java"
if not exist "%BCFG%" (echo [error] Release BuildConfig not found. & exit /b 1)
findstr /c:"UPDATE_API_BASE_OVERRIDE = \"\";" "%BCFG%" >nul || (echo [error] Release build has an update endpoint override. & exit /b 1)
findstr /c:"UPDATE_HOSTS_OVERRIDE = \"\";" "%BCFG%" >nul || (echo [error] Release build has an update host override. & exit /b 1)
set "UPDATE_REPO="
for /f "tokens=2 delims==" %%r in ('findstr /b /c:"velvet.updates.repository=" android\gradle.properties') do set "UPDATE_REPO=%%r"
if "%UPDATE_REPO%"=="" (echo [warn] velvet.updates.repository is empty: this build will say updates are not set up.) else (echo Update source: github.com/%UPDATE_REPO%)

rem ---- versionCode must increase over every previously prepared release ----
for /f "tokens=2 delims=+" %%v in ("%VERSION%") do set "VERSION_CODE=%%v"
set "PREV_CODE=0"
for /f %%p in ('powershell -NoProfile -Command "$m = Get-ChildItem Releases -Recurse -Filter velvet-release.json -ErrorAction SilentlyContinue | ForEach-Object { (Get-Content $_.FullName -Raw | ConvertFrom-Json).versionCode } | Where-Object { $_ -ne $null } | Measure-Object -Maximum; [int]$m.Maximum"') do set "PREV_CODE=%%p"
set "REL=Releases\v%VERSION_NAME%"
if exist "%REL%\velvet-release.json" (
  for /f %%p in ('powershell -NoProfile -Command "(Get-Content '%REL%\velvet-release.json' -Raw | ConvertFrom-Json).versionCode"') do if "%%p"=="%VERSION_CODE%" set "PREV_CODE=0"
)
if %VERSION_CODE% LEQ %PREV_CODE% (echo [error] versionCode %VERSION_CODE% must be higher than the last release's %PREV_CODE%. Increase +N in pubspec.yaml. & exit /b 1)

rem ---- Release files ----
set "NOTES=release-notes\%VERSION_NAME%.txt"
if not exist "%NOTES%" (echo [error] Missing %NOTES%: release notes are part of the signed manifest. & exit /b 1)
set "MKEY=%VELVET_MANIFEST_KEY_PROPERTIES%"
if "%MKEY%"=="" set "MKEY=%USERPROFILE%\.velvet-signing\update-manifest.properties"
if not exist "%MKEY%" (echo [error] Manifest signing key not configured: "%MKEY%". See docs\UPDATES.md. & exit /b 1)
set "JAVA=java"
if defined JAVA_HOME set "JAVA=%JAVA_HOME%\bin\java.exe"

if not exist "%REL%" mkdir "%REL%"
set "APK_NAME=Velvet_v%VERSION_NAME%.apk"
copy /y "%APK%" "%REL%\%APK_NAME%" >nul || (echo [error] Could not copy the APK. & exit /b 1)
copy /y "%APK%" "Releases\%APK_NAME%" >nul || (echo [error] Could not copy the APK. & exit /b 1)

echo === Generating and signing the release manifest ===
"%JAVA%" tools\release\ReleaseTool.java manifest "%REL%\%APK_NAME%" %VERSION_NAME% %VERSION_CODE% 30 %CERT% "%NOTES%" "%REL%\velvet-release.json" || (echo [error] Manifest generation failed. & exit /b 1)
"%JAVA%" tools\release\ReleaseTool.java sign "%REL%\velvet-release.json" "%MKEY%" "%REL%\velvet-release.json.sig" || (echo [error] Manifest signing failed. & exit /b 1)
"%JAVA%" tools\release\ReleaseTool.java verify "%REL%\velvet-release.json" "%REL%\velvet-release.json.sig" android\update-manifest-public-key.txt || (echo [error] Signed manifest does not verify with the key embedded in Velvet. & exit /b 1)

for /f %%h in ('call "%JAVA%" tools\release\ReleaseTool.java sha256 "%REL%\%APK_NAME%"') do set "HASH=%%h"
> "%REL%\SHA256SUMS.txt" echo %HASH%  %APK_NAME%
copy /y "%NOTES%" "%REL%\RELEASE_NOTES.txt" >nul

echo.
echo Signed release APK : %CD%\Releases\%APK_NAME%
echo SHA-256            : %HASH%
echo GitHub release files (upload all of these as assets of tag v%VERSION_NAME%):
dir /b "%REL%"
echo Nothing has been published. See docs\UPDATES.md for publishing.
exit /b 0