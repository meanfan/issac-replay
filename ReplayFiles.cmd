@echo off
setlocal
set "runner=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "runner=%ProgramFiles%\PowerShell\7\pwsh.exe"
if "%~1"=="" (
  "%runner%" -NoLogo -NoProfile -File "%~dp0ReplayFiles.ps1"
) else (
  "%runner%" -NoLogo -NoProfile -File "%~dp0ReplayFiles.ps1" -ImportPath "%~f1"
)
pause
