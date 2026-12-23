# All Light Control

One script that sets up and controls PC lighting (case, fans, RAM and GPU) on a Windows PC with an MSI motherboard.

## Requirements

- Windows 10 or 11, 64-bit
- MSI motherboard with Mystic Light
- Internet connection for the first run
- Administrator rights

## How to use

1. Put `All_Light_Control.bat` in its own folder.
2. Double-click it and accept the administrator prompt.
3. If MSI Center gets installed, open it, install Mystic Light under Features, turn the lighting on, leave it running and click OK.
4. Pick a colour or press a preset.

If RAM or GPU is not detected, restart the PC and run it again.

## What it installs if missing

- winget
- Microsoft Visual C++ runtime
- MSI Center
- Mystic Light SDK (downloaded into a `MysticLightSDK` folder next to the script)
- PawnIO
- OpenRGB

## Tray, startup and sleep

- Starts with Windows, hidden in the tray
- X hides the window; right-click the tray icon to open, exit or change startup
- Lights turn off on sleep and your last colour returns on wake

If you move the folder, delete `setup_done.txt` and run the script again.

## Controls

- **Device:** all devices or a single one
- **Presets and colour picker:** apply a colour
- **Fan blue fix:** adjust if fans look different from the RAM
- **Change colour every:** cycles through the presets on a timer
- **Turn off:** switches the selected lights off

## Troubleshooting

`light_report.bat` tests the colours on the case lighting and fans and writes `Light_Report.txt`. Run `All_Light_Control.bat` once first so the `MysticLightSDK` folder exists, exit it from the tray, then run the report from the same folder.

The report includes your motherboard, Windows version, running RGB programs and the OpenRGB log. Check it for personal details, such as your Windows username, before sharing.

## Warning

The script runs as administrator, downloads and installs software, sets MSI services to start automatically, closes any running OpenRGB, creates a startup task and removes an older "OpenRGB Autostart" task. Read it before running. Use at your own risk.
