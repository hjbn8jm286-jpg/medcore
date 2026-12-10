#requires -version 7.0
# Stage an already verified, self-contained MedCore runtime. No installation or signing.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Website','Store','QA')][string]$Channel,
    [Parameter(Mandatory)][ValidateSet('x64','arm64')][string]$Architecture,
    [Parameter(Mandatory)][string]$PublishDir,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$OfficialBankSha256,
    [Parameter(Mandatory)][string]$OutputDir,
    [ValidatePattern('^\d+\.\d+\.\d+\.0$')][string]$Version='1.0.3.0',
    [string]$PackageName, [string]$Publisher, [string]$PublisherDisplayName,
    [string]$SetupExe, [string]$MakeAppx
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
function Get-PeMachine([string]$Path) {
    $stream=[IO.File]::OpenRead($Path); $reader=New-Object IO.BinaryReader($stream)
    try {
        if ($reader.ReadUInt16() -ne 0x5A4D) { throw "Not a PE image: $Path" }
        $stream.Position=0x3c
        $pe=$reader.ReadUInt32()
        if ($pe -gt $stream.Length-6) { throw "Invalid PE offset: $Path" }
        $stream.Position=$pe
        if ($reader.ReadUInt32() -ne 0x4550) { throw "Invalid PE header: $Path" }
        return $reader.ReadUInt16()
    } finally { $reader.Dispose(); $stream.Dispose() }
}
function Require-Hash([string]$Path,[string]$Sha) {
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ine $Sha) { throw "Unexpected SHA-256: $Path" }
}
function Add-Logo([string]$Source,[string]$Output,[int]$Size) {
    $img=[Drawing.Image]::FromFile($Source)
    $bitmap=New-Object Drawing.Bitmap($Size,$Size)
    $g=[Drawing.Graphics]::FromImage($bitmap)
    try {
      $g.Clear([Drawing.Color]::Transparent)
      $g.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
      $scale=[Math]::Min($Size/$img.Width,$Size/$img.Height)*0.86
      $iw=[int]($img.Width*$scale);$ih=[int]($img.Height*$scale)
      $g.DrawImage($img,[int](($Size-$iw)/2),[int](($Size-$ih)/2),$iw,$ih)
      $bitmap.Save($Output,[Drawing.Imaging.ImageFormat]::Png)
    } finally { $g.Dispose(); $bitmap.Dispose(); $img.Dispose() }
}
function XmlEscape([string]$Text){return [Security.SecurityElement]::Escape($Text)}
$src=(Resolve-Path -LiteralPath $PublishDir).ProviderPath
$exe=Join-Path $src 'MedCore.exe'
$machine=if($Architecture -eq 'arm64'){0xAA64}else{0x8664}
if ((Get-PeMachine $exe) -ne $machine) { throw 'Published app architecture does not match' }
$bank=Join-Path $src 'Assets\OfficialBank'
$pin=Join-Path $bank 'inventory.json'
Require-Hash $pin $OfficialBankSha256
$inv=Get-Content -LiteralPath $pin -Raw | ConvertFrom-Json
if ($inv.schema -cne 'medcore-official-bank-1.0.3' -or $inv.productVersion -cne '1.0.3' -or [int]$inv.build -ne 230) {
    throw 'Inventory is not the shipping Mac MedCore 1.0.3 (230) official bank'
}
if ([int]$inv.packCount -ne 22 -or [int]$inv.questionCount -ne 6696 -or [int]$inv.knowledgeCount -ne 460) {
    throw 'This 1.0.3 entry point expects 22 packs / 6696 questions / 460 knowledge points'
}
if (@($inv.trustedPublisherKeys).Count -ne 4) { throw 'Expected four pinned publisher keys from Mac 1.0.3' }
$assetNames=@(Get-ChildItem -LiteralPath (Join-Path $src 'Assets') -Force | ForEach-Object Name | Sort-Object)
if(($assetNames -join ',') -cne 'medcore.ico,OfficialBank'){ throw 'Prohibited or unexpected application assets' }
$allowed=[System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach($name in @('inventory.json','verified-links.json','EditionContents.json','PublicKnowledgeSourceOrdinals.json')){ [void]$allowed.Add($name) }
foreach($r in @($inv.packs)){
    if($r.packageID -cnotmatch '^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$') {throw "Invalid bank entry: $($r.packageID)"}
    if($r.file -cnotlike 'Merge-*.sqlite' -or $r.manifest -cnotlike 'Merge-*.manifest' -or $r.signature -cnotlike 'Merge-*.sig') {throw "Unexpected official pack names: $($r.file)"}
    Require-Hash (Join-Path $bank $r.file) $r.sha256
    Require-Hash (Join-Path $bank $r.manifest) $r.manifestSha256
    Require-Hash (Join-Path $bank $r.signature) $r.signatureSha256
    [void]$allowed.Add([string]$r.file); [void]$allowed.Add([string]$r.manifest); [void]$allowed.Add([string]$r.signature)
}
foreach($prop in $inv.files.PSObject.Properties){
    $rel=[string]$prop.Name
    $hash=[string]$prop.Value
    $path=Join-Path $bank ($rel -replace '/','\')
    Require-Hash $path $hash
}
Require-Hash (Join-Path $bank 'verified-links.json') $inv.files.'verified-links.json'
Require-Hash (Join-Path $bank 'EditionContents.json') $inv.files.'EditionContents.json'
if (Select-String -LiteralPath (Join-Path $bank 'verified-links.json') -SimpleMatch 'qa-hash-only:' -Quiet) {throw 'QA locator not allowed'}
# Catalog pin covers every OfficialBank file except inventory.json itself.
$catalog=New-Object Security.Cryptography.SHA256Managed
$rels=@(Get-ChildItem -LiteralPath $bank -Recurse -File | ForEach-Object {
    $_.FullName.Substring($bank.TrimEnd('\').Length+1).Replace('\','/')
} | Where-Object { $_ -cne 'inventory.json' } | Sort-Object)
foreach($rel in $rels){
    $fileHash=(Get-FileHash -LiteralPath (Join-Path $bank ($rel -replace '/','\')) -Algorithm SHA256).Hash.ToLowerInvariant()
    $line=[Text.Encoding]::UTF8.GetBytes(($rel+'='+$fileHash+"`n"))
    [void]$catalog.TransformBlock($line,0,$line.Length,$null,0)
}
[void]$catalog.TransformFinalBlock([byte[]]::new(0),0,0)
$pinHash=([BitConverter]::ToString($catalog.Hash).Replace('-','')).ToLowerInvariant()
if($pinHash -cne $inv.catalogPinSha256){ throw "Official bank catalog pin mismatch: $pinHash" }
$all=@(Get-ChildItem -LiteralPath $src -Recurse -Force)
if (@($all | Where-Object {($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
      $_.Name -match '(?i)\.(pfx|pem|key|log)$|^private-v2\.sqlite$|^(anatomy|tcm)\.txt$|^bank\.json$'}).Count) {
    throw 'Reparse point or private/test content not allowed in public payload'
}
if ($Channel -eq 'Store' -and @($all | Where-Object {-not $_.PSIsContainer -and $_.Extension -ieq '.pdb'}).Count) {
    throw 'Remove private debug symbols from the Store payload before packaging'
}

if ($Channel -eq 'QA') {
    if ($PackageName -or $Publisher -or $PublisherDisplayName) {throw 'QA identity is intentionally fixed'}
    $PackageName='MedCore.ReleaseQA'; $Publisher='CN=MedCore Release QA'; $PublisherDisplayName='MedCore QA'
} elseif ($Channel -eq 'Store') {
    if ($PackageName -notmatch '^[a-zA-Z0-9.-]{3,50}$' -or $PackageName -match '(?i)\.releaseqa$' -or
        $Publisher -notmatch '^CN=\S' -or $Publisher -eq 'CN=MedCore Release QA' -or
        [string]::IsNullOrWhiteSpace($PublisherDisplayName)) {
        throw 'Use Name, Publisher and PublisherDisplayName exactly as shown under Partner Center Product identity'
    }
}
if ($Channel -ne 'Website' -and (-not $MakeAppx -or -not (Test-Path -LiteralPath $MakeAppx -PathType Leaf))) {
    throw 'Pass the installed Windows SDK MakeAppx.exe with -MakeAppx'
}
if ($Channel -eq 'Website' -and (-not $SetupExe -or (Get-PeMachine $SetupExe) -ne $machine)) {
    throw 'Pass the matching standalone website setup executable with -SetupExe'
}
$out=(New-Item -ItemType Directory -Path $OutputDir -Force).FullName
$work=Join-Path ([IO.Path]::GetTempPath()) ('medcore-release-stage-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $work
try {
    if ($Channel -eq 'Website') {
        $payload=Join-Path $work 'MedCore'
        Copy-Item -LiteralPath $src -Destination $payload -Recurse
        Copy-Item -LiteralPath $SetupExe -Destination (Join-Path $work 'MedCoreSetup.exe')
        $outFile=Join-Path $out "MedCore-$Version-$Architecture-website-setup.zip"
        if(Test-Path -LiteralPath $outFile){throw 'Refuse to replace existing release'}
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::CreateFromDirectory($work,$outFile)
        $signatures=@{setup=(Get-AuthenticodeSignature -LiteralPath $SetupExe).Status.ToString();
                      app=(Get-AuthenticodeSignature -LiteralPath $exe).Status.ToString()}
    } else {
        $payload=Join-Path $work 'Package'
        Copy-Item -LiteralPath $src -Destination $payload -Recurse
        $logoDir=Join-Path $payload 'Assets\Store'
        $null=New-Item -ItemType Directory -Path $logoDir
        Add-Type -AssemblyName System.Drawing
        $icon=Join-Path $PSScriptRoot 'icon.png'
        foreach($size in @(44,50,150)){Add-Logo $icon (Join-Path $logoDir ("Logo"+$size+".png")) $size}
        $n=XmlEscape $PackageName; $dn=XmlEscape $Publisher; $disp=XmlEscape $PublisherDisplayName
        $title=if($Channel -eq 'QA'){'MedCore QA'}else{'MedCore'}
        # No extra system or registry permissions, no protocol handlers not exercised by MedCore.
        $xml=@"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
 xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
 xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
 IgnorableNamespaces="uap rescap">
 <Identity Name="$n" Publisher="$dn" Version="$Version" ProcessorArchitecture="$Architecture" />
 <Properties><DisplayName>$title</DisplayName><PublisherDisplayName>$disp</PublisherDisplayName><Logo>Assets\Store\Logo50.png</Logo></Properties>
 <Dependencies><TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.22000.0" MaxVersionTested="10.0.26100.0" /></Dependencies>
 <Resources><Resource Language="zh-CN" /><Resource Language="en-US" /></Resources>
 <Applications><Application Id="MedCore" Executable="MedCore.exe" EntryPoint="Windows.FullTrustApplication">
 <uap:VisualElements DisplayName="$title" Description="医学题库与教材学习" BackgroundColor="transparent"
  Square150x150Logo="Assets\Store\Logo150.png" Square44x44Logo="Assets\Store\Logo44.png" />
 </Application></Applications>
 <Capabilities><Capability Name="internetClient" /><rescap:Capability Name="runFullTrust" /></Capabilities>
</Package>
"@
        [IO.File]::WriteAllText((Join-Path $payload 'AppxManifest.xml'),$xml,(New-Object Text.UTF8Encoding($false)))
        $outFile=Join-Path $out "MedCore-$Version-$Architecture-$Channel-unsigned.msix"
        if(Test-Path -LiteralPath $outFile){throw 'Refuse to replace existing release'}
        & $MakeAppx pack /d $payload /p $outFile
        if($LASTEXITCODE -ne 0){throw 'MakeAppx pack failed'}
        $extracted=Join-Path $work 'Extracted'
        & $MakeAppx unpack /p $outFile /d $extracted
        if($LASTEXITCODE -ne 0){throw 'MakeAppx unpack failed'}
        foreach($f in $all | Where-Object {-not $_.PSIsContainer}){
            $rel=$f.FullName.Substring($src.TrimEnd('\').Length+1)
            Require-Hash (Join-Path $extracted $rel) (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
        }
        if(Test-Path -LiteralPath (Join-Path $extracted 'AppxSignature.p7x')){throw 'Unexpected MSIX signature'}
        $signatures=@{package='Unsigned';purpose=if($Channel -eq 'Store'){'PartnerCenterOnly'}else{'InternalQAOnly'}}
    }
    $file=Get-Item $outFile
    @{channel=$Channel;architecture=$Architecture;version=$Version;bytes=$file.Length;
       sha256=(Get-FileHash -LiteralPath $outFile -Algorithm SHA256).Hash.ToLowerInvariant();
       bankSha256=$OfficialBankSha256.ToLowerInvariant();signature=$signatures} |
       ConvertTo-Json -Depth 5 | Set-Content -LiteralPath ($outFile+'.receipt.json') -Encoding UTF8
} finally {
    # Only the uniquely created staging folder is removed.
    if (Test-Path -LiteralPath $work) {Remove-Item -LiteralPath $work -Recurse -Force}
}
