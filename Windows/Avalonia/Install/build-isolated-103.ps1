# Isolated MedCore 1.0.3 (230) publish. Does not touch installed MedCore folders or personal bank.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$dn = 'C:\Users\dangzihao\AppData\Local\Microsoft\dotnet\dotnet.exe'
if (-not (Test-Path -LiteralPath $dn)) { throw "Missing recorded .NET 10.0.404 host: $dn" }
$ver = & $dn --version
if ($ver -notmatch '^10\.0\.404') { throw "Expected SDK/runtime host 10.0.404, got $ver" }

$candidates = @(
    'C:\Users\dangzihao\Documents\ChatGPT\MedCore\Windows\Avalonia',
    '\\Mac\Home\Documents\ChatGPT\MedCore\Windows\Avalonia',
    'Z:\Documents\ChatGPT\MedCore\Windows\Avalonia',
    'Y:\Documents\ChatGPT\MedCore\Windows\Avalonia'
)
$root = $candidates | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'MedCore.App\MedCore.App.csproj') } | Select-Object -First 1
if (-not $root) { throw 'Avalonia project root not found via shared folders' }

$out = 'C:\Users\dangzihao\MedCore-Isolated\1.0.3-230-build'
$data = 'C:\Users\dangzihao\MedCore-Isolated\1.0.3-230-data'
New-Item -ItemType Directory -Force -Path $out | Out-Null
New-Item -ItemType Directory -Force -Path $data | Out-Null

$forbidden = @(
    'C:\Users\dangzihao\AppData\Local\MedCore\App',
    'C:\Users\dangzihao\Desktop\MedCore',
    (Join-Path $env:LOCALAPPDATA 'MedCore')
)
foreach ($p in $forbidden) {
    if ($out.StartsWith($p, [StringComparison]::OrdinalIgnoreCase) -or $data.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to write into live MedCore path: $p"
    }
}

$env:MEDCORE_DATA_DIR = $data
$proj = Join-Path $root 'MedCore.App\MedCore.App.csproj'
Write-Host "dotnet: $dn ($ver)"
Write-Host "project: $proj"
Write-Host "output: $out"
Write-Host "MEDCORE_DATA_DIR: $data"

Push-Location (Join-Path $root 'MedCore.App')
try {
    & $dn publish $proj -c Release -r win-arm64 --self-contained true -o $out
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed: $LASTEXITCODE" }
} finally {
    Pop-Location
}

$bank = Join-Path $out 'Assets\OfficialBank\inventory.json'
$inv = Get-Content -LiteralPath $bank -Raw | ConvertFrom-Json
if ($inv.productVersion -cne '1.0.3' -or [int]$inv.build -ne 230 -or [int]$inv.packCount -ne 22 -or [int]$inv.questionCount -ne 6696) {
    throw 'Published OfficialBank inventory is not 1.0.3 / 22 packs / 6696 questions'
}
Write-Host "OK isolated publish: packs=$($inv.packCount) questions=$($inv.questionCount) knowledge=$($inv.knowledgeCount)"
Write-Host "EXE: $(Join-Path $out 'MedCore.exe')"
