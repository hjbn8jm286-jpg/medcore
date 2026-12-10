# Aggressive fix for Store 0x803FB017 under MagicLamp/WinHTTP proxy.
# 1) Preserve current proxy address if any
# 2) Apply Store CDN bypass (or reset if no proxy)
# 3) Restart InstallService
# 4) Write proof log
$ErrorActionPreference='Continue'
$out='\\Mac\Home\Documents\ChatGPT\MedCore\Windows\Avalonia\artifacts\store-diagnose-0x803FB017'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$log=Join-Path $out 'fix-now.txt'
function W($s){ $s | Tee-Object -FilePath $log -Append }
Set-Content $log ("fix-now {0:u}" -f (Get-Date)) -Encoding UTF8

$isAdmin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
W "Elevated=$isAdmin"
if(-not $isAdmin){ W 'ERROR: need Administrator'; exit 1 }

W '=== before ==='
netsh winhttp show proxy 2>&1 | ForEach-Object { W $_ }
$ie=Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
W ("IE ProxyEnable={0} Server={1}" -f $ie.ProxyEnable,$ie.ProxyServer)
W ("IE Override={0}" -f $ie.ProxyOverride)

$bypassCore='<local>;localhost;127.*;10.*;192.168.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;*.delivery.mp.microsoft.com;dl.delivery.mp.microsoft.com;tlu.dl.delivery.mp.microsoft.com;*.dl.delivery.mp.microsoft.com;storeedgefd.dsx.mp.microsoft.com;displaycatalog.mp.microsoft.com;*.mp.microsoft.com;*.windowsupdate.com;download.windowsupdate.com;*.download.windowsupdate.com;software.download.prss.microsoft.com;*.download.prss.microsoft.com;*.do.dsp.mp.microsoft.com;*.microsoft.com'

# Merge existing override
$merged=$bypassCore
if($ie.ProxyOverride){
  $parts=@($merged -split ';' | ?{$_}) + @($ie.ProxyOverride -split ';' | ?{$_})
  $merged=(($parts | Select-Object -Unique) -join ';')
}

if([int]$ie.ProxyEnable -eq 1 -and $ie.ProxyServer){
  W "Keeping user proxy $($ie.ProxyServer) with Store CDN bypass"
  New-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyOverride -Value $merged -PropertyType String -Force | Out-Null
  netsh winhttp set proxy proxy-server="$($ie.ProxyServer)" bypass-list="$merged" 2>&1 | ForEach-Object { W $_ }
} else {
  W 'No IE proxy — reset WinHTTP to direct'
  netsh winhttp reset proxy 2>&1 | ForEach-Object { W $_ }
}

# Also force a known-good path: if still broken, second step below can reset entirely.
W '=== after set ==='
netsh winhttp show proxy 2>&1 | ForEach-Object { W $_ }

try { Restart-Service InstallService -Force -ErrorAction Stop; W 'InstallService restarted' }
catch {
  net stop InstallService 2>&1 | ForEach-Object { W $_ }
  Start-Sleep 1
  net start InstallService 2>&1 | ForEach-Object { W $_ }
}

# Verify delivery CDN via WinHTTP COM
W '=== verify ==='
foreach($url in @('https://www.microsoft.com','https://displaycatalog.mp.microsoft.com','https://dl.delivery.mp.microsoft.com/','https://getmedcore.com/')){
  try{
    $r=New-Object -ComObject WinHttp.WinHttpRequest.5.1
    $r.SetTimeouts(8000,8000,20000,20000)
    $r.Open('GET',$url,$false); $r.Send()
    W ("OK {0} -> {1}" -f $url,[int]$r.Status)
  } catch {
    W ("FAIL {0} -> {1}" -f $url,$_.Exception.Message)
  }
}

# If delivery still fails while proxy on, fall back to full WinHTTP reset (proxy can stay for browsers via IE settings)
$deliveryFail = Select-String -Path $log -Pattern 'FAIL https://dl.delivery' -Quiet
if($deliveryFail){
  W 'Delivery still failing — resetting WinHTTP to DIRECT (IE user proxy untouched for browsers)'
  netsh winhttp reset proxy 2>&1 | ForEach-Object { W $_ }
  try { Restart-Service InstallService -Force } catch { net stop InstallService; net start InstallService }
  try{
    $r=New-Object -ComObject WinHttp.WinHttpRequest.5.1
    $r.SetTimeouts(8000,8000,20000,20000)
    $r.Open('GET','https://dl.delivery.mp.microsoft.com/',$false); $r.Send()
    W ("AFTER-RESET delivery -> {0}" -f [int]$r.Status)
  } catch { W ("AFTER-RESET delivery FAIL -> {0}" -f $_.Exception.Message) }
}

W 'DONE — retry Microsoft Store install'
