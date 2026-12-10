@echo off
net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting Administrator for WinHTTP / InstallService...
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "\\Mac\Home\Documents\ChatGPT\MedCore\Windows\Avalonia\Install\ensure-store-download-proxy-safe.ps1"
echo.
echo Log: \\Mac\Home\Documents\ChatGPT\MedCore\Windows\Avalonia\artifacts\store-diagnose-0x803FB017\proxy-safe-apply.txt
pause
