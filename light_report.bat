@echo off
title Light Report
set "BATDIR=%~dp0"
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -LiteralPath '%~f0' -Raw; Invoke-Expression $c.Substring($c.LastIndexOf('#PS_START#'))"
exit /b

#PS_START#
$report = Join-Path $env:BATDIR 'Light_Report.txt'
function Log($t) { Write-Host $t; Add-Content -LiteralPath $report -Value $t }
Set-Content -LiteralPath $report -Value "Light report $(Get-Date)"

Log "`r`n== PC"
Log "Board: $((Get-CimInstance Win32_BaseBoard).Product)"
Log "Windows: $((Get-CimInstance Win32_OperatingSystem).Caption)"

Log "`r`n== RGB programs running"
Get-Process | Where-Object { $_.Name -match 'MSI|OpenRGB|SignalRGB|iCUE|Polychrome|Mystic|LEDKeeper' } |
    Select-Object -ExpandProperty Name -Unique | ForEach-Object { Log $_ }

Log "`r`n== MSI lighting and fan test"
try {
    $dll = Get-ChildItem -Path (Join-Path $env:BATDIR 'MysticLightSDK') -Recurse -Filter MysticLight_SDK_x64.dll -ErrorAction Stop | Select-Object -First 1
    if (-not $dll) { throw 'MysticLight_SDK_x64.dll not found. Keep this bat next to the MysticLightSDK folder.' }
    $cs = @'
using System;
using System.Runtime.InteropServices;
public static class ML {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    public static extern bool SetDllDirectory(string path);
    [DllImport("MysticLight_SDK_x64.dll")] public static extern int MLAPI_Initialize();
    [DllImport("MysticLight_SDK_x64.dll")] public static extern int MLAPI_Release();
    [DllImport("MysticLight_SDK_x64.dll")] public static extern int MLAPI_GetDeviceInfo(
        [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_BSTR)] out string[] types,
        [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_BSTR)] out string[] counts);
    [DllImport("MysticLight_SDK_x64.dll")] public static extern int MLAPI_GetLedName(
        [MarshalAs(UnmanagedType.BStr)] string type,
        [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_BSTR)] out string[] names);
    [DllImport("MysticLight_SDK_x64.dll")] public static extern int MLAPI_SetLedColor(
        [MarshalAs(UnmanagedType.BStr)] string type, uint index, uint r, uint g, uint b);
    [DllImport("MysticLight_SDK_x64.dll")] public static extern int MLAPI_SetLedStyle(
        [MarshalAs(UnmanagedType.BStr)] string type, uint index, [MarshalAs(UnmanagedType.BStr)] string style);
}
'@
    Add-Type -TypeDefinition $cs
    [void][ML]::SetDllDirectory($dll.DirectoryName)
    $rc = [ML]::MLAPI_Initialize()
    Log "Initialize code: $rc"
    $types = $null; $counts = $null
    $rc = [ML]::MLAPI_GetDeviceInfo([ref]$types, [ref]$counts)
    Log "Device info code: $rc"
    $leds = @()
    for ($d = 0; $d -lt $types.Count; $d++) {
        $names = $null
        [void][ML]::MLAPI_GetLedName($types[$d], [ref]$names)
        Log "$($types[$d]): $($counts[$d]) LEDs [$($names -join ', ')]"
        if ($types[$d] -notmatch 'RAM') {
            for ($i = 0; $i -lt [int]$counts[$d]; $i++) { $leds += ,@($types[$d], $i) }
        }
    }

    foreach ($l in $leds) { [void][ML]::MLAPI_SetLedStyle($l[0], [uint32]$l[1], 'Steady') }
    $tests = @(@('Red', 255, 0, 0), @('Green', 0, 255, 0), @('Blue', 0, 0, 255), @('Cyan', 0, 255, 255))
    foreach ($t in $tests) {
        $codes = foreach ($l in $leds) { [ML]::MLAPI_SetLedColor($l[0], [uint32]$l[1], [uint32]$t[1], [uint32]$t[2], [uint32]$t[3]) }
        $seen = Read-Host "Sent $($t[0]) to the fans. What colour do you SEE on them? Type it and press Enter"
        Log "Sent $($t[0]) - fans show: $seen (codes: $($codes -join ','))"
    }
    [void][ML]::MLAPI_Release()
}
catch { Log "ERROR: $($_.Exception.Message)" }

Log "`r`n== Latest OpenRGB log"
$log = Get-ChildItem "$env:APPDATA\OpenRGB\logs" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
if ($log) { Get-Content $log.FullName -Tail 80 | ForEach-Object { Add-Content -LiteralPath $report -Value $_ } } else { Log 'No log found.' }

Start-Process notepad.exe -ArgumentList "`"$report`""
