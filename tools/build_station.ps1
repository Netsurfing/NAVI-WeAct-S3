param([string]$Out='D:/NAVI-S3', [string]$Python='D:/skystar-zephyr-vgt6/.venv/Scripts/python.exe')
$ErrorActionPreference='Stop'
$env:PYTHONPATH="$Out/station-deps"
$env:PYTHONUTF8='1'
$env:PYINSTALLER_CONFIG_DIR="$Out/station-cache"
$ImgRoot=& $Python -c "import imgtool,pathlib; print(pathlib.Path(imgtool.__file__).parents[1])"
& $Python -B -m PyInstaller --paths "$ImgRoot" --noconfirm --onefile --windowed --name NAVI-S3-Service --workpath "$Out/station-build" --distpath "$Out/dist" --specpath "$Out" --copy-metadata smpclient --copy-metadata smp --copy-metadata imgtool --add-data "$PSScriptRoot/../firmware/navi-weact-public.pem;firmware" "$PSScriptRoot/station.py"
if ($LASTEXITCODE) { throw "Service build failed" }
