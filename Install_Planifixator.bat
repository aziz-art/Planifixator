@echo off
title Planifixator Setup
set "SRC=%~dp0Planifixator_files"
if not exist "%SRC%\Install_Planifixator.ps1" (
  echo Please extract the whole ZIP first, then run this file again.
  echo Extrayez d'abord tout le ZIP, puis relancez ce fichier.
  echo.
  pause
  exit /b 1
)
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "KEY=HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\Planifixator"
echo Installing Planifixator... / Installation de Planifixator...
echo Answer the questions in the dialog boxes. / Repondez aux questions dans les fenetres.
start "" /wait "%SystemRoot%\System32\conhost.exe" --headless "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%SRC%\Install_Planifixator.ps1"
for /l %%i in (1,1,10) do (
  reg query "%KEY%" >nul 2>&1 && goto done
  ping -n 2 127.0.0.1 >nul
)
echo The hidden installer did not finish. Trying again in this window...
"%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%SRC%\Install_Planifixator.ps1"
pause
:done
exit /b 0
