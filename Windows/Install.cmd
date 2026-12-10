@echo off
setlocal
set "dest=%LOCALAPPDATA%\MedCore\Offline"
if not exist "%dest%" mkdir "%dest%"
for %%f in (MedCore.html app.js style.css icon.png) do (
  copy /y "%~dp0%%f" "%dest%\%%f" >nul || goto fail
)
powershell -NoProfile -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'MedCore.lnk')); $s.TargetPath=(Join-Path $env:LOCALAPPDATA 'MedCore\Offline\MedCore.html'); $s.Save()" || goto fail
start "" "%dest%\MedCore.html"
exit /b 0
:fail
echo MedCore installation failed.
pause
exit /b 1
