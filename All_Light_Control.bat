@echo off
setlocal
title All Light Control
set "BATDIR=%~dp0"

set "BATFILE=%~f0"
set "MODE=%~1"

:: ---- Self-elevate to administrator (the Mystic Light SDK needs it) ----
net session >nul 2>&1
if %errorlevel% neq 0 (
    if "%~1"=="" (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%~1' -Verb RunAs"
    )
    exit /b
)

:: ---- Already set up: reopen without a console window ----
if "%~1"=="" if exist "%~dp0setup_done.txt" (
    start "" conhost.exe --headless cmd.exe /c ""%~f0" /show"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -LiteralPath '%~f0' -Raw; Invoke-Expression $c.Substring($c.LastIndexOf('#PS_START#'))"
exit /b

#PS_START#
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

function Step($text) { Write-Host ''; Write-Host "== $text" -ForegroundColor Cyan }

# ---- Only one copy: opening it again just shows the window ----
$isNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\AllLightControl', [ref]$isNew)
$showEvent = New-Object System.Threading.EventWaitHandle($false, 'AutoReset', 'Local\AllLightControlShow')
if (-not $isNew) {
    if ($env:MODE -ne '/tray') { [void]$showEvent.Set() }
    exit
}

$taskName = 'All Light Control'
function Enable-Autostart {
    $action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument ('--headless cmd.exe /c ""{0}" /tray"' -f $env:BATFILE)
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
}

try {
    # ================= SETUP: basics for a fresh PC =================
    Step 'Checking this PC'
    $board = (Get-CimInstance Win32_BaseBoard).Manufacturer
    if ($board -notmatch 'Micro-Star|MSI') {
        throw "This tool needs an MSI motherboard. This PC reports: $board"
    }

    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Step 'winget not found - installing it'
        try {
            Install-PackageProvider -Name NuGet -Force | Out-Null
            Install-Module -Name Microsoft.WinGet.Client -Force -Repository PSGallery | Out-Null
            Repair-WinGetPackageManager -AllUsers
        } catch {}
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            throw 'Could not install winget. Install "App Installer" from the Microsoft Store, then run this again.'
        }
    }

    Step 'Checking the Visual C++ runtime'
    winget install --id Microsoft.VCRedist.2015+.x64 -e --accept-source-agreements --accept-package-agreements

    # ================= SETUP: MSI Center =================
    Step 'Checking MSI services'
    Get-Service | Where-Object { $_.Name -like 'MSI_Case*' -or $_.Name -like 'MSI_Central*' -or $_.Name -like 'MSI_Center*' } |
        ForEach-Object {
            Set-Service $_ -StartupType Automatic -ErrorAction SilentlyContinue
            Start-Service $_ -ErrorAction SilentlyContinue
        }

    function Test-MsiCenter {
        if (Test-Path "${env:ProgramFiles(x86)}\MSI\MSI Center") { return $true }
        if (Test-Path "$env:ProgramFiles\MSI\MSI Center") { return $true }
        $svc = Get-Service | Where-Object { $_.Name -like 'MSI_Center*' -or $_.DisplayName -like 'MSI Center*' }
        return [bool]$svc
    }

    $justInstalled = $false
    if (-not (Test-MsiCenter)) {
        Step 'MSI Center not found - installing it'
        if (Get-Command winget -ErrorAction SilentlyContinue) {
            try { winget install --name 'MSI Center' --source msstore --accept-source-agreements --accept-package-agreements } catch {}
        }
        if (-not (Test-MsiCenter)) {
            Write-Host 'Downloading MSI Center from msi.com...'
            $zip  = Join-Path $env:TEMP 'MSI-Center.zip'
            $dest = Join-Path $env:TEMP 'MSI-Center'
            Invoke-WebRequest -Uri 'https://download.msi.com/uti_exe/common/MSI-Center.zip' -OutFile $zip -UseBasicParsing
            if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
            Expand-Archive -Path $zip -DestinationPath $dest -Force
            $exe = Get-ChildItem -Path $dest -Recurse -Filter *.exe | Select-Object -First 1
            if ($exe) {
                Write-Host 'Running the MSI Center installer - follow its window, then come back here.'
                Start-Process -FilePath $exe.FullName -Wait
            }
        }
        $justInstalled = $true
    }

    if ($justInstalled) {
        [void][System.Windows.Forms.MessageBox]::Show(
            "MSI Center was just installed.`n`n1. Open MSI Center`n2. Go to Features, then Mystic Light, and install/open it`n3. Turn the lighting ON once`n4. Leave MSI Center running (you can minimise it)`n`nClick OK when that is done.",
            'All Light Control', 'OK', 'Information')
    }

    # ================= SETUP: Mystic Light SDK =================
    Step 'Looking for the Mystic Light SDK'
    $sdkDir = Join-Path $env:BATDIR 'MysticLightSDK'
    $names  = @('MysticLight_SDK_x64.dll', 'MysticLight_SDK.dll')

    function Find-SdkDll {
        $dirs = @(
            $env:BATDIR,
            "$env:ProgramFiles\MSI",
            "${env:ProgramFiles(x86)}\MSI",
            "$env:USERPROFILE\Downloads",
            "$env:USERPROFILE\Desktop"
        ) | Where-Object { $_ -and (Test-Path $_) }
        foreach ($n in $names) {
            foreach ($d in $dirs) {
                $f = Get-ChildItem -Path $d -Recurse -Filter $n -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($f) { return $f.FullName }
            }
        }
        return $null
    }

    $dll = Find-SdkDll

    if (-not $dll) {
        Step 'Downloading the Mystic Light SDK from msi.com'
        $zip = Join-Path $env:TEMP 'Mystic_light_SDK.zip'
        Invoke-WebRequest -Uri 'https://download.msi.com/uti_exe/Mystic_light_SDK.zip' -OutFile $zip -UseBasicParsing
        if (Test-Path $sdkDir) { Remove-Item $sdkDir -Recurse -Force }
        Expand-Archive -Path $zip -DestinationPath $sdkDir -Force
        Get-ChildItem -Path $sdkDir -Recurse -Filter *.zip -ErrorAction SilentlyContinue | ForEach-Object {
            Expand-Archive -Path $_.FullName -DestinationPath (Join-Path $_.DirectoryName $_.BaseName) -Force
        }
        $dll = Find-SdkDll
    }

    if (-not $dll) {
        $ofd = New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title = 'Select MysticLight_SDK_x64.dll'
        $ofd.Filter = 'Mystic Light SDK|MysticLight_SDK*.dll'
        if ($ofd.ShowDialog() -ne 'OK') { throw 'The Mystic Light SDK dll could not be found or downloaded.' }
        $dll = $ofd.FileName
    }

    if ([Environment]::Is64BitProcess -and ($dll -notmatch 'x64')) {
        throw "Found $dll but it looks like the 32-bit dll, and a 64-bit one was not found in the SDK download."
    }

    $dllDir  = Split-Path $dll -Parent
    $dllName = Split-Path $dll -Leaf
    Write-Host "Using $dll"

    # ================= Load the SDK =================
    $cs = @'
using System;
using System.Runtime.InteropServices;
public static class ML {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SetDllDirectory(string path);

    [DllImport("DLLNAME")]
    public static extern int MLAPI_Initialize();

    [DllImport("DLLNAME")]
    public static extern int MLAPI_Release();

    [DllImport("DLLNAME")]
    public static extern int MLAPI_GetDeviceInfo(
        [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_BSTR)] out string[] types,
        [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_BSTR)] out string[] counts);

    [DllImport("DLLNAME")]
    public static extern int MLAPI_GetLedName(
        [MarshalAs(UnmanagedType.BStr)] string type,
        [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_BSTR)] out string[] names);

    [DllImport("DLLNAME")]
    public static extern int MLAPI_SetLedColor(
        [MarshalAs(UnmanagedType.BStr)] string type, uint index, uint r, uint g, uint b);

    [DllImport("DLLNAME")]
    public static extern int MLAPI_SetLedStyle(
        [MarshalAs(UnmanagedType.BStr)] string type, uint index,
        [MarshalAs(UnmanagedType.BStr)] string style);
}
'@
    Add-Type -TypeDefinition $cs.Replace('DLLNAME', $dllName)
    [void][ML]::SetDllDirectory($dllDir)

    Step 'Starting the Mystic Light SDK'
    for ($t = 0; $t -lt 30; $t++) {
        $rc = [ML]::MLAPI_Initialize()
        if ($rc -eq 0) { break }
        Start-Sleep -Seconds 2
    }
    if ($rc -ne 0) {
        throw "Could not start the Mystic Light SDK (code $rc).`n`nMake sure MSI Center is running and Mystic Light is installed inside it (MSI Center, Features, Mystic Light), then run this again."
    }

    $types = $null; $counts = $null
    $rc = [ML]::MLAPI_GetDeviceInfo([ref]$types, [ref]$counts)
    if ($rc -ne 0 -or -not $types -or $types.Count -eq 0) {
        throw "No MSI lighting devices were reported (code $rc)."
    }

    # LED names per device (e.g. JRAINBOW1 = case fan header)
    $ledNames = @{}
    for ($d = 0; $d -lt $types.Count; $d++) {
        $n = $null
        try {
            $rc = [ML]::MLAPI_GetLedName($types[$d], [ref]$n)
            if ($rc -eq 0 -and $n) { $ledNames[$d] = $n } else { $ledNames[$d] = @() }
        } catch { $ledNames[$d] = @() }
    }

    # ================= SETUP: RAM and GPU (OpenRGB) =================
    $rgbExe = $null
    $rgbDevices = @()
    $rgbNote = ''

    function Find-OpenRGB {
        $f = Get-ChildItem -Path "$env:LOCALAPPDATA\Microsoft\WinGet\Packages", $env:ProgramFiles, ${env:ProgramFiles(x86)} -Recurse -Filter OpenRGB.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { return $f.FullName }
        return $null
    }

    # ---- OpenRGB network protocol helpers ----
    $rgbClient = $null
    $rgbServer = $null

    function Send-Rgb([uint32]$dev, [uint32]$packet, [byte[]]$data) {
        $m = New-Object System.Collections.Generic.List[byte]
        $m.AddRange([Text.Encoding]::ASCII.GetBytes('ORGB'))
        $m.AddRange([BitConverter]::GetBytes($dev))
        $m.AddRange([BitConverter]::GetBytes($packet))
        $m.AddRange([BitConverter]::GetBytes([uint32]$data.Length))
        if ($data.Length) { $m.AddRange($data) }
        $bytes = $m.ToArray()
        $rgbStream.Write($bytes, 0, $bytes.Length)
    }

    function Read-Rgb([uint32]$want) {
        while ($true) {
            $head = $rgbReader.ReadBytes(16)
            if ($head.Length -lt 16) { throw 'OpenRGB closed the connection.' }
            $body = $rgbReader.ReadBytes([int][BitConverter]::ToUInt32($head, 12))
            if ([BitConverter]::ToUInt32($head, 8) -eq $want) { return ,$body }
        }
    }

    function Get-RgbDevice([int]$id, [byte[]]$data) {
        $br = New-Object System.IO.BinaryReader((New-Object System.IO.MemoryStream(,$data)))
        function Str { $len = $br.ReadUInt16(); [Text.Encoding]::UTF8.GetString($br.ReadBytes($len)).TrimEnd([char]0) }
        [void]$br.ReadUInt32()
        $type = $br.ReadInt32()
        $name = Str
        1..4 | ForEach-Object { [void](Str) }
        $modes = $br.ReadUInt16()
        [void]$br.ReadInt32()
        $modeList = @()
        for ($i = 0; $i -lt $modes; $i++) {
            $start = [int]$br.BaseStream.Position
            $modeName = Str; [void]$br.ReadBytes(36)
            $n = $br.ReadUInt16(); [void]$br.ReadBytes(4 * $n)
            $raw = [byte[]]$data[$start..([int]$br.BaseStream.Position - 1)]
            $modeList += @{ Index = $i; Name = $modeName; Raw = $raw; Colours = [int]$n }
        }
        $zones = $br.ReadUInt16()
        for ($i = 0; $i -lt $zones; $i++) {
            [void](Str); [void]$br.ReadBytes(16)
            $n = $br.ReadUInt16(); [void]$br.ReadBytes($n)
        }
        $leds = $br.ReadUInt16()
        for ($i = 0; $i -lt $leds; $i++) { [void](Str); [void]$br.ReadUInt32() }
        return @{ Id = $id; Type = $type; Name = $name; Modes = $modeList; Colours = [int]$br.ReadUInt16() }
    }

    try {
        Step 'Setting up RAM and GPU control'
        if (-not (Test-Path "$env:ProgramFiles\PawnIO")) {
            Write-Host 'Installing PawnIO (needed for RAM lighting)...'
            winget install --id namazso.PawnIO -e --accept-source-agreements --accept-package-agreements
        }
        $rgbExe = Find-OpenRGB
        if (-not $rgbExe) {
            Write-Host 'Installing OpenRGB...'
            winget install --id OpenRGB.OpenRGB -e --accept-source-agreements --accept-package-agreements
            $rgbExe = Find-OpenRGB
        }
        if (-not $rgbExe) { throw 'OpenRGB not found. Install it from https://openrgb.org' }

        Get-Process OpenRGB -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

        # Start OpenRGB once in the background and talk to it directly (no rescan per colour)
        Write-Host 'Starting OpenRGB in the background (one time, a few seconds)...'
        $rgbServer = Start-Process -FilePath $rgbExe -ArgumentList '--server --noautoconnect' -WindowStyle Hidden -PassThru

        for ($t = 0; $t -lt 60 -and -not $rgbClient; $t++) {
            Start-Sleep -Milliseconds 500
            try { $rgbClient = New-Object System.Net.Sockets.TcpClient('127.0.0.1', 6742) } catch {}
        }
        if (-not $rgbClient) { throw 'Could not connect to OpenRGB.' }
        $rgbClient.NoDelay = $true
        $rgbClient.ReceiveTimeout = 5000
        $rgbStream = $rgbClient.GetStream()
        $rgbReader = New-Object System.IO.BinaryReader($rgbStream)

        # Wait until detection has found both the RAM and the GPU
        for ($t = 0; $t -lt 40; $t++) {
            Send-Rgb 0 0 @()
            $count = [BitConverter]::ToUInt32((Read-Rgb 0), 0)
            $rgbDevices = @()
            for ($id = 0; $id -lt $count; $id++) {
                Send-Rgb $id 1 @()
                $dev = Get-RgbDevice $id (Read-Rgb 1)
                if ($dev.Type -eq 1 -or $dev.Type -eq 2) { $rgbDevices += $dev }
            }
            if (($rgbDevices | Where-Object { $_.Type -eq 1 }) -and ($rgbDevices | Where-Object { $_.Type -eq 2 })) { break }
            Start-Sleep -Milliseconds 500
        }

        # Put each one into direct mode once
        foreach ($d in $rgbDevices) { Send-Rgb $d.Id 1100 @() }

        if (-not ($rgbDevices | Where-Object { $_.Type -eq 1 })) { $rgbNote += 'RAM not detected. ' }
        if (-not ($rgbDevices | Where-Object { $_.Type -eq 2 })) { $rgbNote += 'GPU not detected.' }
    }
    catch {
        $rgbNote = "RAM/GPU setup failed: $($_.Exception.Message)"
    }

    function Set-RamGpu([int]$r, [int]$g, [int]$b) {
        if ($rgbDevices.Count -eq 0) { return $rgbNote }
        $msg = @()
        try {
            foreach ($d in $rgbDevices) {
                $data = New-Object System.Collections.Generic.List[byte]
                $data.AddRange([BitConverter]::GetBytes([uint32](6 + 4 * $d.Colours)))
                $data.AddRange([BitConverter]::GetBytes([uint16]$d.Colours))
                for ($i = 0; $i -lt $d.Colours; $i++) { $data.AddRange([byte[]]@($r, $g, $b, 0)) }
                Send-Rgb $d.Id 1050 $data.ToArray()
                $msg += "$($d.Name): colour sent"
            }
        } catch { $msg += "RAM/GPU problem: $($_.Exception.Message)" }
        if ($rgbNote) { $msg += $rgbNote }
        return ($msg -join "`r`n")
    }

    # ================= Colour handling =================
    $styled = @{}   # LEDs that already have the Steady style set this session

    function Set-Light([int]$r, [int]$g, [int]$b) {
        if ($combo.SelectedIndex -eq 0) { $targets = 0..($types.Count - 1) }
        else { $targets = @($combo.SelectedIndex - 1) }

        $script:isOff = (($r + $g + $b) -eq 0)
        $lines = @()

        foreach ($d in $targets) {
            $type  = $types[$d]
            $n     = [int]$counts[$d]
            $isRam = ($type -match 'DRAM|MEM|RAM')
            if ($isRam -and ($rgbDevices | Where-Object { $_.Type -eq 1 })) { continue }
            $passes = if ($isRam) { 2 } else { 1 }
            $ok = 0; $fail = 0; $lastCode = 0

            for ($p = 1; $p -le $passes; $p++) {
                $ok = 0; $fail = 0
                for ($i = 0; $i -lt $n; $i++) {
                    $key = "$d`:$i"
                    if (-not $styled.ContainsKey($key)) {
                        [void][ML]::MLAPI_SetLedStyle($type, [uint32]$i, 'Steady')
                        $styled[$key] = $true
                    }

                    # Fans show blue weakly, so lower red and green when the colour contains blue
                    if ($isRam) { $c = @($r, $g, $b) }
                    else {
                        $k = 1 - ($fix.Value / 100) * ($b / 255)
                        $c = @([int]($r * $k), [int]($g * $k), $b)
                    }

                    $code = [ML]::MLAPI_SetLedColor($type, [uint32]$i, [uint32]$c[0], [uint32]$c[1], [uint32]$c[2])
                    if ($code -eq 0) { $ok++ } else { $fail++; $lastCode = $code }
                    if ($isRam) { Start-Sleep -Milliseconds 40 }
                }
                if ($isRam -and $p -lt $passes) { Start-Sleep -Milliseconds 150 }
            }
            $lines += ("{0}: {1}/{2} LEDs ok" -f $type, $ok, $n) + $(if ($fail -gt 0) { " (error code $lastCode)" } else { '' })
        }
        if ($combo.SelectedIndex -eq 0) {
            $status.Text = 'Applying to RAM and GPU...'
            $status.Refresh()
            $lines += Set-RamGpu $r $g $b
        }
        $logBox.Text = ($lines -join "`r`n")
        $status.Text = 'Applied.'
        "$r,$g,$b,$($fix.Value),$($combo.SelectedIndex)" | Set-Content -LiteralPath $settingsFile
    }

    # ================= Sleep handling =================
    function Set-SleepOff {
        # A hardware mode stays on the stick during sleep, direct mode can fall back to rainbow
        foreach ($d in $rgbDevices) {
            try {
                $mode = $d.Modes | Where-Object { $_.Name -eq 'Off' } | Select-Object -First 1
                if (-not $mode) { $mode = $d.Modes | Where-Object { $_.Name -eq 'Static' } | Select-Object -First 1 }
                if ($mode) {
                    $raw = [byte[]]$mode.Raw.Clone()
                    for ($i = $raw.Length - 4 * $mode.Colours; $i -lt $raw.Length; $i++) { $raw[$i] = 0 }
                    $data = New-Object System.Collections.Generic.List[byte]
                    $data.AddRange([BitConverter]::GetBytes([uint32](8 + $raw.Length)))
                    $data.AddRange([BitConverter]::GetBytes([int]$mode.Index))
                    $data.AddRange($raw)
                    Send-Rgb $d.Id 1101 $data.ToArray()
                }
                if (-not $mode -or $mode.Name -ne 'Off') {
                    $data = New-Object System.Collections.Generic.List[byte]
                    $data.AddRange([BitConverter]::GetBytes([uint32](6 + 4 * $d.Colours)))
                    $data.AddRange([BitConverter]::GetBytes([uint16]$d.Colours))
                    $data.AddRange((New-Object byte[] (4 * $d.Colours)))
                    Send-Rgb $d.Id 1050 $data.ToArray()
                }
            } catch {}
        }
        for ($d = 0; $d -lt $types.Count; $d++) {
            if (($types[$d] -match 'DRAM|MEM|RAM') -and ($rgbDevices | Where-Object { $_.Type -eq 1 })) { continue }
            for ($i = 0; $i -lt [int]$counts[$d]; $i++) {
                try { [void][ML]::MLAPI_SetLedColor($types[$d], [uint32]$i, 0, 0, 0) } catch {}
            }
        }
        Start-Sleep -Milliseconds 800
    }

    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Windows.Forms;
public class PowerForm : Form {
    public event EventHandler Suspending;
    public event EventHandler Resumed;
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x218) {
            int e = m.WParam.ToInt32();
            if (e == 0x4 && Suspending != null) Suspending(this, EventArgs.Empty);
            if (e == 0x12 && Resumed != null) Resumed(this, EventArgs.Empty);
        }
        base.WndProc(ref m);
    }
}
'@

    # ================= Window =================
    $settingsFile = Join-Path $env:BATDIR 'settings.txt'
    $form = New-Object PowerForm
    $form.Text = 'All Light Control'
    $form.Size = New-Object System.Drawing.Size(400, 540)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = 'Device:'
    $lbl.Location = New-Object System.Drawing.Point(20, 18)
    $lbl.AutoSize = $true
    $form.Controls.Add($lbl)

    $combo = New-Object System.Windows.Forms.ComboBox
    $combo.DropDownStyle = 'DropDownList'
    $combo.Location = New-Object System.Drawing.Point(20, 40)
    $combo.Size = New-Object System.Drawing.Size(345, 24)
    [void]$combo.Items.Add('All (case, fans, RAM, GPU)')
    for ($i = 0; $i -lt $types.Count; $i++) { [void]$combo.Items.Add("$($types[$i])  ($($counts[$i]) LEDs)") }
    $combo.SelectedIndex = 0
    $form.Controls.Add($combo)

    $preview = New-Object System.Windows.Forms.Panel
    $preview.Location = New-Object System.Drawing.Point(20, 80)
    $preview.Size = New-Object System.Drawing.Size(345, 50)
    $preview.BorderStyle = 'FixedSingle'
    $preview.BackColor = [System.Drawing.Color]::FromArgb(233, 99, 99)
    $form.Controls.Add($preview)

    $pick = New-Object System.Windows.Forms.Button
    $pick.Text = 'Pick a colour...'
    $pick.Location = New-Object System.Drawing.Point(20, 142)
    $pick.Size = New-Object System.Drawing.Size(345, 40)
    $form.Controls.Add($pick)

    $reapply = New-Object System.Windows.Forms.Button
    $reapply.Text = 'Re-apply colour'
    $reapply.Location = New-Object System.Drawing.Point(20, 192)
    $reapply.Size = New-Object System.Drawing.Size(165, 32)
    $form.Controls.Add($reapply)

    $off = New-Object System.Windows.Forms.Button
    $off.Text = 'Turn off'
    $off.Location = New-Object System.Drawing.Point(200, 192)
    $off.Size = New-Object System.Drawing.Size(165, 32)
    $form.Controls.Add($off)

    $fixLbl = New-Object System.Windows.Forms.Label
    $fixLbl.Text = 'Fan blue fix: 60%'
    $fixLbl.Location = New-Object System.Drawing.Point(20, 242)
    $fixLbl.Size = New-Object System.Drawing.Size(345, 18)
    $form.Controls.Add($fixLbl)

    $fix = New-Object System.Windows.Forms.TrackBar
    $fix.Minimum = 0
    $fix.Maximum = 90
    $fix.TickFrequency = 10
    $fix.Value = 60
    $fix.Location = New-Object System.Drawing.Point(20, 262)
    $fix.Size = New-Object System.Drawing.Size(345, 45)
    $form.Controls.Add($fix)

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = 'Pick cyan, then drag the slider until the fans match the RAM. Right = bluer fans (slightly dimmer).'
    $hint.Location = New-Object System.Drawing.Point(20, 310)
    $hint.Size = New-Object System.Drawing.Size(345, 36)
    $form.Controls.Add($hint)

    $status = New-Object System.Windows.Forms.Label
    $status.Text = 'Pick a colour to apply it.'
    $status.Location = New-Object System.Drawing.Point(20, 352)
    $status.Size = New-Object System.Drawing.Size(345, 18)
    $form.Controls.Add($status)

    $logBox = New-Object System.Windows.Forms.TextBox
    $logBox.Multiline = $true
    $logBox.ReadOnly = $true
    $logBox.ScrollBars = 'Vertical'
    $logBox.Location = New-Object System.Drawing.Point(20, 376)
    $logBox.Size = New-Object System.Drawing.Size(345, 110)
    $info = @()
    for ($d = 0; $d -lt $types.Count; $d++) {
        $nm = if ($ledNames[$d].Count -gt 0) { ($ledNames[$d] -join ', ') } else { '-' }
        $info += "$($types[$d]): $($counts[$d]) LEDs [$nm]"
    }
    foreach ($d in $rgbDevices) { $info += $d.Name }
    if ($rgbNote) { $info += $rgbNote.Trim() }
    $logBox.Text = ($info -join "`r`n")
    $form.Controls.Add($logBox)

    $pick.Add_Click({
        $dlg = New-Object System.Windows.Forms.ColorDialog
        $dlg.AllowFullOpen = $true
        $dlg.FullOpen = $true
        $dlg.AnyColor = $true
        $dlg.Color = $preview.BackColor
        if ($dlg.ShowDialog() -eq 'OK') {
            $preview.BackColor = $dlg.Color
            Set-Light $dlg.Color.R $dlg.Color.G $dlg.Color.B
        }
    })
    $reapply.Add_Click({ Set-Light $preview.BackColor.R $preview.BackColor.G $preview.BackColor.B })
    $off.Add_Click({ Set-Light 0 0 0 })
    $fix.Add_ValueChanged({ $fixLbl.Text = "Fan blue fix: $($fix.Value)%" })
    $fix.Add_MouseUp({ Set-Light $preview.BackColor.R $preview.BackColor.G $preview.BackColor.B })
    # ---- Auto colour change ----
    foreach ($ctl in $form.Controls) { if ($ctl.Top -ge 232) { $ctl.Top += 36 } }
    $logBox.Height = 70
    $form.Height -= 4
    $cycleLbl = New-Object System.Windows.Forms.Label
    $cycleLbl.Text = 'Change colour every:'
    $cycleLbl.Location = New-Object System.Drawing.Point(20, 236)
    $cycleLbl.Size = New-Object System.Drawing.Size(160, 20)
    $form.Controls.Add($cycleLbl)
    $cycle = New-Object System.Windows.Forms.ComboBox
    $cycle.DropDownStyle = 'DropDownList'
    $cycle.Location = New-Object System.Drawing.Point(200, 232)
    $cycle.Size = New-Object System.Drawing.Size(165, 24)
    [void]$cycle.Items.AddRange([object[]]@('Never', '30 minutes', '1 hour', '3 hours', '5 hours', '10 hours', '12 hours', '24 hours'))
    $cycleMinutes = @(0, 30, 60, 180, 300, 600, 720, 1440)
    $cycle.SelectedIndex = 0
    $form.Controls.Add($cycle)

    # ---- 20 preset colour buttons ----
    foreach ($ctl in $form.Controls) { if ($ctl.Top -ge 142) { $ctl.Top += 174 } }
    $form.Height += 174

    $presets = @(
        @('Blood', 200, 0, 0),      @('Crimson', 255, 0, 50),    @('Lava', 255, 60, 0),     @('Sunset', 255, 110, 30),
        @('Amber', 255, 150, 0),    @('Gold', 255, 200, 0),      @('Lime', 170, 255, 0),    @('Toxic', 40, 255, 0),
        @('Emerald', 0, 200, 80),   @('Mint', 0, 255, 160),      @('Aqua', 0, 255, 230),    @('Ice', 120, 220, 255),
        @('Sky', 0, 150, 255),      @('Electric', 0, 60, 255),   @('Indigo', 60, 0, 255),   @('Purple', 140, 0, 255),
        @('Magenta', 255, 0, 220),  @('Hot pink', 255, 0, 130),  @('Rose', 255, 90, 140),   @('White', 255, 255, 255)
    )
    for ($i = 0; $i -lt $presets.Count; $i++) {
        $p = $presets[$i]
        $btn = New-Object System.Windows.Forms.Button
        $btn.Text = $p[0]
        $btn.Size = New-Object System.Drawing.Size(83, 30)
        $btn.Location = New-Object System.Drawing.Point((20 + ($i % 4) * 87), (142 + [math]::Floor($i / 4) * 34))
        $btn.FlatStyle = 'Flat'
        $btn.BackColor = [System.Drawing.Color]::FromArgb($p[1], $p[2], $p[3])
        # black text on light colours, white text on dark ones
        if (($p[1] * 0.299 + $p[2] * 0.587 + $p[3] * 0.114) -gt 130) { $btn.ForeColor = 'Black' } else { $btn.ForeColor = 'White' }
        $btn.Add_Click({
            param($sender, $e)
            $preview.BackColor = $sender.BackColor
            Set-Light $sender.BackColor.R $sender.BackColor.G $sender.BackColor.B
        })
        $form.Controls.Add($btn)
    }

    # ================= Dark gaming theme =================
    Add-Type -Namespace Ui -Name Native -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("dwmapi.dll")]
public static extern int DwmSetWindowAttribute(System.IntPtr h, int attr, ref int value, int size);
[System.Runtime.InteropServices.DllImport("shell32.dll")]
public static extern int SetCurrentProcessExplicitAppUserModelID([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string id);
'@
    [void][Ui.Native]::SetCurrentProcessExplicitAppUserModelID('AllLightControl.App')

    function Rgb($r, $g, $b) { [System.Drawing.Color]::FromArgb($r, $g, $b) }
    $bg = Rgb 11 13 19; $card = Rgb 22 26 37; $text = Rgb 228 232 240; $dim = Rgb 130 140 162

    # Custom icon: a hexagon with a colour sweep and a lightning bolt
    function New-AppIcon {
        $bmp = New-Object System.Drawing.Bitmap(64, 64)
        $gfx = [System.Drawing.Graphics]::FromImage($bmp)
        $gfx.SmoothingMode = 'AntiAlias'
        $hex = [System.Drawing.Point[]]@('32,1', '59,16', '59,48', '32,63', '5,48', '5,16' | ForEach-Object { $p = $_ -split ','; New-Object System.Drawing.Point([int]$p[0], [int]$p[1]) })
        $sweep = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point(0, 0)), (New-Object System.Drawing.Point(64, 64)), (Rgb 0 230 255), (Rgb 255 0 150))
        $gfx.FillPolygon($sweep, $hex)
        $inner = New-Object System.Drawing.SolidBrush($bg)
        $gfx.TranslateTransform(32, 32); $gfx.ScaleTransform(0.78, 0.78); $gfx.TranslateTransform(-32, -32)
        $gfx.FillPolygon($inner, $hex)
        $bolt = [System.Drawing.Point[]]@('37,8', '17,36', '29,36', '25,57', '48,26', '35,26' | ForEach-Object { $p = $_ -split ','; New-Object System.Drawing.Point([int]$p[0], [int]$p[1]) })
        $gfx.FillPolygon($sweep, $bolt)
        $gfx.Dispose()
        return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
    }
    $appIcon = New-AppIcon
    $form.Icon = $appIcon

    $form.BackColor = $bg
    $form.ForeColor = $text
    $form.Font = New-Object System.Drawing.Font('Bahnschrift', 9)
    $form.AutoScaleMode = 'None'

    # Header banner above everything else
    foreach ($ctl in $form.Controls) { $ctl.Top += 56 }
    $form.Height += 56
    $header = New-Object System.Windows.Forms.Panel
    $header.Size = New-Object System.Drawing.Size(400, 56)
    $titleFont = New-Object System.Drawing.Font('Bahnschrift', 17, [System.Drawing.FontStyle]::Bold)
    $header.Add_Paint({
        param($s, $e)
        $e.Graphics.DrawIcon($appIcon, (New-Object System.Drawing.Rectangle(20, 10, 36, 36)))
        $brush = New-Object System.Drawing.SolidBrush($text)
        $e.Graphics.DrawString('ALL LIGHT CONTROL', $titleFont, $brush, 66, 14)
        $line = New-Object System.Drawing.SolidBrush($script:accent)
        $e.Graphics.FillRectangle($line, 20, 52, 345, 3)
        $brush.Dispose(); $line.Dispose()
    })
    $form.Controls.Add($header)

    foreach ($ctl in $form.Controls) {
        if ($ctl -is [System.Windows.Forms.Button]) {
            $ctl.FlatStyle = 'Flat'
            $ctl.Cursor = 'Hand'
            $ctl.Text = $ctl.Text.ToUpper()
            if ($ctl.Width -gt 100) { $ctl.BackColor = $card; $ctl.ForeColor = $text }
            else { $ctl.FlatAppearance.BorderSize = 0; $ctl.Font = New-Object System.Drawing.Font('Bahnschrift', 8) }
        }
    }
    $combo.FlatStyle = 'Flat'; $combo.BackColor = $card; $combo.ForeColor = $text
    $fix.BackColor = $bg
    $cycle.FlatStyle = 'Flat'; $cycle.BackColor = $card; $cycle.ForeColor = $text
    $hint.ForeColor = $dim
    $logBox.BackColor = $card; $logBox.ForeColor = Rgb 90 255 170; $logBox.BorderStyle = 'None'
    $logBox.Font = New-Object System.Drawing.Font('Consolas', 8.5)
    $preview.BorderStyle = 'None'

    # Accent follows the chosen colour
    function Update-Accent {
        $c = $preview.BackColor
        $script:accent = if (($c.R + $c.G + $c.B) -lt 120) { $dim } else { $c }
        foreach ($b in @($pick, $reapply, $off)) { $b.FlatAppearance.BorderColor = $script:accent }
        $status.ForeColor = $script:accent
        $header.Invalidate()
    }
    $preview.Add_BackColorChanged({ Update-Accent })
    Update-Accent
    $form.Add_HandleCreated({
        $on = 1
        [void][Ui.Native]::DwmSetWindowAttribute($form.Handle, 20, [ref]$on, 4)
    })

    # ================= Tray icon =================
    $script:exiting = $false
    $tray = New-Object System.Windows.Forms.NotifyIcon
    $tray.Icon = $appIcon
    $tray.Text = 'All Light Control'
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $openItem = $menu.Items.Add('Open')
    $autoItem = $menu.Items.Add('Start with Windows')
    $exitItem = $menu.Items.Add('Exit')
    $tray.ContextMenuStrip = $menu
    $tray.Visible = $true

    function Show-Window {
        $form.Show()
        $form.WindowState = 'Normal'
        $form.Activate()
    }
    $openItem.Add_Click({ Show-Window })
    $tray.Add_MouseClick({ param($s, $e) if ($e.Button -eq 'Left') { Show-Window } })
    $autoItem.Add_Click({
        if ($autoItem.Checked) { Unregister-ScheduledTask -TaskName $taskName -Confirm:$false }
        else { Enable-Autostart }
        $autoItem.Checked = -not $autoItem.Checked
    })
    $exitItem.Add_Click({
        $script:exiting = $true
        $form.Close()
        [System.Windows.Forms.Application]::ExitThread()
    })
    $form.Add_FormClosing({
        param($s, $e)
        if (-not $script:exiting -and $e.CloseReason -eq 'UserClosing') {
            $e.Cancel = $true
            $form.Hide()
        }
    })

    $wake = New-Object System.Windows.Forms.Timer
    $wake.Interval = 8000
    $wake.Add_Tick({
        $wake.Stop()
        try {
            foreach ($d in $rgbDevices) { Send-Rgb $d.Id 1100 @() }
            $styled.Clear()
            Restore-Light
        } catch { $status.Text = "Could not restore after sleep: $($_.Exception.Message)" }
    })
    $form.Add_Suspending({ $wake.Stop(); Set-SleepOff })
    $form.Add_Resumed({ $wake.Stop(); $wake.Start() })

    $showTimer = New-Object System.Windows.Forms.Timer
    $showTimer.Interval = 500
    $showTimer.Add_Tick({ if ($showEvent.WaitOne(0)) { Show-Window } })
    $showTimer.Start()

    function Restore-Light {
        if (-not (Test-Path -LiteralPath $settingsFile)) { return }
        $v = [int[]]((Get-Content -LiteralPath $settingsFile -TotalCount 1) -split ',')
        $fix.Value = $v[3]
        if ($v[4] -lt $combo.Items.Count) { $combo.SelectedIndex = $v[4] }
        $preview.BackColor = [System.Drawing.Color]::FromArgb($v[0], $v[1], $v[2])
        Set-Light $v[0] $v[1] $v[2]
    }

    # ---- Autostart: switched on once, at first setup ----
    $done = Join-Path $env:BATDIR 'setup_done.txt'
    $firstRun = -not (Test-Path -LiteralPath $done)
    if ($firstRun) {
        Enable-Autostart
        # The older scripts' OpenRGB autostart would clash with this one
        Unregister-ScheduledTask -TaskName 'OpenRGB Autostart' -Confirm:$false -ErrorAction SilentlyContinue
        'ok' | Set-Content -LiteralPath $done
    }
    $autoItem.Checked = [bool](Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)

    if ($firstRun) {
        # Restart without the console window
        $tray.Dispose()
        if ($rgbClient) { $rgbClient.Close() }
        if ($rgbServer) { Stop-Process -Id $rgbServer.Id -Force -ErrorAction SilentlyContinue }
        [void][ML]::MLAPI_Release()
        $mutex.Dispose()
        Start-Process conhost.exe -ArgumentList ('--headless cmd.exe /c ""{0}" /show"' -f $env:BATFILE)
        exit
    }

    # ---- Auto colour change: remembers its schedule across restarts ----
    $cycleFile = Join-Path $env:BATDIR 'cycle.txt'
    $script:nextPreset = 0
    $script:lastChange = Get-Date
    if (Test-Path -LiteralPath $cycleFile) {
        $v = (Get-Content -LiteralPath $cycleFile -TotalCount 1) -split ','
        $cycle.SelectedIndex = [int]$v[0]
        $script:nextPreset = [int]$v[1]
        $script:lastChange = New-Object DateTime([long]$v[2])
    }
    function Save-Cycle { "$($cycle.SelectedIndex),$($script:nextPreset),$($script:lastChange.Ticks)" | Set-Content -LiteralPath $cycleFile }
    function Reset-Cycle { $script:lastChange = Get-Date; Save-Cycle }
    $cycle.Add_SelectedIndexChanged({ Reset-Cycle })
    $pick.Add_Click({ Reset-Cycle })
    foreach ($ctl in $form.Controls) {
        if ($ctl -is [System.Windows.Forms.Button] -and $ctl.Width -eq 83) { $ctl.Add_Click({ Reset-Cycle }) }
    }

    $cycleTimer = New-Object System.Windows.Forms.Timer
    $cycleTimer.Interval = 30000
    $cycleTimer.Add_Tick({
        $minutes = $cycleMinutes[$cycle.SelectedIndex]
        if ($minutes -eq 0 -or ((Get-Date) - $script:lastChange).TotalMinutes -lt $minutes) { return }
        $c = $preview.BackColor
        if (($c.R + $c.G + $c.B) -eq 0 -or $script:isOff) { return }   # stay off if turned off
        $p = $presets[$script:nextPreset % $presets.Count]
        $script:nextPreset = ($script:nextPreset + 1) % $presets.Count
        $preview.BackColor = [System.Drawing.Color]::FromArgb($p[1], $p[2], $p[3])
        try { Set-Light $p[1] $p[2] $p[3] } catch { $status.Text = "Auto change failed: $($_.Exception.Message)" }
        Reset-Cycle
    })
    $cycleTimer.Start()

    $null = $form.Handle   # needed to hear sleep messages while hidden
    Restore-Light
    if ($env:MODE -ne '/tray') { Show-Window }
    [System.Windows.Forms.Application]::Run()

    $tray.Dispose()
    try { [void][ML]::MLAPI_Release() } catch {}
    if ($rgbClient) { $rgbClient.Close() }
    if ($rgbServer) { Stop-Process -Id $rgbServer.Id -Force -ErrorAction SilentlyContinue }
}
catch {
    [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'All Light Control', 'OK', 'Error')
}
