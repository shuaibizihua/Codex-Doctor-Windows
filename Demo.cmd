@echo off
setlocal
set "shell=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "shell=%ProgramFiles%\PowerShell\7\pwsh.exe"
"%shell%" -NoProfile -NoLogo -File "%~dp0CodexDoctor.ps1" -Before "%~dp0samples\before.json" -After "%~dp0samples\after.json" -OpenReport
if errorlevel 1 (
  echo.
  echo Unable to run the checks. See README.md for setup and policy guidance.
  pause
  exit /b 1
)
