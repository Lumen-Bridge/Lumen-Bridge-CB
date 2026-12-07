@echo off
setlocal
rem Builds build\windows\x64\runner\Release\lm_chat.exe and the Inno Setup
rem installer dist\lm-chat-setup-<version>.exe.
rem Requires Flutter, Visual Studio C++ workload, Windows 10/11 SDK and
rem Inno Setup 6.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\build_windows_installer.ps1"
if errorlevel 1 (
  echo.
  echo Build failed.
  pause
  exit /b 1
)
echo.
echo Done. See dist\lm-chat-setup-*.exe
pause
