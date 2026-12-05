@echo off
setlocal EnableExtensions
rem Velvet - formatting, static analysis, Dart tests and native (Kotlin) unit tests.
rem Returns a non-zero exit code if any check fails.

cd /d "%~dp0"
where flutter >nul 2>nul || (echo [error] Flutter not found. Run Setup.bat first. & exit /b 1)

echo === 1/4 Formatting ===
call dart format --output=none --set-exit-if-changed lib test integration_test
if errorlevel 1 (echo [fail] Code is not formatted. Run: dart format lib test integration_test & exit /b 1)

echo === 2/4 Static analysis ===
call flutter analyze
if errorlevel 1 (echo [fail] Static analysis reported problems. & exit /b 1)

echo === 3/4 Dart tests ===
call flutter test
if errorlevel 1 (echo [fail] Dart tests failed. & exit /b 1)

echo === 4/4 Native unit tests (session core, safety, Lovense protocol, backup crypto) ===
pushd "%~dp0android"
call "%~dp0android\gradlew.bat" :app:testDebugUnitTest --console=plain -q
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" (echo [fail] Native unit tests failed. Report: build\app\reports\tests\testDebugUnitTest\index.html & exit /b 1)

echo.
echo All checks passed.
exit /b 0
