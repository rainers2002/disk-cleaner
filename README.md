# Disk Cleaner

Finds what fills your Windows disk and deletes **only what you tick**. Nothing to install: it runs on the
PowerShell and .NET that come with Windows 10 and 11.

[![Disk Cleaner showcase](assets/showcase.webp)](https://github.com/rainers2002/disk-cleaner/releases/download/v1.1/Disk-Cleaner-Showcase.mp4)

*Autoplaying preview — [watch / download the full 1080p showcase video with sound](https://github.com/rainers2002/disk-cleaner/releases/download/v1.1/Disk-Cleaner-Showcase.mp4).*

### App UI
![Disk Cleaner preview](assets/app-preview.png)

## Download
Get **Disk Cleaner.zip** from the [latest release](../../releases/latest), unzip the whole folder and double-click
**`Disk Cleaner.exe`** (or **`Disk Cleaner.cmd`** to launch directly via Windows PowerShell with zero compiled `.exe`). Windows 10 or 11, nothing to install.

## Example: what it flags vs. what it leaves alone

![Flagged vs. deliberately left alone](assets/flagged-vs-protected.png)

| | Flagged (Safe) | Deliberately left alone (Protected) |
|---|---|---|
| **Path** | `C:\Users\Alex\AppData\Local\NVIDIA\DXCache` | `C:\Users\Alex\Projects\my-app\assets\raw-footage.mp4` |
| **Size** | `21.9 GB` | `4.2 GB` |
| **Why** | Compiled GPU shaders that Windows and games rebuild automatically on next launch. | Exceeds the 1 GB large-file threshold, but `Test-DeletePath` in `Engine.ps1` finds `.git` in `my-app` and blocks it (`inside code project`). |
| **What happens** | Shown with its exact path and reason; files in use are skipped, and nothing is deleted until you click **Clean** (or preview with **Test run**). | Blocked automatically and never added to the cleanup list. |

The same protection also blocks Windows system folders, your main user folder roots (`Desktop`, `Documents`, `Downloads`, etc.), anything you add under **Protected folders**, and caches owned by apps that are currently open (`Skipped: close <App> first`).

## Start it
Double-click **`Disk Cleaner.exe`**.
In the app, **Add to desktop** puts a shortcut on your desktop.

1. Pick a drive and press **Scan** (a full C: drive takes 1-3 minutes).
2. Look through the list. Click a row to see what it is, why it is (or isn't) safe, and exactly which files it covers.
3. Tick what you want gone (**Tick everything Safe** is a good start) and press **Clean selected**.
   Tick **Test run** first if you want to see what would be freed without deleting anything.

## Safety labels
| Label | Meaning |
|---|---|
| **Safe** | Caches and temp files that apps and Windows rebuild by themselves. |
| **Probably safe** | Rebuildable, but at a small cost: a re-download, a slower first start, leftovers of old versions. |
| **Your call** | Games, programs, AI models, big files, Recycle Bin items: only you know if you still need them. |

## What it looks for
- **Caches:** graphics shader caches, every browser-style app cache (Chrome, Edge, Brave, Discord, Teams, Spotify, Steam...,
  recognised by what is inside the folder), old temp files, crash dumps.
- **Leftovers:** old app versions left after auto-updates, cached updater installers.
- **Developer:** npm / pip / uv / Yarn / NuGet / Go / Gradle caches, test browsers, `node_modules` and virtual environments of projects.
- **AI models:** Ollama, LM Studio and Hugging Face model caches, plus broken half-finished model downloads.
- **Games:** Steam games with when you last played them, Epic games, leftover Steam folders.
- **Programs:** big installed programs with when you last opened them; uninstalls with the program's own uninstaller.
- **Downloads, duplicates, big files, Recycle Bin** (item by item, never "empty all").
- **Windows** (one admin prompt): Windows Update cleanup, orphaned installer files, crash dumps, update download cache,
  shrinking the hibernation file, Disk Cleanup categories, Windows.old.

## Safety rules it always follows
- Never deletes drive roots, Windows system folders, Program Files, your main user folders (Desktop, Documents, Downloads...) or
  anything inside a code project (a folder containing `.git`), except rebuildable project folders such as `node_modules`.
- **Protected folders...** lets you add folders it must never touch. **Add your own projects there**, because
  a project that is not a git repository is not detected automatically.
- Skips an item while the app that owns it is running ("close X first").
- Removes folders with `rd`, which never follows links into other folders.
- Re-checks Windows Installer's list of used files right before deleting orphaned installer files.
- Every clean is logged to `%LOCALAPPDATA%\DiskCleaner\logs`.

## Give it to someone
Send **`Disk Cleaner.zip`** (or the unzipped folder): `Disk Cleaner.exe` hosts Windows PowerShell directly in-process and runs the readable `DiskCleaner.ps1` / `Engine.ps1` scripts right beside it in the folder (no embedded payloads or temp-folder extraction). Anyone who prefers not to run an unsigned `.exe` can inspect the scripts and double-click **`Disk Cleaner.cmd`** instead.
If Windows SmartScreen says "Windows protected your PC" on `Disk Cleaner.exe`, click **More info > Run anyway**.

## Rebuild the exe after a change
To recompile `Disk Cleaner.exe` from `build\Launcher.cs`, run:
`powershell -ExecutionPolicy Bypass -File build\build-exe.ps1`
(It uses the C# compiler that ships with Windows; nothing to install.)

## Change the look
Use the **Dark mode** switch in the top-right header to toggle between Dark and Light mode (your choice is saved automatically in `%LOCALAPPDATA%\DiskCleaner\settings.json`). Both `LightPalette` and `DarkPalette`, along with all fonts and shapes, live in `Theme.xaml`.

## Verification (v1.2.1 SHA-256 & VirusTotal)
- **VirusTotal (`Disk Cleaner.exe` v1.1)**: [5 / 69](https://www.virustotal.com/gui/file/ccc5bc082de277f9be551b5ffeba211c4b086960f0e560583688a0723ceaff0b/detection) — scan of the v1.1 build of the same in-process `.NET` PowerShell host; Microsoft Defender, CrowdStrike, SentinelOne, Avira, and 60+ other engines reported clean (`0` detections), while 5 generic ML/heuristic engines flagged the unsigned `.NET` host. Prefer zero compiled `.exe`? Double-click **`Disk Cleaner.cmd`** instead — every `.ps1` / `.cs` / `.xaml` file sits openly in the unzipped folder.

| File (v1.2.1) | SHA-256 |
|---|---|
| `Disk Cleaner.exe` | `AAF28400CEB06FC808EF4DDAA0C07D1BCFD75B8740B38D8A5B70E2345AF2551F` |
| `Disk Cleaner.zip` | `7C46DB2A5F8D98FDAD0BB2C46CE172332F2678940F558A3A40E385A5045EB084` |
