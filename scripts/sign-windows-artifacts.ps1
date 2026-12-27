#requires -version 7.0
# Optional Authenticode signing. Unsigned packaging stays valid when no certificate is configured.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string[]]$Path,
    [string]$CertificateThumbprint = $env:MEDCORE_WINDOWS_CERT_THUMBPRINT,
    [string]$TimestampUrl = $(if ($env:MEDCORE_WINDOWS_TIMESTAMP_URL) { $env:MEDCORE_WINDOWS_TIMESTAMP_URL } else { 'http://timestamp.digicert.com' })
)
$ErrorActionPreference = 'Stop'
if (-not $CertificateThumbprint) {
    Write-Output 'No MEDCORE_WINDOWS_CERT_THUMBPRINT configured; leaving artifacts unsigned.'
    exit 0
}
$signtool = Get-Command signtool.exe -ErrorAction SilentlyContinue
if (-not $signtool) { throw 'signtool.exe is required when a certificate thumbprint is configured' }
foreach ($item in $Path) {
    $resolved = (Resolve-Path -LiteralPath $item).ProviderPath
    & $signtool.Source sign /sha1 $CertificateThumbprint /fd SHA256 /tr $TimestampUrl /td SHA256 $resolved
    if ($LASTEXITCODE -ne 0) { throw "Signing failed: $resolved" }
    & $signtool.Source verify /pa $resolved
    if ($LASTEXITCODE -ne 0) { throw "Signature verification failed: $resolved" }
}
