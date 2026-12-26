[CmdletBinding()]
param(
    [string]$WestRoot = 'D:/skystar-zephyr-vgt6',
    [string]$Work = 'D:/NAVI-S3',
    [string]$Key,
    [string]$Sdk,
    [string]$Python,
    [string]$Hal,
    [switch]$CreateKey
)
$ErrorActionPreference = 'Stop'
$WestRoot = $WestRoot.Replace('\','/')
$Work = $Work.Replace('\','/')
if (!$Key) { $Key = "$Work/keys/navi-weact-p256.pem" }
if (!$Sdk) { $Sdk = "$Work/deps/sdk" }
if (!$Python) { $Python = "$WestRoot/.venv/Scripts/python.exe" }
if (!$Hal -and !(Test-Path "$WestRoot/modules/hal/espressif/zephyr/module.yml")) {
    $Hal = "$Work/deps/hal_espressif-cc81db00233af6020f2fea9fbb0d0098fb3d0d86"
}
$env:PYTHONUTF8 = '1'
$env:ZEPHYR_BASE = "$WestRoot/zephyr"
$env:ZEPHYR_TOOLCHAIN_VARIANT = 'zephyr'
$env:ZEPHYR_SDK_INSTALL_DIR = $Sdk
$env:PATH = "$Work/tools/Scripts;$(Split-Path $Python);$env:PATH"
$env:TEMP = "$Work/tmp"
$env:TMP = $env:TEMP
New-Item -ItemType Directory -Force "$Work/src",$env:TEMP | Out-Null
if (!(Test-Path -LiteralPath $Key)) {
    if (!$CreateKey) { throw 'Signing key not found. Pass -CreateKey only for a new board installation.' }
    New-Item -ItemType Directory -Force (Split-Path $Key) | Out-Null
    & $Python -m imgtool.main keygen -k $Key -t ecdsa-p256
    if ($LASTEXITCODE -or !(Test-Path -LiteralPath $Key)) { throw 'Key generation failed' }
}
$Key = (Resolve-Path -LiteralPath $Key).Path.Replace('\','/')
# Keep the Xtensa build inputs on a short ASCII path.
foreach ($dir in 'apps','modules') {
    Copy-Item -LiteralPath "$PSScriptRoot/$dir" -Destination "$Work/src" -Recurse -Force
}
$cmakeArgs = @("-DPython3_EXECUTABLE=$Python", ('-DSB_CONFIG_BOOT_SIGNATURE_KEY_FILE="' + $Key + '"'))
if (!$Hal) { $cmakeArgs += "-DEXTRA_ZEPHYR_MODULES=" }
if ($Hal) {
    if (!(Test-Path "$Hal/zephyr/module.yml")) { throw "Missing Espressif HAL at $Hal" }
    $cmakeArgs += "-DEXTRA_ZEPHYR_MODULES=$Hal"
}
Push-Location $WestRoot
try {
    & $Python -m west build --sysbuild -b weact_esp32s3_b/esp32s3/procpu -d "$Work/build" "$Work/src/apps/navi-weact" -- @cmakeArgs
    if ($LASTEXITCODE) { throw 'Zephyr build failed' }
} finally {
    Pop-Location
}
$public = "$PSScriptRoot/firmware/navi-weact-public.pem"
& $Python -m imgtool.main getpub -k $Key -e pem -o $public
if ($LASTEXITCODE) { throw 'Unable to export public key' }
$packer = "$Work/tools/Scripts/python.exe"
if (!(Test-Path -LiteralPath $packer)) { $packer = $Python }
& $packer -B "$PSScriptRoot/tools/package_firmware.py" "$Work/build" $Python $public
if ($LASTEXITCODE) { throw 'Image verification or packaging failed' }
