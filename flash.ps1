[CmdletBinding(DefaultParameterSetName='Check')]
param(
    [Parameter(Mandatory,ParameterSetName='Install')]
    [ValidatePattern('^COM[1-9][0-9]*$')]
    [string]$Port,
    [Parameter(Mandatory,ParameterSetName='Install')]
    [switch]$FactoryInstall,
    [string]$Esptool = 'D:/NAVI-S3/tools/Scripts/esptool.exe',
    [ValidateSet('115200','460800','921600')]
    [string]$Baud = '460800'
)
$ErrorActionPreference = 'Stop'
$dir = Join-Path $PSScriptRoot firmware
$entry = @(Get-Content -LiteralPath "$dir/SHA256SUMS" | Where-Object { $_ -match '^[0-9a-f]{64}  navi-weact-first-install-[0-9.]+(\+\d+)?\.bin$' })
if ($entry.Count -ne 1) { throw 'Factory image missing from manifest' }
$hash, $name = $entry[0] -split '  '
$file = Get-Item -LiteralPath (Join-Path $dir $name)
if ($file.Length -ne 16777216 -or (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne $hash) {
    throw 'Image size or SHA-256 check failed'
}
Write-Output "Verified 16 MiB image: $name"
if (!$FactoryInstall) {
    Write-Output 'Offline check only. Writing requires -Port COMx -FactoryInstall and overwrites all flash.'
    return
}
if (!(Test-Path -LiteralPath $Esptool) -and !$PSBoundParameters.ContainsKey('Esptool')) {
    $Esptool = (Get-Command esptool -CommandType Application -ErrorAction Stop).Source
}
$env:NO_COLOR = '1'
$probe = & $Esptool --chip esp32s3 --port $Port --after no-reset flash-id
$code = $LASTEXITCODE
$probe | Write-Output
if ($code -ne 0 -or ($probe -join " ") -notmatch 'Detected flash size:\s*16\s*MB\b') {
    throw 'Could not verify ESP32-S3 with 16 MB flash. No write attempted.'
}
Write-Warning "Factory install on $Port will replace all 16 MiB."
& $Esptool --chip esp32s3 --port $Port --baud $Baud --before no-reset --after hard-reset write-flash 0x0 $file.FullName
if ($LASTEXITCODE -ne 0) { throw 'Factory install failed' }
