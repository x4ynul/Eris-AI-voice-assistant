# Installs Eris for Windows, or updates it:
#   irm https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/windows/install.ps1 | iex
# To go back to the version before the last update, run $env:ERIS_BACK = 1 first, in the same window.
# To uninstall it, run $env:ERIS_REMOVE = 1 first: it shows what goes to the Recycle Bin, asks, and keeps your notes and conversations. 'everything' in place of 1 takes those, too.
# Everything is downloaded and checked first. The old version stays as it is until the new one takes its place.
# Everything goes in %LOCALAPPDATA%\Eris. No administrator rights are needed.

# Moves Eris to the Recycle Bin, after showing exactly what. Windows itself deletes what doesn't fit there.
function Remove-Eris($Wish) {
    $ErrorActionPreference = 'Stop'
    if ($Wish -notin '1', 'everything') { throw "ERIS_REMOVE can be 1 or 'everything'. Nothing was changed." }
    if (-not $env:LOCALAPPDATA -or -not [IO.Path]::IsPathRooted($env:LOCALAPPDATA)) { throw "I can't tell where Eris is, so nothing was changed." }
    $data = Join-Path $env:LOCALAPPDATA 'Eris'
    $all = @(Join-Path ([Environment]::GetFolderPath('Programs')) 'Eris.lnk')
    if ($Wish -eq 'everything') { $all += $data } else {
        $all += 'app', 'app-next', 'app-old', 'previous', 'venv', 'venv-next', 'venv-old', 'bin', 'speech', 'requirements.txt', 'voice\kokoro-v1.0.onnx', 'voice\kokoro-v1.0.onnx.part', 'voice\voices-v1.0.bin', 'voice\voices-v1.0.bin.part' | ForEach-Object { Join-Path $data $_ }
    }
    $found = @($all | Where-Object { Test-Path -LiteralPath $_ })
    if (-not $found) { throw 'There is nothing of Eris to remove.' }
    Write-Host 'This goes to the Recycle Bin:' -ForegroundColor Cyan
    $found | ForEach-Object { Write-Host "  $_" }
    if ($Wish -eq 'everything') { Write-Host 'With it go your notes, conversations, skills and settings.' -ForegroundColor Cyan }
    else { Write-Host "This stays: your notes, conversations, skills, voices you added and settings, in $data" -ForegroundColor Cyan }
    Write-Host "The folder $(Join-Path $HOME 'Eris') stays. Eris no longer starts with Windows."
    Write-Host 'Windows deletes for good what is too big for the Recycle Bin, or everything if the bin is turned off.'
    if ((Read-Host 'Type yes to go on') -cne 'yes') { throw 'Nothing was changed.' }

    # Started from Eris, this window is in its folder, and a folder in use can't be moved.
    Set-Location ([IO.Path]::GetTempPath())
    [Environment]::CurrentDirectory = [IO.Path]::GetTempPath()
    Get-CimInstance Win32_Process -Filter "Name like 'python%'" | Where-Object { $_.CommandLine -and $_.CommandLine.TrimStart('"').StartsWith("$data\", 'OrdinalIgnoreCase') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep 1
    Add-Type -AssemblyName Microsoft.VisualBasic
    foreach ($one in $found) {
        try {
            if (Test-Path -LiteralPath $one -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($one, 'OnlyErrorDialogs', 'SendToRecycleBin') }
            else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($one, 'OnlyErrorDialogs', 'SendToRecycleBin') }
        } catch { throw "$one could not be moved: something may still use it. What is gone already is in the Recycle Bin. Close every window that Eris opened, then run this again." }
    }
    Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' 'Eris' -ErrorAction SilentlyContinue
    Write-Host 'Done. Eris is in the Recycle Bin.' -ForegroundColor Cyan
}

function Install-Eris($Checkout) {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue' # the progress bar makes downloads many times slower
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $repo = 'x4ynul/Eris-AI-voice-assistant'
    $data = Join-Path $env:LOCALAPPDATA 'Eris'
    $app = Join-Path $data 'app'
    $venv = Join-Path $data 'venv'
    $previous = Join-Path $data 'previous'
    $goesBack = [bool]$env:ERIS_BACK
    Remove-Item Env:ERIS_BACK -ErrorAction SilentlyContinue
    $models = 'https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0'

    function Say($text) { Write-Host $text -ForegroundColor Cyan }
    # Run a program and stop if it fails. PowerShell 5 would also stop on harmless messages, hence Continue.
    function Run($program) {
        $ErrorActionPreference = 'Continue'
        & $program @args
        if ($LASTEXITCODE -ne 0) { throw "$(Split-Path $program -Leaf) failed. Run the installer again." }
    }
    # Keeps only a file that matches its checksum.
    function Fetch($url, $file, $hash) {
        if (Test-Path $file) { return }
        Invoke-WebRequest $url -OutFile "$file.part" -UseBasicParsing
        if ((Get-FileHash "$file.part" -Algorithm SHA256).Hash -ne $hash) {
            Remove-Item "$file.part"
            throw "$(Split-Path $file -Leaf) did not download correctly, so nothing was changed. Run the installer again."
        }
        Move-Item "$file.part" $file
    }
    # Only ever a rename, so a folder is either moved or not. A virus scanner can hold one for a moment.
    function Move-Folder($from, $to) {
        for ($try = 1; ; $try++) {
            try { return [IO.Directory]::Move($from, $to) } catch { if ($try -eq 20) { throw }; Start-Sleep -Milliseconds 500 }
        }
    }
    function Remove-Folder($folder) { if (Test-Path $folder) { Remove-Item $folder -Recurse -Force } }
    # Puts app-next in the place of app, which becomes app-old. The same goes for venv.
    function Switch-Folder($place) {
        if (Test-Path $place) { Move-Folder $place "$place-old" }
        Move-Folder "$place-next" $place
    }
    function Undo-Switch($place) {
        if (-not (Test-Path "$place-old")) { return }
        if (Test-Path $place) { Remove-Folder "$place-next"; Move-Folder $place "$place-next" }
        Move-Folder "$place-old" $place
    }
    # Tidies up after a switch, also one that was interrupted, such as by a power cut.
    function Complete-Switch {
        foreach ($place in $venv, $app) { if (-not (Test-Path $place) -and (Test-Path "$place-old")) { Move-Folder "$place-old" $place } }
        if (Test-Path "$app-old") {
            # Neither the same version again nor a damaged one may take the place of the one before.
            $new, $old = $app, "$app-old" | ForEach-Object { "$(Get-Content "$_\VERSION" -ErrorAction SilentlyContinue)" }
            if ($old -and $old -ne $new) {
                Remove-Folder $previous
                Move-Folder "$app-old" $previous
            } else { Remove-Folder "$app-old" }
        }
        Remove-Folder "$venv-old" # last, because something may still hold a file in it
    }
    function Test-Parts($python) {
        $ErrorActionPreference = 'Continue'
        if (-not (Test-Path $python)) { return $false }
        try { & $python -c 'import PySide6.QtOpenGLWidgets, PySide6.QtNetwork, faster_whisper, sounddevice, kokoro_onnx' 2>$null | Out-Null } catch { return $false }
        return $LASTEXITCODE -eq 0
    }

    if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -and $env:PROCESSOR_ARCHITEW6432 -ne 'AMD64') { throw 'Eris needs 64-bit Windows on an Intel or AMD processor.' }
    if ([Environment]::OSVersion.Version.Build -lt 17763) { throw 'Eris needs Windows 10 version 1809 or later.' }
    New-Item -ItemType Directory -Force $data, "$data\voice", "$data\bin" | Out-Null
    # Started from Eris, this window is in its folder, and a folder in use can't be renamed.
    Set-Location $data
    [Environment]::CurrentDirectory = $data
    Complete-Switch
    Remove-Folder "$app-next"

    # Piped from irm there is no checkout beside this script, so get the latest release.
    $source = if ($Checkout) { Split-Path $Checkout } else { '' }
    if ($goesBack) {
        if (-not (Test-Path "$previous\windows\eris.py")) { throw 'There is no earlier version to go back to.' }
        Say 'Going back to the version before'
        $source = $previous
    } elseif (-not $source -or -not (Test-Path "$source\windows\eris.py")) {
        Say 'Downloading Eris'
        $download = Join-Path ([IO.Path]::GetTempPath()) "eris-$([guid]::NewGuid())"
        New-Item -ItemType Directory $download | Out-Null
        $release = try { Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -UseBasicParsing } catch { if ($_.Exception.Response.StatusCode -ne 404) { throw }; $null }
        $asset = if ($release) { $release.assets | Where-Object { $_.name -eq 'Eris-windows.zip' } }
        if ($asset) {
            Fetch $asset.browser_download_url "$download\eris.zip" ("$($asset.digest)" -replace '^sha256:', '')
        } else {
            # 1.2.2 and older have no file with a checksum. Without any release, it is the newest code.
            if ($release -and [version]$release.tag_name.TrimStart('v') -gt [version]'1.2.2') { throw 'The release is not complete, so nothing was changed. Try again later.' }
            $ref = if ($release) { "tags/$($release.tag_name)" } else { 'heads/main' }
            Invoke-WebRequest "https://github.com/$repo/archive/refs/$ref.zip" -OutFile "$download\eris.zip" -UseBasicParsing
        }
        Expand-Archive "$download\eris.zip" $download
        $source = (Get-ChildItem $download -Directory | Select-Object -First 1).FullName
    }

    Say 'Setting up Python'
    $uv = (Get-Command uv.exe -ErrorAction SilentlyContinue).Source
    if (-not $uv) {
        $uv = Join-Path $data 'bin\uv.exe'
        if (-not (Test-Path $uv)) {
            $zip = Join-Path ([IO.Path]::GetTempPath()) "uv-$([guid]::NewGuid()).zip"
            Fetch 'https://github.com/astral-sh/uv/releases/download/0.13.7/uv-x86_64-pc-windows-msvc.zip' $zip '0cdc5b38fe5a8168ed6a25814f5ba43c21d313dd3187314fccb37b7cec46e021'
            Expand-Archive $zip "$data\bin\new" -Force
            Move-Item "$data\bin\new\uv.exe" $uv # in one step, or half a file could be taken for all of it
            Remove-Item $zip
        }
    }
    # Exactly the packages that this version was tested with, set up beside those in use.
    $python = "$venv\Scripts\python.exe"
    $list = "$source\windows\requirements.txt"
    $isReady = Test-Parts $python
    if (-not (Test-Path $list) -or -not (Select-String 'sha256:' $list -Quiet)) { # 1.2.2 and older have no checksums, and work with any of these
        $list = "$data\requirements.txt"
        if (-not $isReady) { Invoke-WebRequest "https://raw.githubusercontent.com/$repo/main/windows/requirements.txt" -OutFile $list -UseBasicParsing }
    } elseif ($isReady) {
        $isReady = (Test-Path "$venv\requirements.txt") -and (Get-FileHash $list).Hash -eq (Get-FileHash "$venv\requirements.txt").Hash
    }
    if (-not $isReady) {
        $python = "$venv-next\Scripts\python.exe"
        Remove-Folder "$venv-next"
        Run $uv venv -q --relocatable --python 3.13 "$venv-next"
        Run $uv pip install -q --python $python --only-binary ':all:' --require-hashes -r $list
        Copy-Item $list "$venv-next\requirements.txt"
        if (-not (Test-Parts $python)) { throw 'A component did not load, so nothing was changed. Install https://aka.ms/vs/17/release/vc_redist.x64.exe from Microsoft, then run the installer again.' }
    }

    Say 'Downloading the voice and speech recognition (about 500 MB the first time)'
    Fetch "$models/kokoro-v1.0.onnx" "$data\voice\kokoro-v1.0.onnx" '7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5'
    Fetch "$models/voices-v1.0.bin" "$data\voice\voices-v1.0.bin" 'bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d'
    Run $python -c "import sys; from faster_whisper import download_model; download_model('base.en', output_dir=sys.argv[1], revision='3d3d5dee26484f91867d81cb899cfcf72b96be6c')" "$data\speech"
    # The large file by its SHA-256, the small ones by the checksum that git itself uses.
    $isRight = (Get-FileHash "$data\speech\model.bin").Hash -eq '2a166925539a16005f14ff328359f9b9adb9dc4fb631bb3b227526862e93e2ef'
    try { Run $python -c "import hashlib, sys; from pathlib import Path; sys.exit(any(hashlib.sha1(b'blob %d\0' % len(d := Path(sys.argv[1], name).read_bytes()) + d).hexdigest() != sum for name, sum in (('config.json', '594369787efe617005d199b03739ee0ead7e3ab7'), ('tokenizer.json', '15d7bdf9ba25718ca2504eec6a8f02bc55af0a6a'), ('vocabulary.txt', 'ee695b8d3e3c10d488304e04468efec4ca27554a'))))" "$data\speech" } catch { $isRight = $false }
    if (-not $isRight) {
        Remove-Folder "$data\speech"
        throw 'Speech recognition did not download correctly, so the app was not changed. Run the installer again.'
    }

    Say 'Installing Eris'
    New-Item -ItemType Directory -Force "$app-next\windows", "$app-next\voice" | Out-Null
    Copy-Item "$source\windows\*.py", "$source\windows\eris.ico" "$app-next\windows"
    if (Test-Path "$source\windows\requirements.txt") { Copy-Item "$source\windows\requirements.txt" "$app-next\windows" }
    Copy-Item "$source\voice\server.py" "$app-next\voice"
    Copy-Item "$source\VERSION" "$app-next"
    if (Test-Path "$source\extensions") { Copy-Item "$source\extensions" "$app-next" -Recurse }
    Run $python "$app-next\windows\eris.py" --self-check

    # A running copy locks its files.
    function Get-Running { Get-CimInstance Win32_Process -Filter "Name like 'python%'" | Where-Object { $_.CommandLine -and $_.CommandLine.Contains($data) } }
    Get-Running | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    $isSwitched = $false
    try {
        if (-not $isReady) { Switch-Folder $venv }
        Switch-Folder $app
        $isSwitched = $true
    } finally { # also after Ctrl+C
        if (-not $isSwitched) {
            Undo-Switch $app
            Undo-Switch $venv
            Say 'The new version could not take its place, so the old one is back. Close every window that Eris opened, then run the installer again.'
        }
    }
    try { Complete-Switch } catch { } # something still holds a file: the next time, then

    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'Eris.lnk'))
    $shortcut.TargetPath = "$venv\Scripts\pythonw.exe"
    $shortcut.Arguments = "`"$app\windows\eris.py`""
    $shortcut.WorkingDirectory = $app
    $shortcut.IconLocation = "$app\windows\eris.ico"
    $shortcut.Save()
    Start-Process $shortcut.FullName
    Start-Sleep 5
    if (-not (Get-Running)) {
        $way = if (Test-Path $previous) { " To go back to the version before, run `$env:ERIS_BACK = 1 and then the installer again." }
        throw "Eris did not stay open.$way Please report it: https://github.com/$repo/issues"
    }
    Say 'Done. Eris is in your Start menu.'
}

Push-Location
$installing = New-Object Threading.Mutex $false, 'Eris installer'
$isAlone = try { $installing.WaitOne(0) } catch { $true } # an error means that the one before was stopped halfway
try {
    if (-not $isAlone) { throw 'The installer is already running in another window.' }
    $wish = $env:ERIS_REMOVE
    Remove-Item Env:ERIS_REMOVE -ErrorAction SilentlyContinue
    if ($wish) { Remove-Eris $wish } else { Install-Eris $PSScriptRoot }
} finally {
    if ($isAlone) { $installing.ReleaseMutex() }
    $installing.Dispose()
    Pop-Location
}
