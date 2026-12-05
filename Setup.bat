@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem Velvet - check development prerequisites and fetch dependencies.
rem Installs nothing system-wide. See docs\DEVELOPMENT.md for install guidance.

cd /d "%~dp0"
set "MISSING=0"

echo === Velvet setup ===
echo.

call :check flutter "Flutter SDK (https://docs.flutter.dev/get-started/install/windows)"
call :check dart "Dart (bundled with Flutter)"
call :check adb "Android platform-tools (adb) - add %%ANDROID_HOME%%\platform-tools to PATH"

if defined JAVA_HOME (
  if exist "%JAVA_HOME%\bin\java.exe" (
    echo [ok]      Java: %JAVA_HOME%
  ) else (
    echo [missing] JAVA_HOME is set but "%JAVA_HOME%\bin\java.exe" does not exist
    set "MISSING=1"
  )
) else (
  where java >nul 2>nul
  if errorlevel 1 (
    echo [missing] Java 17 JDK - set JAVA_HOME ^(e.g. Microsoft Build of OpenJDK 17^)
    set "MISSING=1"
  ) else (
    echo [ok]      Java found on PATH
  )
)

if defined ANDROID_HOME (
  if exist "%ANDROID_HOME%\platforms" (
    echo [ok]      Android SDK: %ANDROID_HOME%
  ) else (
    echo [missing] ANDROID_HOME is set but contains no platforms
    set "MISSING=1"
  )
) else (
  echo [missing] ANDROID_HOME is not set ^(Android SDK location^)
  set "MISSING=1"
)

if "%MISSING%"=="1" (
  echo.
  echo Some prerequisites are missing. Install them, open a new terminal and run Setup.bat again.
  exit /b 1
)

echo.
echo --- flutter pub get ---
call flutter pub get
if errorlevel 1 (
  echo [error] flutter pub get failed.
  exit /b 1
)

echo.
echo --- flutter doctor ---
call flutter doctor
echo.
echo Setup complete. Next: Test.bat, Run.bat or Build_APK.bat
exit /b 0

:check
where %1 >nul 2>nul
if errorlevel 1 (
  echo [missing] %~2
  set "MISSING=1"
) else (
  echo [ok]      %1
)
exit /b 0
