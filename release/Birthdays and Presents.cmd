@echo off
rem Birthdays and Presents - double-click to start it.
rem Each time, this makes (or refreshes) the Birthdays and Presents shortcut in this folder and in the Start menu,
rem then starts Birthdays and Presents from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Birthdays and Presents without a console window.
rem The execution-policy bypass applies to Birthdays and Presents's own run only; no Windows settings are changed.
rem If Birthdays and Presents doesn't open, run   "Birthdays and Presents.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Birthdays-And-Presents.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-BirthdaysAndPresentsShortcut.ps1" -Launch
if errorlevel 1 pause
