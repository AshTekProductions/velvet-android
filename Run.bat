@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem Velvet - run on a connected Android phone or emulator.
rem Usage: Run.bat [device-id] [--release]

cd /d "%~dp0"

where flutter >nul 2>nul || (echo [error] Flutter not found. Run Setup.bat first. & exit /b 1)
where adb >nul 2>nul || (echo [error] adb not found. Run Setup.bat first. & exit /b 1)

set "DEVICE=%~1"
set "MODE=--debug"
if /i "%~1"=="--release" (set "DEVICE=" & set "MODE=--release")
if /i "%~2"=="--release" set "MODE=--release"

if "%DEVICE%"=="" (
  set /a COUNT=0
  for /f "skip=1 tokens=1,2" %%a in ('adb devices') do (
    if "%%b"=="device" (
      set /a COUNT+=1
      set "DEV!COUNT!=%%a"
      echo   !COUNT!. %%a
    )
    if "%%b"=="unauthorized" echo   [unauthorised] %%a - accept the USB debugging prompt on the phone
  )
  if !COUNT! EQU 0 (
    echo [error] No Android device or emulator found.
    echo         Connect a phone with USB debugging enabled, or start an emulator.
    exit /b 1
  )
  if !COUNT! EQU 1 (
    set "DEVICE=!DEV1!"
  ) else (
    set /p "PICK=Choose a device number: "
    for %%n in (!PICK!) do set "DEVICE=!DEV%%n!"
    if "!DEVICE!"=="" (echo [error] Invalid choice. & exit /b 1)
  )
)

echo Launching Velvet on %DEVICE% (%MODE%)...
call flutter run -d "%DEVICE%" %MODE%
if errorlevel 1 (
  echo [error] flutter run failed. See the output above.
  exit /b 1
)
exit /b 0
