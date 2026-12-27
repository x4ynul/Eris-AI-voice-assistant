# Installs Eris for Windows, or updates it:
#   irm https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/windows/install.ps1 | iex
# Everything goes in %LOCALAPPDATA%\Eris. No administrator rights are needed.

function Install-Eris($Checkout) {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue' # the progress bar makes downloads many times slower
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $repo = 'x4ynul/Eris-AI-voice-assistant'
    $data = Join-Path $env:LOCALAPPDATA 'Eris'
    $app = Join-Path $data 'app'
    $python = Join-Path $data 'venv\Scripts\python.exe'
    $models = 'https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0'

    function Say($text) { Write-Host $text -ForegroundColor Cyan }
    # Run a program and stop if it fails. PowerShell 5 would also stop on harmless messages, hence Continue.
    function Run($program) {
        $ErrorActionPreference = 'Continue'
        & $program @args
        if ($LASTEXITCODE -ne 0) { throw "$(Split-Path $program -Leaf) failed. Run the installer again." }
    }
    function Fetch($name, $hash) {
        $file = Join-Path $data "voice\$name"
        if (Test-Path $file) { return }
        Invoke-WebRequest "$models/$name" -OutFile "$file.part" -UseBasicParsing
        if ((Get-FileHash "$file.part" -Algorithm SHA256).Hash -ne $hash) { throw "$name did not download correctly. Run the installer again." }
        Move-Item "$file.part" $file
    }

    if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -and $env:PROCESSOR_ARCHITEW6432 -ne 'AMD64') { throw 'Eris needs 64-bit Windows on an Intel or AMD processor.' }
    if ([Environment]::OSVersion.Version.Build -lt 17763) { throw 'Eris needs Windows 10 version 1809 or later.' }
    New-Item -ItemType Directory -Force $data, "$data\voice" | Out-Null

    # Piped from irm there is no checkout beside this script, so get one.
    $source = if ($Checkout) { Split-Path $Checkout } else { '' }
    if (-not $source -or -not (Test-Path "$source\windows\eris.py")) {
        Say 'Downloading Eris'
        $download = Join-Path ([IO.Path]::GetTempPath()) "eris-$([guid]::NewGuid())"
        New-Item -ItemType Directory $download | Out-Null
        # The latest release, or the newest code if there is none.
        $ref = try { "tags/$((Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -UseBasicParsing).tag_name)" } catch { if ($_.Exception.Response.StatusCode -ne 404) { throw }; 'heads/main' }
        Invoke-WebRequest "https://github.com/$repo/archive/refs/$ref.zip" -OutFile "$download\eris.zip" -UseBasicParsing
        Expand-Archive "$download\eris.zip" $download
        $source = (Get-ChildItem $download -Directory | Select-Object -First 1).FullName
    }

    # A running copy locks its files.
    Get-CimInstance Win32_Process -Filter "Name like 'python%'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.Contains($data) } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    Say 'Setting up Python'
    $uv = (Get-Command uv.exe -ErrorAction SilentlyContinue).Source
    if (-not $uv) {
        $uv = Join-Path $data 'bin\uv.exe'
        if (-not (Test-Path $uv)) {
            $env:UV_UNMANAGED_INSTALL = Join-Path $data 'bin'
            try { Run powershell -NoProfile -ExecutionPolicy Bypass -Command 'irm https://astral.sh/uv/install.ps1 | iex' }
            finally { Remove-Item Env:UV_UNMANAGED_INSTALL }
        }
    }
    if (-not (Test-Path $python)) { Run $uv venv -q --clear --python 3.13 "$data\venv" }
    Run $uv pip install -q --python $python -r "$source\windows\requirements.txt"
    try { Run $python -c 'import PySide6.QtOpenGLWidgets, PySide6.QtNetwork, faster_whisper, sounddevice, kokoro_onnx' }
    catch { throw 'A component did not load. Install https://aka.ms/vs/17/release/vc_redist.x64.exe from Microsoft, then run the installer again.' }

    Say 'Downloading the voice and speech recognition (about 500 MB the first time)'
    Fetch 'kokoro-v1.0.onnx' '7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5'
    Fetch 'voices-v1.0.bin' 'bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d'
    Run $python -c "import sys; from faster_whisper import download_model; download_model('base.en', output_dir=sys.argv[1], revision='3d3d5dee26484f91867d81cb899cfcf72b96be6c')" "$data\speech"

    Say 'Installing Eris'
    New-Item -ItemType Directory -Force "$app\windows", "$app\voice" | Out-Null
    Copy-Item "$source\windows\*.py", "$source\windows\eris.ico" "$app\windows" -Force
    Copy-Item "$source\voice\server.py" "$app\voice" -Force
    Copy-Item "$source\VERSION" $app -Force
    Run $python "$app\windows\eris.py" --self-check

    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'Eris.lnk'))
    $shortcut.TargetPath = Join-Path $data 'venv\Scripts\pythonw.exe'
    $shortcut.Arguments = "`"$app\windows\eris.py`""
    $shortcut.WorkingDirectory = $app
    $shortcut.IconLocation = "$app\windows\eris.ico"
    $shortcut.Save()
    Start-Process $shortcut.FullName
    Say 'Done. Eris is in your Start menu, and will ask you a few questions.'
}

Install-Eris $PSScriptRoot
