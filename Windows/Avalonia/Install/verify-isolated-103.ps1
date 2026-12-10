# Native smoke checks for isolated MedCore 1.0.3 (230).
# Does NOT launch Start Menu / Desktop / personal %LOCALAPPDATA%\MedCore installs.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$outCandidates = @(
    'C:\Users\dangzihao\MedCore-Isolated\1.0.3-230-build',
    (Join-Path $PSScriptRoot '..\artifacts\isolated-1.0.3-230')
)
$out = $outCandidates | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'MedCore.exe') } | Select-Object -First 1
if (-not $out) {
    Write-Host 'No isolated build found; running build-isolated-103.ps1 first…'
    & (Join-Path $PSScriptRoot 'build-isolated-103.ps1')
    $out = 'C:\Users\dangzihao\MedCore-Isolated\1.0.3-230-build'
}
if (-not (Test-Path -LiteralPath (Join-Path $out 'MedCore.exe'))) {
    throw "MedCore.exe missing under $out"
}

$data = 'C:\Users\dangzihao\MedCore-Isolated\1.0.3-230-data'
New-Item -ItemType Directory -Force -Path $data | Out-Null

$fails = New-Object System.Collections.Generic.List[string]
function Ok([string]$m) { Write-Host "OK  $m" }
function Bad([string]$m) { $fails.Add($m); Write-Host "FAIL $m" }

# Inventory
$bank = Join-Path $out 'Assets\OfficialBank\inventory.json'
$inv = Get-Content -LiteralPath $bank -Raw | ConvertFrom-Json
if ($inv.productVersion -cne '1.0.3') { Bad "productVersion=$($inv.productVersion)" } else { Ok 'productVersion 1.0.3' }
if ([int]$inv.build -ne 230) { Bad "build=$($inv.build)" } else { Ok 'build 230' }
if ([int]$inv.packCount -ne 22) { Bad "packCount=$($inv.packCount)" } else { Ok 'packCount 22' }
if ([int]$inv.questionCount -ne 6696) { Bad "questionCount=$($inv.questionCount)" } else { Ok 'questionCount 6696' }
if ([int]$inv.knowledgeCount -ne 460) { Bad "knowledgeCount=$($inv.knowledgeCount)" } else { Ok 'knowledgeCount 460' }

$themes = @('Jade','Ink','Seal','Indigo','Ivory','Silver','Silk','Frost','Folio','Meridian','Academy','Shanhai')
$missing = @($themes | Where-Object { -not (Test-Path -LiteralPath (Join-Path $out "Assets\IconThemes\$_.png")) })
if ($missing.Count -gt 0) { Bad ("IconThemes missing: " + ($missing -join ',')) } else { Ok 'IconThemes 12' }

$loc = Join-Path $out 'Assets\interface-localizations.json'
if (-not (Test-Path -LiteralPath $loc)) { Bad 'interface-localizations.json missing' }
else {
    $keys = (Get-Content -LiteralPath $loc -Raw | ConvertFrom-Json).PSObject.Properties.Name
    if ($keys.Count -lt 900) { Bad "localization keys=$($keys.Count)" } else { Ok "localization keys=$($keys.Count)" }
}

$ordinals = Join-Path $out 'Assets\OfficialBank\PublicKnowledgeSourceOrdinals.json'
if (Test-Path -LiteralPath $ordinals) { Ok 'PublicKnowledgeSourceOrdinals.json' } else { Bad 'ordinals missing' }

# Process smoke: start with isolated data dir, wait briefly, confirm process, then stop.
# Do not touch live installs.
$exe = Join-Path $out 'MedCore.exe'
$env:MEDCORE_DATA_DIR = $data
$proc = Start-Process -FilePath $exe -PassThru -WindowStyle Minimized
Start-Sleep -Seconds 8
if ($proc.HasExited) {
    Bad "MedCore exited early code=$($proc.ExitCode)"
} else {
    Ok "MedCore process running pid=$($proc.Id) with MEDCORE_DATA_DIR"
    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    Ok 'MedCore process stopped'
}

# Protocol registration key (may be created after first Apple login; optional)
$proto = 'HKCU:\Software\Classes\medcore'
if (Test-Path -LiteralPath $proto) { Ok 'medcore:// protocol registered' } else { Ok 'medcore:// not yet registered (expected until Apple login)' }

# Forbidden path guard
$forbidden = @(
    'C:\Users\dangzihao\AppData\Local\MedCore\App',
    'C:\Users\dangzihao\Desktop\MedCore',
    (Join-Path $env:LOCALAPPDATA 'MedCore')
)
foreach ($p in $forbidden) {
    if ($out.StartsWith($p, [StringComparison]::OrdinalIgnoreCase) -or $data.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)) {
        Bad "isolated paths collide with live install: $p"
    }
}
Ok 'isolated paths do not collide with live MedCore'

# Write report back to Mac shared folder when available.
$reportCandidates = @(
    '\\Mac\Home\Documents\ChatGPT\MedCore\Windows\Avalonia\artifacts\verify-vm-1.0.3-230.txt',
    (Join-Path $PSScriptRoot '..\artifacts\verify-vm-1.0.3-230.txt'),
    (Join-Path $data 'verify-vm-1.0.3-230.txt')
)
$report = $reportCandidates | Select-Object -First 1
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("MedCore Windows VM verification $(Get-Date -Format o)")
$lines.Add("out=$out")
$lines.Add("data=$data")
$lines.Add('')
if ($fails.Count -eq 0) {
    $lines.Add('VERIFY PASS isolated-1.0.3-230')
    Write-Host ''
    Write-Host 'VERIFY PASS isolated-1.0.3-230'
} else {
    $lines.Add("VERIFY FAIL ($($fails.Count))")
    Write-Host ''
    Write-Host "VERIFY FAIL ($($fails.Count))"
    foreach ($f in $fails) {
        $lines.Add(" - $f")
        Write-Host " - $f"
    }
}
foreach ($path in $reportCandidates) {
    try {
        $dir = Split-Path -Parent $path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
        }
        Set-Content -LiteralPath $path -Value ($lines -join "`n") -Encoding UTF8
        Write-Host "REPORT $path"
        break
    } catch {
        # try next location
    }
}
if ($fails.Count -eq 0) { exit 0 } else { exit 1 }
