<#
  MedCore MSIX 打包脚本
  用法: .\package-msix.ps1 -Runtime win-arm64 -Version 1.0.0.0 -Publisher "CN=MedCore"

  说明:
    - 不依赖 Visual Studio 的 AppxPackage MSBuild 任务，直接调用 Windows SDK 的 makeappx
    - 自包含发布，目标机无需安装 .NET
    - 上架 Microsoft Store 时由微软重新签名；旁加载需自签名证书
#>
param(
  [Parameter(Mandatory = $true)][ValidateSet('win-arm64', 'win-x64')][string]$Runtime,
  [string]$Version = '1.0.0.0',
  [string]$Publisher = 'CN=MedCore',
  [string]$OutDir = "$env:USERPROFILE\medcore-msix"
)

$ErrorActionPreference = 'Stop'
$arch = if ($Runtime -eq 'win-arm64') { 'arm64' } else { 'x64' }
$projectDir = Resolve-Path "$PSScriptRoot\.."
$stage = Join-Path $env:TEMP "medcore-msix-$arch"
$publish = Join-Path $env:TEMP "medcore-publish-$arch"

# 定位 Windows SDK 打包工具（优先 NuGet 的 BuildTools）
$makeappx = Get-ChildItem "$env:USERPROFILE\.nuget\packages\microsoft.windows.sdk.buildtools" `
  -Recurse -Filter makeappx.exe -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -match '\\x64\\' } | Select-Object -First 1 -ExpandProperty FullName
if (-not $makeappx) {
  $sdkRoot = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Directory -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending | Select-Object -First 1
  if ($sdkRoot) { $makeappx = Get-ChildItem $sdkRoot.FullName -Recurse -Filter makeappx.exe -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\x64\\' } | Select-Object -First 1 -ExpandProperty FullName }
}
if (-not $makeappx) { throw '找不到 makeappx.exe，请安装 Windows SDK 或确认 Microsoft.Windows.SDK.BuildTools 已还原。' }

Write-Host "[1/4] 发布 $Runtime（自包含）"
Remove-Item $publish, $stage -Recurse -Force -ErrorAction SilentlyContinue
# 优先使用用户目录下的 .NET 10 SDK：PATH 上可能是较旧的 SDK，会因 TFM 不匹配失败
$dotnet = Join-Path $env:LOCALAPPDATA 'Microsoft\dotnet\dotnet.exe'
if (-not (Test-Path $dotnet)) { $dotnet = (Get-Command dotnet).Source }
Write-Host "      使用 dotnet: $dotnet ($(& $dotnet --version))"
& $dotnet publish "$projectDir\MedCore.App\MedCore.App.csproj" -c Release -r $Runtime --self-contained true -o $publish | Select-Object -Last 3
if ($LASTEXITCODE -ne 0) { throw "dotnet publish 失败" }

Write-Host "[2/4] 暂存 MSIX 目录"
Copy-Item $publish $stage -Recurse
New-Item -ItemType Directory -Force (Join-Path $stage 'Assets') | Out-Null
$icon = Join-Path $stage 'Assets\icon.png'
if (-not (Test-Path $icon)) { Copy-Item (Join-Path $PSScriptRoot 'icon.png') $icon -Force }

Write-Host "[3/4] 生成 AppxManifest.xml"
$manifest = @"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
         xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
         xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
         IgnorableNamespaces="uap rescap">
  <Identity Name="MedCore.MedCore" Publisher="$Publisher" Version="$Version" ProcessorArchitecture="$arch" />
  <Properties>
    <DisplayName>MedCore</DisplayName>
    <PublisherDisplayName>MedCore</PublisherDisplayName>
    <Logo>Assets\icon.png</Logo>
  </Properties>
  <Dependencies>
    <TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.19041.0" MaxVersionTested="10.0.26100.0" />
  </Dependencies>
  <Resources>
    <Resource Language="zh-CN" />
    <Resource Language="en-US" />
  </Resources>
  <Applications>
    <Application Id="MedCore" Executable="MedCore.App.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="MedCore" Description="医学题库与教材学习" BackgroundColor="transparent"
                          Square150x150Logo="Assets\icon.png" Square44x44Logo="Assets\icon.png">
        <uap:DefaultTile Wide310x150Logo="Assets\icon.png" />
      </uap:VisualElements>
    </Application>
  </Applications>
  <Capabilities>
    <rescap:Capability Name="runFullTrust" />
    <Capability Name="internetClient" />
  </Capabilities>
</Package>
"@
Set-Content -Path (Join-Path $stage 'AppxManifest.xml') -Value $manifest -Encoding UTF8

Write-Host "[4/4] 打包"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$out = Join-Path $OutDir "MedCore-$Version-$arch.msix"
& $makeappx pack /d $stage /p $out /o | Out-Null
if ($LASTEXITCODE -ne 0) { throw "makeappx 打包失败" }

$item = Get-Item $out
$hash = (Get-FileHash $out -Algorithm SHA256).Hash.ToLower()
Write-Host ""
Write-Host "完成: $($item.FullName)"
Write-Host "大小: $([math]::Round($item.Length/1MB,2)) MB"
Write-Host "SHA-256: $hash"
