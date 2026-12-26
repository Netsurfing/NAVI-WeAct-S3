param([switch]$Init,[switch]$TestOnly)
$ErrorActionPreference='Stop'
$root='D:/skystar-zephyr-vgt6'
$cache='D:/NAVI-S3/flutter-build'
$project="$cache/app"
$flutter="$root/.tmp/navi-flutter-sdk/flutter/bin/flutter.bat"
$env:TEMP="$cache/temp"
$env:TMP=$env:TEMP
$env:PUB_CACHE="$root/.tmp/navi-flutter-pub"
$env:FLUTTER_SUPPRESS_ANALYTICS='true'
New-Item -ItemType Directory -Force $project,$env:TEMP | Out-Null
foreach($item in 'lib','test','windows','pubspec.yaml'){
  Copy-Item -LiteralPath "$PSScriptRoot/$item" -Destination $project -Force -Recurse
}
New-Item -ItemType Directory -Force "$project/testdata" | Out-Null
Copy-Item -LiteralPath "$PSScriptRoot/../firmware/navi-weact-update-1.0.9+10.bin" -Destination "$project/testdata" -Force
function Build-WithStandaloneCMake {
    $vswhere = Join-Path ([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) 'Microsoft Visual Studio\Installer\vswhere.exe'
    $installations = & $vswhere -all -products '*' -property installationPath
    $vcvars = $installations | ForEach-Object { Join-Path $_ 'VC\Auxiliary\Build\vcvars64.bat' } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (!$vcvars) { throw '找不到可用的 MSVC x64 编译环境。' }
    $cmake = (Get-Command cmake.exe).Source
    $ninja = (Get-Command ninja.exe).Source
    $batch = Join-Path $env:TEMP 'load-msvc.cmd'
    @(('@call "' + $vcvars + '" >nul'), '@if errorlevel 1 exit /b 1', '@set') |
        Set-Content -LiteralPath $batch -Encoding ascii
    $variables = & $env:ComSpec /d /c $batch
    if ($LASTEXITCODE) { throw '无法初始化 MSVC 环境。' }
    foreach ($line in $variables) {
        if ($line -match '^(Path|Include|Lib|LibPath|VCToolsInstallDir|WindowsSdkDir|WindowsSDKVersion|VSINSTALLDIR|VCINSTALLDIR)=(.*)$') {
            [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
        }
    }
    $build = Join-Path $cache 'windows-ninja'
    $bundle = Join-Path $cache 'bundle'
    & $cmake -G Ninja -S windows -B $build '-DFLUTTER_TARGET_PLATFORM=windows-x64' '-DCMAKE_BUILD_TYPE=Release' "-DCMAKE_MAKE_PROGRAM=$ninja" "-DCMAKE_INSTALL_PREFIX=$bundle" | Out-Host
    if ($LASTEXITCODE) { throw 'Windows CMake 配置失败。' }
    & $cmake --build $build --target install | Out-Host
    if ($LASTEXITCODE) { throw 'Windows CMake 构建失败。' }
    return $bundle
}


Push-Location $project
try {
 & $flutter pub get --offline
 if ($LASTEXITCODE) {throw 'pub get'}
 if ($Init -or !(Test-Path '.dart_tool/package_config.json') -or !(Test-Path 'windows/flutter/ephemeral/generated_config.cmake')) {
  & $flutter build windows --release --config-only --no-pub
  if ($LASTEXITCODE) {throw 'Flutter config'}
  if ($Init) {exit 0}
 }
 # The cached config is retained for offline rebuilds. Keep its version
 # defines in sync with pubspec.yaml so Runner.rc does not expose stale metadata.
 $version = [regex]::Match((Get-Content -LiteralPath 'pubspec.yaml' -Raw), '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$')
 if (!$version.Success) { throw 'pubspec.yaml 版本格式无效' }
 $configPath = 'windows/flutter/ephemeral/generated_config.cmake'
 $config = Get-Content -LiteralPath $configPath -Raw
 $updated = [regex]::Replace($config, '(?m)^set\(FLUTTER_VERSION "[^"]+" PARENT_SCOPE\)(?=\r?$)', "set(FLUTTER_VERSION `"$($version.Value.Replace('version:', '').Trim())`" PARENT_SCOPE)")
 $updated = [regex]::Replace($updated, '(?m)^set\(FLUTTER_VERSION_MAJOR \d+ PARENT_SCOPE\)(?=\r?$)', "set(FLUTTER_VERSION_MAJOR $($version.Groups[1].Value) PARENT_SCOPE)")
 $updated = [regex]::Replace($updated, '(?m)^set\(FLUTTER_VERSION_MINOR \d+ PARENT_SCOPE\)(?=\r?$)', "set(FLUTTER_VERSION_MINOR $($version.Groups[2].Value) PARENT_SCOPE)")
 $updated = [regex]::Replace($updated, '(?m)^set\(FLUTTER_VERSION_PATCH \d+ PARENT_SCOPE\)(?=\r?$)', "set(FLUTTER_VERSION_PATCH $($version.Groups[3].Value) PARENT_SCOPE)")
 $updated = [regex]::Replace($updated, '(?m)^set\(FLUTTER_VERSION_BUILD \d+ PARENT_SCOPE\)(?=\r?$)', "set(FLUTTER_VERSION_BUILD $($version.Groups[4].Value) PARENT_SCOPE)")
 if ($updated -ne $config) {
  Set-Content -LiteralPath $configPath -Value $updated -NoNewline -Encoding utf8
 }
 & $flutter analyze --no-pub
 if ($LASTEXITCODE) {throw 'analyze'}
 & $flutter test --no-pub
 if ($LASTEXITCODE) {throw 'tests'}
 if (!$TestOnly) {
  $bundle=Build-WithStandaloneCMake
  Copy-Item D:/NAVI-S3/link-dist/S3-Link $bundle -Recurse -Force
 }
} finally {Pop-Location}
