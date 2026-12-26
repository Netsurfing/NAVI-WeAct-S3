param(
    [switch]$TestOnly,
    [string]$Sdk = 'D:/NAVI-S3/deps/android-sdk',
    [string]$Jdk = 'D:/NAVI-S3/deps/jdk-17',
    [string]$Out = 'D:/NAVI-S3/android-dist'
)
$ErrorActionPreference = 'Stop'
$root = 'D:/skystar-zephyr-vgt6'
$cache = 'D:/NAVI-S3/flutter-build/android-app'
$flutter = "$root/.tmp/navi-flutter-sdk/flutter/bin/flutter.bat"
$env:TEMP = "$cache-temp"
$env:TMP = $env:TEMP
$env:PUB_CACHE = "$root/.tmp/navi-flutter-pub"
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:JAVA_HOME = $Jdk
$env:ANDROID_HOME = $Sdk
$env:ANDROID_SDK_ROOT = $Sdk
if (!$env:GRADLE_USER_HOME) {
    $env:GRADLE_USER_HOME = Join-Path $env:USERPROFILE '.gradle'
}
$env:PATH = "$Jdk/bin;$env:PATH"
if (!(Test-Path "$Jdk/bin/java.exe")) { throw "未找到 JDK 17：$Jdk" }
if (!(Test-Path "$Sdk/platforms/android-36")) { throw "未找到 Android SDK API 36：$Sdk" }

New-Item -ItemType Directory -Force $cache, $env:TEMP | Out-Null
foreach ($item in 'lib', 'test', 'android', 'pubspec.yaml', 'pubspec.lock') {
    Copy-Item -LiteralPath "$PSScriptRoot/$item" -Destination $cache -Force -Recurse
}
New-Item -ItemType Directory -Force "$cache/testdata" | Out-Null
Copy-Item -LiteralPath "$PSScriptRoot/../firmware/navi-weact-update-1.0.9+10.bin" -Destination "$cache/testdata" -Force
$properties = @(
    "sdk.dir=$($Sdk.Replace('\', '/'))"
    "flutter.sdk=$($root.Replace('\', '/'))/.tmp/navi-flutter-sdk/flutter"
)
Set-Content -LiteralPath "$cache/android/local.properties" -Value $properties -Encoding ascii

Push-Location $cache
try {
    & $flutter pub get --offline
    if ($LASTEXITCODE) { throw 'pub get' }
    & $flutter analyze --no-pub
    if ($LASTEXITCODE) { throw 'analyze' }
    & $flutter test --no-pub
    if ($LASTEXITCODE) { throw 'tests' }
    if (!$TestOnly) {
        & $flutter build apk --release --target-platform android-arm64 --no-pub
        if ($LASTEXITCODE) { throw 'Android APK 构建失败' }
        $apk = "$cache/build/app/outputs/flutter-apk/app-release.apk"
        if (!(Test-Path -LiteralPath $apk)) { throw 'Flutter 未生成 APK' }
        New-Item -ItemType Directory -Force $Out | Out-Null
        $version = [regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*(\d+\.\d+\.\d+)\+\d+\s*$')
        if (!$version.Success) { throw 'pubspec.yaml 版本格式无效' }
        $dest = "$Out/NAVI-S3-Android-$($version.Groups[1].Value)-arm64.apk"
        Copy-Item -LiteralPath $apk -Destination $dest -Force
        $hash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
        Set-Content -LiteralPath "$dest.sha256" -Value "$hash  $(Split-Path $dest -Leaf)" -Encoding ascii
        Write-Host "APK: $dest"
        Write-Host "SHA-256: $hash"
    }
} finally {
    Pop-Location
}
