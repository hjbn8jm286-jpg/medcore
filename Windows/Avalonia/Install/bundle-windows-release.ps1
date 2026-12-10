#requires -version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Store','QA')][string]$Channel,
    [Parameter(Mandatory)][string]$Arm64Package,
    [Parameter(Mandatory)][string]$X64Package,
    [Parameter(Mandatory)][string]$MakeAppx,
    [Parameter(Mandatory)][string]$OutputDir,
    [ValidatePattern('^[1-9][0-9]{0,4}\.[0-9]{1,5}\.[0-9]{1,5}\.0$')][string]$Version='1.0.220.0',
    [string]$PackageName, [string]$Publisher, [string]$PublisherDisplayName
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if ($Channel -eq 'QA') {
    if ($PackageName -or $Publisher -or $PublisherDisplayName) { throw 'QA identity is fixed' }
    $PackageName='MedCore.ReleaseQA'; $Publisher='CN=MedCore Release QA'; $PublisherDisplayName='MedCore QA'
} elseif ($PackageName -notmatch '^[a-zA-Z0-9.-]{3,50}$' -or $PackageName -match '(?i)\.releaseqa$' -or
          $Publisher -notmatch '^CN=\S' -or $Publisher -ieq 'CN=MedCore Release QA' -or
          [string]::IsNullOrWhiteSpace($PublisherDisplayName)) { throw 'Use the exact Partner Center product identity' }
if ($Version.Split('.') | Where-Object { [int]$_ -gt 65535 }) { throw 'Version segment exceeds 65535' }
$sdk=(Resolve-Path -LiteralPath $MakeAppx).ProviderPath
$pins=@{}
function Read-XmlEntry($zip,[string]$name) {
    $entry=$zip.GetEntry($name)
    if ($null -eq $entry -or $entry.Length -gt 1048576) { throw "Invalid manifest: $name" }
    $reader=[IO.StreamReader]::new($entry.Open())
    try { return [xml]$reader.ReadToEnd() } finally { $reader.Dispose() }
}
foreach($pair in @(@{ file=$Arm64Package; arch='arm64' },@{ file=$X64Package; arch='x64' })) {
    $p=(Resolve-Path -LiteralPath $pair.file).ProviderPath
    if ([IO.Path]::GetExtension($p) -ine '.msix') { throw 'Input must be a standalone MSIX' }
    $hash=(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
    $zip=[IO.Compression.ZipFile]::OpenRead($p)
    try {
        $m=Read-XmlEntry $zip 'AppxManifest.xml'
        $i=$m.Package.Identity
        if ($i.Name -cne $PackageName -or $i.Publisher -cne $Publisher -or $i.Version -cne $Version -or
            $i.ProcessorArchitecture -cne $pair.arch -or $m.Package.Properties.PublisherDisplayName -cne $PublisherDisplayName) {
            throw "Unexpected manifest identity/version/architecture: $($pair.arch)"
        }
        if ($null -ne $zip.GetEntry('AppxSignature.p7x') -or @($zip.Entries | Where-Object Name -match '\.pdb$').Count) {
            throw 'Expected an unsigned, symbols-free upload original or QA package'
        }
    } finally { $zip.Dispose() }
    $pins[$pair.arch]=@{path=$p; hash=$hash}
}
$out=(New-Item -ItemType Directory -Path $OutputDir -Force).FullName
$final=Join-Path $out "MedCore-$Version-$Channel-unsigned.msixbundle"
if (Test-Path -LiteralPath $final) { throw 'Refuse to overwrite an existing bundle' }
$work=Join-Path $out ('.bundle-' + [Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path "$work\input"
try {
    foreach($arch in $pins.Keys){
        $stage=Join-Path "$work\input" "MedCore-$arch.msix"
        Copy-Item -LiteralPath $pins[$arch].path -Destination $stage
        if ((Get-FileHash -LiteralPath $stage).Hash -cne $pins[$arch].hash) { throw 'Input changed during copy' }
    }
    $partial=Join-Path $work 'bundle.msixbundle'
    & $sdk bundle /d "$work\input" /p $partial /bv $Version
    if ($LASTEXITCODE -ne 0) { throw 'MakeAppx bundle failed' }
    $bundle=[IO.Compression.ZipFile]::OpenRead($partial)
    try {
        $m=Read-XmlEntry $bundle 'AppxMetadata/AppxBundleManifest.xml'
        $items=@($m.Bundle.Packages.Package)
        if ($items.Count -ne 2 -or (($items.Architecture | Sort-Object) -join ',') -cne 'arm64,x64' -or
            $m.Bundle.Identity.Name -cne $PackageName -or $m.Bundle.Identity.Publisher -cne $Publisher -or
            $m.Bundle.Identity.Version -cne $Version) { throw 'Bundle manifest does not match verified inputs' }
        foreach ($item in $items) {
            $entry=$bundle.GetEntry($item.FileName)
            if ($null -eq $entry) { throw 'Missing bundle member' }
            $stream=$entry.Open()
            try { $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)) } finally { $stream.Dispose() }
            if ($hash -cne $pins[$item.Architecture].hash) { throw 'Bundle changed the input package' }
        }
    } finally { $bundle.Dispose() }
    [IO.File]::Move($partial,$final)
    Get-FileHash -LiteralPath $final -Algorithm SHA256
} finally {
    $resolved=(Resolve-Path -LiteralPath $work).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolved) -ceq $out -and [IO.Path]::GetFileName($resolved) -cmatch '^\.bundle-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
