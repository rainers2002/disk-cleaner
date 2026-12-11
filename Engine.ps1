<#
  Engine.ps1 - Disk Cleaner's rules and safe cleanup. Dot-source it; it has no UI.
  Invoke-Scan     -> scans a drive and returns the space map plus cleanup candidates
  Invoke-Cleanup  -> deletes/uninstalls the selected candidates (admin ones in one elevated batch)
#>
$script:EngineDir = $PSScriptRoot
if (-not ('DiskCleaner.Scanner' -as [type])) {
  Add-Type -TypeDefinition (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'FastScan.cs')) -Language CSharp
}
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:Now = Get-Date
$script:LocalLow = Join-Path $env:USERPROFILE 'AppData\LocalLow'
$script:DataDir = Join-Path $env:LOCALAPPDATA 'DiskCleaner'
try { New-Item -ItemType Directory -Force -Path $script:DataDir -ErrorAction Stop | Out-Null } catch {}

# ======================================================================= settings
function Get-Settings {
  $f = Join-Path $script:DataDir 'settings.json'
  $s = [pscustomobject]@{ Protected = @(); MinMB = 50; BigFileMinGB = 1; DuplicateMinMB = 50; Theme = 'Dark' }
  try {
    if (Test-Path -LiteralPath $f) {
      $j = Get-Content -Raw -LiteralPath $f | ConvertFrom-Json
      foreach ($p in $j.PSObject.Properties) { $s | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force }
    }
  } catch {}
  $s.Protected = @($s.Protected | Where-Object { $_ })
  $s.Theme = if ($s.Theme -eq 'Light') { 'Light' } else { 'Dark' }
  $s
}
function Save-Settings($s) { $s | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $script:DataDir 'settings.json') -Encoding UTF8 }

# ======================================================================= helpers
function Format-Size([long]$b) { [DiskCleaner.Candidate]::Fmt($b) }
function Get-Days([datetime]$t) { if ($t -eq [datetime]::MinValue) { 99999 } else { [int]($script:Now - $t).TotalDays } }
function Format-Ago([datetime]$t) {
  if ($t -eq [datetime]::MinValue -or $t.Year -lt 1990) { return '' }
  $d = Get-Days $t
  if ($d -lt 1) { 'today' } elseif ($d -lt 60) { "$d days ago" } elseif ($d -lt 730) { "$([int]($d/30)) months ago" } else { "$([math]::Round($d/365,1)) years ago" }
}
function Test-IsAdmin { ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
function Get-DownloadsFolder {
  try { $p = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path; if ($p) { return $p } } catch {}
  Join-Path $env:USERPROFILE 'Downloads'
}

$script:CandId = 0
function New-Candidate {
  param([string]$Category, [string]$Title, [string[]]$Paths, [long]$Bytes, [string]$Safety, [string]$Action,
        [switch]$Admin, [string[]]$Close = @(), [string]$AppRoot = '', [string]$LastUsed = '', [string]$Reason = '',
        [string]$Command = '', [switch]$AllowInProject)
  $script:CandId++
  $c = New-Object DiskCleaner.Candidate
  $c.Id = $script:CandId; $c.Category = $Category; $c.Title = $Title; $c.Paths = @($Paths); $c.Bytes = $Bytes
  $c.Safety = $Safety; $c.Action = $Action; $c.Admin = [bool]$Admin; $c.Close = @($Close); $c.AppRoot = $AppRoot
  $c.LastUsed = $LastUsed; $c.Reason = $Reason; $c.Command = $Command; $c.AllowInProject = [bool]$AllowInProject
  $c
}

# ======================================================================= safety guards
# Folders that must never be deleted themselves (things inside them may be).
function Get-ProtectedRoots {
  $r = New-Object System.Collections.Generic.List[string]
  foreach ($d in [IO.DriveInfo]::GetDrives()) { $r.Add($d.RootDirectory.FullName) }
  foreach ($p in @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:PUBLIC, (Split-Path $env:USERPROFILE),
                   $env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA, $script:LocalLow, $env:TEMP, $env:OneDrive, $env:OneDriveCommercial,
                   (Get-DownloadsFolder))) { if ($p) { $r.Add($p) } }
  foreach ($sf in 'Desktop', 'MyDocuments', 'MyPictures', 'MyMusic', 'MyVideos', 'Favorites', 'StartMenu', 'Templates') {
    $p = [Environment]::GetFolderPath($sf); if ($p) { $r.Add($p) }
  }
  $r | ForEach-Object { $_.TrimEnd('\').ToLowerInvariant() } | Select-Object -Unique
}
# Places nothing may be deleted from, except by the dedicated Windows actions.
function Get-NoGoZones {
  $w = $env:windir
  $z = @("$w\System32", "$w\SysWOW64", "$w\WinSxS", "$w\servicing", "$w\assembly", "$w\Microsoft.NET", "$w\Fonts", "$w\Boot",
         "$w\Installer", "$w\SystemApps", "$w\Containers", "$env:ProgramFiles\WindowsApps",
         "$env:LOCALAPPDATA\Claude-Data", "$env:APPDATA\Claude", "$env:LOCALAPPDATA\AnthropicClaude", "$env:USERPROFILE\.claude",
         $script:EngineDir, $script:DataDir)
  $z += @((Get-Settings).Protected)
  $z | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\').ToLowerInvariant() }
}
$script:ProtectedRoots = $null; $script:NoGo = $null
function Reset-Guards { $script:ProtectedRoots = @(Get-ProtectedRoots); $script:NoGo = @(Get-NoGoZones) }

# Returns $null when the path may be deleted, otherwise the reason it may not.
function Test-DeletePath([string]$Path, [switch]$AllowInProject) {
  if (-not $script:NoGo) { Reset-Guards }
  if (-not $Path -or $Path -notmatch '^[A-Za-z]:\\') { return 'not an absolute path' }
  $l = $Path.TrimEnd('\').ToLowerInvariant()
  if ($l.Split('\').Count -lt 3) { return 'top-level folder' }
  if ($script:ProtectedRoots -contains $l) { return 'protected main folder' }
  foreach ($z in $script:NoGo) { if ($l -eq $z -or $l.StartsWith($z + '\')) { return "inside protected area $z" } }
  if (-not $AllowInProject) {
    # Never touch files inside a code project (a folder that has .git in it), unless the rule is a rebuildable artifact.
    $d = Split-Path $Path
    while ($d -and $d.Length -gt 3) {
      if (Test-Path -LiteralPath (Join-Path $d '.git')) { return "inside code project $d" }
      $d = Split-Path $d
    }
  }
  $null
}

# Processes that block a candidate: named ones, or any process running from inside its app folder.
function Get-Blockers($c) {
  $names = @($c.Close | Where-Object { $_ })
  $b = @()
  if ($names) { $b += @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $names -contains $_.ProcessName } | ForEach-Object ProcessName) }
  if ($c.AppRoot) {
    $root = $c.AppRoot.TrimEnd('\') + '\'
    $b += @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object ProcessName)
  }
  @($b | Select-Object -Unique)
}

# ======================================================================= detectors
# Each returns DiskCleaner.Candidate objects. $S = scan result, $Set = settings.

function Find-GpuCaches($S, $Set) {
  $drv = $S.Root.Substring(0, 2)
  $paths = @("$env:LOCALAPPDATA\NVIDIA\DXCache", "$env:LOCALAPPDATA\NVIDIA\GLCache", "$script:LocalLow\NVIDIA\DXCache",
             "$script:LocalLow\NVIDIA\PerDriverVersion\DXCache", "$env:LOCALAPPDATA\D3DSCache", "$env:LOCALAPPDATA\AMD\DxCache",
             "$env:LOCALAPPDATA\AMD\DxcCache", "$env:LOCALAPPDATA\AMD\GLCache", "$script:LocalLow\Intel\ShaderCache", "$env:LOCALAPPDATA\Intel\ShaderCache") |
           Where-Object { $_.StartsWith($drv, [StringComparison]::OrdinalIgnoreCase) }
  $hit = @($paths | Where-Object { $S.SizeOf($_) -gt 0 })
  $sum = ($hit | ForEach-Object { $S.SizeOf($_) } | Measure-Object -Sum).Sum
  if ($sum -ge $Set.MinMB * 1MB) {
    New-Candidate 'Caches' 'Graphics shader caches (NVIDIA / AMD / Intel / DirectX)' $hit $sum 'safe' 'DeleteContents' `
      -Reason 'Compiled shaders that games and apps rebuild by themselves. The first launch of a game afterwards may stutter for a moment. Files in use are skipped.'
  }
}

# Chromium / Electron / CEF caches, recognised by what is inside them, whatever app they belong to.
function Find-AppCaches($S, $Set) {
  $names = 'Cache', 'Code Cache', 'GPUCache', 'GrShaderCache', 'ShaderCache', 'DawnCache', 'DawnGraphiteCache', 'DawnWebGPUCache', 'component_crx_cache', 'CacheStorage', 'htmlcache'
  $roots = @($env:LOCALAPPDATA, $env:APPDATA, $script:LocalLow) | ForEach-Object { $_.TrimEnd('\') + '\' }
  $siblingMarks = 'Code Cache', 'GPUCache', 'Local Storage', 'Network', 'Cache', 'Session Storage'
  $found = foreach ($n in $S.FindByName($names)) {
    $p = $n.Path
    if (-not ($roots | Where-Object { $p.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) })) { continue }
    if ($p -match '\\node_modules\\|\\Spotify\\Data\b') { continue }
    $parent = Split-Path $p
    $sibs = @($S.Children($parent) | ForEach-Object Name)
    $kids = @($S.ChildrenOf($n) | ForEach-Object Name)
    $ok = switch ($n.Name) {
      'Cache'        { ($kids -contains 'Cache_Data') -or [bool]($sibs | Where-Object { $_ -in 'Code Cache', 'GPUCache', 'Local Storage', 'Network' }) }
      'Code Cache'   { ($kids -contains 'js') -or ($kids -contains 'wasm') }
      'CacheStorage' { (Split-Path $parent -Leaf) -eq 'Service Worker' }
      'htmlcache'    { (Split-Path $parent -Leaf) -eq 'Steam' }
      default        { [bool]($sibs | Where-Object { $_ -in $siblingMarks -and $_ -ne $n.Name }) }
    }
    if ($ok -and $n.Total -gt 0 -and -not (Test-DeletePath $p)) { $n }
  }
  # Drop caches nested inside another found cache, then group by app.
  $found = @($found | Sort-Object { $_.Path.Length })
  $kept = New-Object System.Collections.Generic.List[object]
  foreach ($n in $found) { if (-not ($kept | Where-Object { $n.Path.StartsWith($_.Path + '\', [StringComparison]::OrdinalIgnoreCase) })) { $kept.Add($n) } }
  $known = @{ 'bravesoftware' = 'brave'; 'google\chrome' = 'chrome'; 'microsoft\edge' = 'msedge'; 'discord' = 'Discord'; 'spotify' = 'Spotify'
              'microsoft\olk' = 'olk'; 'steam' = 'steam'; 'epicgameslauncher' = 'EpicGamesLauncher'; 'code' = 'Code'; 'opera software' = 'opera'
              'vivaldi' = 'vivaldi'; 'slack' = 'slack'; 'microsoft\teams' = 'Teams' }
  $groups = $kept | Group-Object {
    $p = $_.Path
    $base = ($roots | Where-Object { $p.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1)
    $segs = $p.Substring($base.Length).Split('\')
    $take = if ($segs[0] -in 'Google', 'Microsoft', 'Packages', 'Programs', 'Mozilla') { 2 } else { 1 }
    $base + (($segs | Select-Object -First $take) -join '\')
  }
  foreach ($g in $groups) {
    $sum = ($g.Group | Measure-Object -Property Total -Sum).Sum
    if ($sum -lt $Set.MinMB * 1MB) { continue }
    $appRoot = $g.Name
    $key = ($appRoot -replace '^.*?AppData\\(Local|Roaming|LocalLow)\\', '').ToLowerInvariant()
    $name = Split-Path $appRoot -Leaf
    if ($key -like 'packages\*') {
      $name = ($name -split '_')[0] -replace '^[^.]+\.', ''
      $friendly = @{ 'Client.CBS' = 'Windows Start & Search'; 'Client.WebExperience' = 'Windows Widgets'; 'GamingApp' = 'Xbox app'; 'MicrosoftOfficeHub' = 'Microsoft 365 app'
                     'SpotifyMusic' = 'Spotify'; 'WindowsTerminal' = 'Windows Terminal'; 'Windows.Photos' = 'Photos' }
      if ($friendly[$name]) { $name = $friendly[$name] }
    }
    $close = @(); foreach ($k in $known.Keys) { if ($key -eq $k -or $key.StartsWith($k + '\') -or $key -like "packages\*$k*") { $close += $known[$k] } }
    New-Candidate 'Caches' "$name - web/app cache" @($g.Group | ForEach-Object Path) $sum 'safe' 'DeleteContents' -Close $close -AppRoot $appRoot `
      -LastUsed (Format-Ago (($g.Group | Measure-Object -Property Newest -Maximum).Maximum)) `
      -Reason "Browser-style cache folders ($($g.Count)) that the app downloads again as needed. Logins, history and settings are not touched. The app must be closed."
  }
}

function Find-TempAndDumps($S, $Set) {
  $drv = $S.Root.Substring(0, 2)
  $cut = $script:Now.AddDays(-7)
  if ($env:TEMP -and $env:TEMP.StartsWith($drv, [StringComparison]::OrdinalIgnoreCase)) {
    $old = foreach ($it in Get-ChildItem -LiteralPath $env:TEMP -Force -ErrorAction SilentlyContinue) {
      if ($it.Name -in 'claude') { continue }
      if ($it.PSIsContainer) { $n = $S.Find($it.FullName); $newest = if ($n) { $n.Newest } else { $it.LastWriteTime }; $size = if ($n) { $n.Total } else { 0 } }
      else { $newest = $it.LastWriteTime; $size = $it.Length }
      if ($newest -lt $cut -and $it.LastWriteTime -lt $cut) { [pscustomobject]@{ Path = $it.FullName; Size = $size } }
    }
    $sum = ($old | Measure-Object -Property Size -Sum).Sum
    if ($sum -ge 20MB) {
      New-Candidate 'Caches' 'Temporary files older than 7 days' @($old | ForEach-Object Path) $sum 'safe' 'DeletePaths' `
        -Reason 'Leftovers in your Temp folder that nothing has touched for a week. Anything in use is skipped.'
    }
  }
  foreach ($d in @(@("$env:LOCALAPPDATA\CrashDumps", 'App crash dumps'), @("$env:LOCALAPPDATA\Microsoft\Windows\WER", 'Windows error reports (yours)'))) {
    if (-not $d[0].StartsWith($drv, [StringComparison]::OrdinalIgnoreCase)) { continue }
    $sz = $S.SizeOf($d[0])
    if ($sz -ge 20MB) { New-Candidate 'Caches' $d[1] @($d[0]) $sz 'safe' 'DeleteContents' -Reason 'Crash reports kept for troubleshooting. Safe to delete unless you are sending them to a developer.' }
  }
}

function Find-PackageCaches($S, $Set) {
  $drv = $S.Root.Substring(0, 2)
  $rules = @(
    @("$env:LOCALAPPDATA\npm-cache", 'npm download cache', 'safe', 'npm downloads packages again when a project needs them.'),
    @("$env:LOCALAPPDATA\pip\cache", 'pip download cache', 'safe', 'pip downloads packages again when needed.'),
    @("$env:LOCALAPPDATA\uv\cache", 'uv download cache', 'safe', 'uv downloads packages again when needed.'),
    @("$env:LOCALAPPDATA\Yarn\Cache", 'Yarn download cache', 'safe', 'Yarn downloads packages again when needed.'),
    @("$env:LOCALAPPDATA\NuGet\v3-cache", 'NuGet HTTP cache', 'safe', 'NuGet downloads packages again when needed.'),
    @("$env:LOCALAPPDATA\go-build", 'Go build cache', 'safe', 'Go rebuilds it on the next build.'),
    @("$env:USERPROFILE\.gradle\caches", 'Gradle caches', 'likely', 'Android/Java builds download these again (the next build is slower).'),
    @("$env:USERPROFILE\.cache\puppeteer", 'Puppeteer test browsers', 'likely', 'Downloaded again with "npx puppeteer browsers install".'),
    @("$env:LOCALAPPDATA\ms-playwright", 'Playwright test browsers', 'likely', 'Downloaded again with "npx playwright install".')
  )
  foreach ($r in $rules) {
    if (-not $r[0].StartsWith($drv, [StringComparison]::OrdinalIgnoreCase)) { continue }
    $sz = $S.SizeOf($r[0])
    if ($sz -ge $Set.MinMB * 1MB) { New-Candidate 'Developer' $r[1] @($r[0]) $sz $r[2] 'DeleteContents' -Reason $r[3] }
  }
}

# Apps that auto-update into app-x.y.z folders (Discord, Gemini, Slack, ...) keep old versions around.
function Find-AppLeftovers($S, $Set) {
  if (-not $env:LOCALAPPDATA.StartsWith($S.Root.Substring(0, 2), [StringComparison]::OrdinalIgnoreCase)) { return }
  foreach ($app in $S.Children($env:LOCALAPPDATA)) {
    $vers = @($S.ChildrenOf($app) | Where-Object { $_.Name -match '^app-(\d+(\.\d+)*)$' })
    if ($vers.Count -ge 2) {
      $sorted = @($vers | Sort-Object { try { [version]($_.Name.Substring(4)) } catch { [version]'0.0' } })
      foreach ($o in ($sorted | Select-Object -First ($sorted.Count - 1))) {
        if ($o.Total -ge 20MB) {
          New-Candidate 'Leftovers' "$($app.Name): old version $($o.Name.Substring(4))" @($o.Path) $o.Total 'likely' 'DeleteFolder' -AppRoot $o.Path `
            -LastUsed (Format-Ago $o.Newest) -Reason "The app runs from its newest folder ($($sorted[-1].Name)); this older copy is left over from an update."
        }
      }
      $pkgs = $S.Find((Join-Path $app.Path 'packages'))
      if ($pkgs) {
        $newest = $sorted[-1].Name.Substring(4)
        $old = @(Get-ChildItem -LiteralPath $pkgs.Path -Filter *.nupkg -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike "*$newest*" })
        $sum = ($old | Measure-Object Length -Sum).Sum
        if ($sum -ge 20MB) { New-Candidate 'Leftovers' "$($app.Name): old update packages" @($old | ForEach-Object FullName) $sum 'likely' 'DeleteFiles' -Reason 'Update packages for versions that are no longer installed.' }
      }
    }
    if ($app.Name -like '*-updater') {
      $inst = Join-Path $app.Path 'installer.exe'
      if (Test-Path -LiteralPath $inst) {
        $len = (Get-Item -LiteralPath $inst -Force).Length
        if ($len -ge 20MB) { New-Candidate 'Leftovers' "$($app.Name -replace '-updater$', ''): cached installer" @($inst) $len 'likely' 'DeleteFiles' -Reason 'A copy of an installer the updater already ran. The next update downloads a full installer again. (A "pending" update next to it is kept.)' }
      }
    }
  }
}

function Find-DevArtifacts($S, $Set) {
  foreach ($n in $S.FindByName(@('node_modules', '.venv', 'venv'))) {
    $p = $n.Path
    if ($n.Total -lt $Set.MinMB * 1MB) { continue }
    if ($p -match '\\node_modules\\.+' -or $p.StartsWith($env:APPDATA, [StringComparison]::OrdinalIgnoreCase) -or $p.StartsWith($env:LOCALAPPDATA, [StringComparison]::OrdinalIgnoreCase)) { continue }
    $proj = Split-Path $p
    $marker = if ($n.Name -eq 'node_modules') { Join-Path $proj 'package.json' } else { Join-Path $p 'pyvenv.cfg' }
    if (-not (Test-Path -LiteralPath $marker)) { continue }
    $touched = @($S.Children($proj) | Where-Object { $_.Path -ne $p } | ForEach-Object Newest) + @((Get-Item -LiteralPath $marker).LastWriteTime)
    $last = ($touched | Measure-Object -Maximum).Maximum
    $days = Get-Days $last
    $safety = if ($days -gt 90) { 'likely' } else { 'review' }
    $how = if ($n.Name -eq 'node_modules') { 'npm install' } else { 'recreate the virtual environment' }
    New-Candidate 'Developer' "$(Split-Path $proj -Leaf): $($n.Name)" @($p) $n.Total $safety 'DeleteFolder' -AllowInProject -LastUsed "project changed $(Format-Ago $last)" `
      -Reason "Rebuildable dependencies of the project in $proj. Restore them with $how."
  }
}

function Find-AiModels($S, $Set) {
  $drv = $S.Root.Substring(0, 2)
  $ol = "$env:USERPROFILE\.ollama\models"
  if ($ol.StartsWith($drv, [StringComparison]::OrdinalIgnoreCase)) {
    $sz = $S.SizeOf($ol)
    if ($sz -ge $Set.MinMB * 1MB) { New-Candidate 'AI models' 'Ollama models (all)' @($ol) $sz 'review' 'DeleteFolder' -Close @('ollama', 'ollama app') -Reason 'Every model downloaded with Ollama. To remove just one, use "ollama rm <name>" instead. Models can be downloaded again.' }
  }
  $lms = "$env:USERPROFILE\.lmstudio\models"
  if ($lms.StartsWith($drv, [StringComparison]::OrdinalIgnoreCase)) {
    foreach ($pub in $S.Children($lms)) {
      foreach ($m in $S.ChildrenOf($pub)) {
        if ($m.Total -ge $Set.MinMB * 1MB) { New-Candidate 'AI models' "LM Studio model: $($m.Name)" @($m.Path) $m.Total 'review' 'DeleteFolder' -Close @('LM Studio') -LastUsed (Format-Ago $m.Newest) -Reason 'A local AI model. It can be downloaded again in LM Studio.' }
      }
    }
  }
  # Hugging Face style caches (models--org--name), wherever an app keeps them.
  foreach ($hub in $S.FindByName(@('hub', 'hf_cache'))) {
    foreach ($m in @($S.ChildrenOf($hub) | Where-Object { $_.Name -like 'models--*' })) {
      $parts = @(Get-ChildItem -LiteralPath (Join-Path $m.Path 'blobs') -Filter *.part -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $script:Now.AddDays(-1) })
      $psum = ($parts | Measure-Object Length -Sum).Sum
      if ($psum -ge 20MB) { New-Candidate 'AI models' "Broken model download: $($m.Name -replace '^models--', '' -replace '--', '/')" @($parts | ForEach-Object FullName) $psum 'likely' 'DeleteFiles' -Reason 'Half-finished downloads (.part files) that stopped more than a day ago. The app downloads them again if needed.' }
      if ($m.Total - $psum -ge $Set.MinMB * 1MB) { New-Candidate 'AI models' "Model: $($m.Name -replace '^models--', '' -replace '--', '/')" @($m.Path) ($m.Total - $psum) 'review' 'DeleteFolder' -LastUsed (Format-Ago $m.Newest) -Reason "An AI model cached in $(Split-Path $hub.Path). The app that uses it downloads it again if needed." }
    }
  }
}

# ---------------------------------------------------------------- games
function ConvertFrom-Vdf([string]$Text) {
  $root = @{}; $stack = New-Object System.Collections.Stack; $cur = $root; $key = $null
  foreach ($m in [regex]::Matches($Text, '"((?:[^"\\]|\\.)*)"|([{}])')) {
    if ($m.Groups[2].Success) {
      if ($m.Value -eq '{') { $new = @{}; if ($null -ne $key) { $cur[$key] = $new }; $stack.Push($cur); $cur = $new; $key = $null }
      else { if ($stack.Count) { $cur = $stack.Pop() }; $key = $null }
    } else { $s = $m.Groups[1].Value; if ($null -eq $key) { $key = $s } else { $cur[$key] = $s; $key = $null } }
  }
  $root
}
function Find-Games($S, $Set) {
  $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
  if ($steam) {
    $steam = $steam -replace '/', '\'
    $played = @{}
    foreach ($cfg in Get-ChildItem -Path "$steam\userdata\*\config\localconfig.vdf" -ErrorAction SilentlyContinue) {
      try {
        $apps = (ConvertFrom-Vdf (Get-Content -Raw -LiteralPath $cfg.FullName))['UserLocalConfigStore']['Software']['Valve']['Steam']['apps']
        foreach ($id in @($apps.Keys)) { if ($apps[$id] -isnot [hashtable]) { continue }; $lp = $apps[$id]['LastPlayed']; if ($lp) { $t = [DateTimeOffset]::FromUnixTimeSeconds([long]$lp).LocalDateTime; if (-not $played[$id] -or $t -gt $played[$id]) { $played[$id] = $t } } }
      } catch {}
    }
    $libs = @("$steam")
    try { $lf = ConvertFrom-Vdf (Get-Content -Raw -LiteralPath "$steam\steamapps\libraryfolders.vdf"); foreach ($v in $lf['libraryfolders'].Values) { if ($v['path']) { $libs += ($v['path'] -replace '\\\\', '\') } } } catch {}
    foreach ($lib in ($libs | ForEach-Object { $_.TrimEnd('\') } | Sort-Object -Unique)) {   # Sort -Unique ignores case; Select -Unique does not
      if (-not [IO.Directory]::Exists($lib)) { continue }      # e.g. a library on an unplugged external drive
      if (-not $lib.StartsWith($S.Root.Substring(0, 2), [StringComparison]::OrdinalIgnoreCase)) { continue }   # other drive: not this scan's space
      $common = [IO.Path]::Combine($lib, 'steamapps\common')
      $known = @()
      foreach ($mf in Get-ChildItem -Path "$lib\steamapps\appmanifest_*.acf" -ErrorAction SilentlyContinue) {
        try { $a = (ConvertFrom-Vdf (Get-Content -Raw -LiteralPath $mf.FullName))['AppState'] } catch { continue }
        if (-not $a) { continue }
        $dir = [IO.Path]::Combine($common, $a['installdir']); $known += $a['installdir']
        $sz = $S.SizeOf($dir); if ($sz -lt 0) { $sz = [long]$a['SizeOnDisk'] }
        if ($sz -lt 300MB -or $a['appid'] -eq '228980') { continue }   # 228980 = Steamworks redistributables
        $lp = $played[$a['appid']]
        $last = if ($lp) { "played $(Format-Ago $lp)" } else { 'never played (or unknown)' }
        New-Candidate 'Games' "$($a['name']) (Steam)" @($dir) $sz 'review' 'Uninstall' -Command "steam://uninstall/$($a['appid'])" -LastUsed $last `
          -Reason 'Uninstalls through Steam (Steam asks you to confirm). Steam Cloud usually keeps your saves; you can reinstall anytime.'
      }
      foreach ($d in $S.Children($common)) {
        if ($known -notcontains $d.Name -and $d.Total -ge $Set.MinMB * 1MB) {
          New-Candidate 'Games' "Leftover Steam folder: $($d.Name)" @($d.Path) $d.Total 'likely' 'DeleteFolder' -Close @('steam') -LastUsed (Format-Ago $d.Newest) -Reason 'This folder belongs to no installed Steam game (a leftover of an uninstall). Check it holds no saves you want.'
        }
      }
    }
  }
  foreach ($item in Get-ChildItem -Path "$env:ProgramData\Epic\EpicGamesLauncher\Data\Manifests\*.item" -ErrorAction SilentlyContinue) {
    try { $j = Get-Content -Raw -LiteralPath $item.FullName | ConvertFrom-Json } catch { continue }
    if (-not $j.InstallLocation -or -not [IO.Directory]::Exists($j.InstallLocation) -or
        -not "$($j.InstallLocation)".StartsWith($S.Root.Substring(0, 2), [StringComparison]::OrdinalIgnoreCase)) { continue }
    $n = $S.Find($j.InstallLocation)
    $sz = if ($n) { $n.Total } else { [long]$j.InstallSize }
    if ($sz -lt 300MB) { continue }
    $newest = if ($n) { $n.Newest } else { [datetime]::MinValue }
    New-Candidate 'Games' "$($j.DisplayName) (Epic)" @($j.InstallLocation) $sz 'review' 'Manual' -LastUsed "files changed $(Format-Ago $newest)" `
      -Reason 'Uninstall it in the Epic Games Launcher: Library > right-click the game > Uninstall. (Epic has no command for this.)'
  }
}

# ---------------------------------------------------------------- programs
function Get-UserAssistMap {
  $map = @{}
  $kf = @{ '{6D809377-6AF0-444B-8957-A3773F02200E}' = $env:ProgramFiles; '{7C5A40EF-A0FB-4BFC-874A-C0F2E0B9FA8E}' = ${env:ProgramFiles(x86)}
           '{F38BF404-1D43-42F2-9305-67DE0B28FC23}' = $env:windir; '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}' = "$env:windir\System32" }
  foreach ($g in Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\UserAssist' -ErrorAction SilentlyContinue) {
    $k = Get-Item -LiteralPath "$($g.PSPath)\Count" -ErrorAction SilentlyContinue
    if (-not $k) { continue }
    foreach ($v in $k.GetValueNames()) {
      $chars = foreach ($ch in $v.ToCharArray()) { $c = [int]$ch; if ($c -ge 65 -and $c -le 90) { [char](($c - 52) % 26 + 65) } elseif ($c -ge 97 -and $c -le 122) { [char](($c - 84) % 26 + 97) } else { $ch } }
      $name = -join $chars                                          # ROT13-decoded program path
      $d = $k.GetValue($v)
      if ($d -isnot [byte[]] -or $d.Length -lt 68) { continue }
      $ft = [BitConverter]::ToInt64($d, 60)                          # last-run FILETIME
      if ($ft -le 0) { continue }
      try { $t = [DateTime]::FromFileTime($ft) } catch { continue }
      foreach ($e in $kf.GetEnumerator()) { if ($name.StartsWith($e.Key)) { $name = $e.Value + $name.Substring($e.Key.Length) } }
      if ($name -match '^[A-Za-z]:\\') { $map[$name.ToLowerInvariant()] = $t }
    }
  }
  $map
}
function Get-InstalledPrograms {
  $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
  Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and $_.UninstallString -and $_.SystemComponent -ne 1 -and -not $_.ParentKeyName }
}
function Test-LooksInstalled([string]$FileName, $Programs) {
  $base = [IO.Path]::GetFileNameWithoutExtension($FileName).ToLowerInvariant() -replace '[_\-.]?(setup|installer|install|x64|x86|win64|win|amd64|full|web)\b', ' ' -replace '[\d._\-]+', ' '
  $words = @($base.Split(' ', [StringSplitOptions]::RemoveEmptyEntries) | Where-Object { $_.Length -ge 4 })
  if (-not $words) { return $false }
  foreach ($p in $Programs) { $dn = $p.DisplayName.ToLowerInvariant(); foreach ($w in $words) { if ($dn.Contains($w)) { return $true } } }
  $false
}
function Find-Programs($S, $Set) {
  $ua = Get-UserAssistMap
  $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  foreach ($p in Get-InstalledPrograms) {
    if ($p.UninstallString -match 'steam://|EpicGamesLauncher') { continue }
    if ($p.DisplayName -match 'Redistributable|Runtime|Driver|Update for|SDK|Microsoft Edge|Windows App|Microsoft 365|Office') { continue }
    $loc = ("$($p.InstallLocation)".Trim('"') -replace '/', '\').TrimEnd('\')
    # Only programs that live on the scanned drive and are really there (e.g. not on an unplugged D: drive)
    if ($loc) {
      if (-not $loc.StartsWith($S.Root.Substring(0, 2), [StringComparison]::OrdinalIgnoreCase) -or -not [IO.Directory]::Exists($loc)) { continue }
    } elseif (-not $S.Root.StartsWith($env:SystemDrive, [StringComparison]::OrdinalIgnoreCase)) { continue }
    if ($loc -and -not $seen.Add($loc)) { continue }   # two entries sharing one folder (e.g. League of Legends + TFT): count it once
    $sz = if ($loc) { $S.SizeOf($loc) } else { -1 }
    if ($sz -lt 0 -and $p.EstimatedSize) { $sz = [long]$p.EstimatedSize * 1KB }
    if ($sz -lt 300MB) { continue }
    $last = ''
    if ($loc) { $t = ($ua.Keys | Where-Object { $_.StartsWith($loc.ToLowerInvariant() + '\') } | ForEach-Object { $ua[$_] } | Measure-Object -Maximum).Maximum; if ($t) { $last = "opened $(Format-Ago $t)" } }
    if (-not $last -and $p.InstallDate -match '^\d{8}$') { try { $last = "installed $([datetime]::ParseExact($p.InstallDate, 'yyyyMMdd', $script:Inv).ToString('yyyy-MM-dd'))" } catch {} }
    New-Candidate 'Programs' $p.DisplayName @($(if ($loc) { $loc } else { $p.PSChildName })) $sz 'review' 'Uninstall' -Command $p.UninstallString -LastUsed $last `
      -Reason "Runs the program's own uninstaller ($($p.Publisher)). It may ask you questions or for admin permission."
  }
}

# ---------------------------------------------------------------- personal files
# >>> Design decision: which Downloads files should be offered for cleanup, and how safe is each one?
function Get-DownloadVerdict {
  param(
    [System.IO.FileInfo]$File,   # the file in the Downloads folder
    [int]$AgeDays,               # days since it was last modified
    [bool]$LooksInstalled        # true when its name matches a program that is installed
  )
  # Return 'safe', 'likely' (probably safe), 'review' (your call), or $null to leave the file out of the list.
  # TODO(human)
  return $null
}

function Find-Downloads($S, $Set) {
  $dl = Get-DownloadsFolder
  if (-not $dl -or -not $dl.StartsWith($S.Root.Substring(0, 2), [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $dl)) { return }
  $progs = @(Get-InstalledPrograms)
  foreach ($f in Get-ChildItem -LiteralPath $dl -File -Force -ErrorAction SilentlyContinue) {
    if ($f.Length -lt 10MB) { continue }
    $installer = $f.Extension -in '.exe', '.msi', '.msix', '.msixbundle', '.appx'
    $v = Get-DownloadVerdict -File $f -AgeDays (Get-Days $f.LastWriteTime) -LooksInstalled ($installer -and (Test-LooksInstalled $f.Name $progs))
    if ($v -in 'safe', 'likely', 'review') {
      New-Candidate 'Downloads' $f.Name @($f.FullName) $f.Length $v 'DeleteFiles' -LastUsed "downloaded $(Format-Ago $f.LastWriteTime)" `
        -Reason $(if ($installer) { 'An installer. Programs keep working without their installer; you can download it again.' } else { 'A downloaded file. Check you no longer need it.' })
    }
  }
}

function Get-UserFileRoots {
  $roots = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('MyPictures'),
             [Environment]::GetFolderPath('MyVideos'), [Environment]::GetFolderPath('MyMusic'), (Get-DownloadsFolder))
  @($roots | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') + '\' } | Select-Object -Unique)
}
function Test-InUserFiles([string]$p, $Roots) { [bool]($Roots | Where-Object { $p.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }) }

function Get-QuickHash([string]$Path) {
  $fs = [IO.File]::OpenRead($Path)
  try {
    $buf = New-Object byte[] (4MB); $sha = [Security.Cryptography.SHA256]::Create()
    $n = $fs.Read($buf, 0, $buf.Length); [void]$sha.TransformBlock($buf, 0, $n, $null, 0)
    if ($fs.Length -gt 8MB) { [void]$fs.Seek(-4MB, 'End'); $n = $fs.Read($buf, 0, $buf.Length) }
    [void]$sha.TransformFinalBlock($buf, 0, $n)
    [BitConverter]::ToString($sha.Hash)
  } finally { $fs.Dispose() }
}
function Find-Duplicates($S, $Set, $Sync) {
  $roots = Get-UserFileRoots
  $files = @($S.BigFiles | Where-Object { $_.Size -ge $Set.DuplicateMinMB * 1MB -and (Test-InUserFiles $_.Path $roots) })
  $dl = (Get-DownloadsFolder).TrimEnd('\') + '\'
  $groups = @($files | Group-Object Size | Where-Object Count -ge 2 | Select-Object -First 60)
  foreach ($g in $groups) {
    if ($Sync) { $Sync.Status = "Comparing possible duplicates: $(Format-Size ([long]$g.Name))" }
    $byHash = @{}
    foreach ($f in $g.Group) { try { $h = Get-QuickHash $f.Path; if (-not $byHash[$h]) { $byHash[$h] = @() }; $byHash[$h] += $f } catch {} }
    foreach ($set in $byHash.Values) {
      if ($set.Count -lt 2) { continue }
      $full = @{}
      foreach ($f in $set) { try { $full[$f.Path] = (Get-FileHash -LiteralPath $f.Path -Algorithm SHA256).Hash } catch {} }
      $same = @($set | Where-Object { $full[$_.Path] -and $full[$_.Path] -eq $full[$set[0].Path] })
      if ($same.Count -lt 2) { continue }
      $keep = $same | Sort-Object @{ e = { $_.Path.StartsWith($dl, [StringComparison]::OrdinalIgnoreCase) } }, @{ e = { $_.LastWrite } } | Select-Object -First 1
      foreach ($f in ($same | Where-Object { $_.Path -ne $keep.Path })) {
        New-Candidate 'Duplicates' "Copy of $(Split-Path $f.Path -Leaf)" @($f.Path) $f.Size 'likely' 'DeleteFiles' -LastUsed "kept copy: $($keep.Path)" `
          -Reason "Byte-for-byte identical to $($keep.Path), which is kept. Checked with a full SHA-256 comparison."
      }
    }
  }
}

function Find-BigFiles($S, $Set, $Claimed) {
  $roots = Get-UserFileRoots
  foreach ($f in $S.BigFiles) {
    if ($f.Size -lt $Set.BigFileMinGB * 1GB) { break }
    if (-not (Test-InUserFiles $f.Path $roots) -or $Claimed.Contains($f.Path.ToLowerInvariant()) -or (Test-DeletePath $f.Path)) { continue }
    New-Candidate 'Big files' (Split-Path $f.Path -Leaf) @($f.Path) $f.Size 'review' 'DeleteFiles' -LastUsed "changed $(Format-Ago $f.LastWrite)" `
      -Reason "A large file in $(Split-Path $f.Path). Only you know whether you still need it."
  }
}

function Find-RecycleBin($S, $Set) {
  $drv = $S.Root.Substring(0, 2)
  try { $rb = (New-Object -ComObject Shell.Application).NameSpace(10) } catch { return }
  $work = @([Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('Desktop')) | ForEach-Object { $_.ToLowerInvariant() }
  foreach ($i in @($rb.Items())) {
    $store = $i.Path
    if (-not $store -or -not $store.StartsWith($drv, [StringComparison]::OrdinalIgnoreCase)) { continue }
    if ((Split-Path $store -Leaf) -notlike '$R*') { continue }
    $size = if ($i.IsFolder) { [DiskCleaner.Scanner]::Measure($store) } else { [long]$i.Size }
    if ($size -lt 1MB) { continue }
    $from = $rb.GetDetailsOf($i, 1); $when = $rb.GetDetailsOf($i, 2) -replace '[^\d/.:\- ]', ''
    $warn = if (($work | Where-Object { $from.ToLowerInvariant().StartsWith($_) }) -or (Test-Path -LiteralPath (Join-Path $from '.git'))) { ' It came from your documents or a project: make sure it is not work you still need.' } else { '' }
    New-Candidate 'Recycle Bin' $i.Name @($store) $size 'review' 'RecycleItem' -LastUsed "deleted $when" -Reason "In the Recycle Bin, originally from $from.$warn Deleting it from the bin is permanent."
  }
}

# ---------------------------------------------------------------- Windows (admin)
function Get-RegisteredInstallerFiles {
  $reg = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  foreach ($sid in Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData' -ErrorAction SilentlyContinue) {
    foreach ($k in Get-ChildItem "$($sid.PSPath)\Products" -ErrorAction SilentlyContinue) { $lp = (Get-ItemProperty "$($k.PSPath)\InstallProperties" -ErrorAction SilentlyContinue).LocalPackage; if ($lp) { [void]$reg.Add([IO.Path]::GetFileName($lp)) } }
    foreach ($k in Get-ChildItem "$($sid.PSPath)\Patches" -ErrorAction SilentlyContinue) { $lp = (Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue).LocalPackage; if ($lp) { [void]$reg.Add([IO.Path]::GetFileName($lp)) } }
  }
  , $reg
}
function Get-RootFile([string]$Path) { foreach ($f in (New-Object IO.DirectoryInfo (Split-Path $Path)).EnumerateFiles((Split-Path $Path -Leaf))) { return $f }; $null }

function Find-WindowsItems($S, $Set) {
  $w = $env:windir
  $reg = Get-RegisteredInstallerFiles
  if ($reg.Count -ge 10) {
    $orph = @(Get-ChildItem -LiteralPath "$w\Installer" -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.msi', '.msp' -and -not $reg.Contains($_.Name) })
    $sum = ($orph | Measure-Object Length -Sum).Sum
    if ($sum -ge 100MB) {
      New-Candidate 'Windows' "Orphaned installer files ($($orph.Count) files)" @($orph | ForEach-Object FullName) $sum 'likely' 'InstallerOrphans' -Admin `
        -Reason 'Copies of installers and update patches in C:\Windows\Installer that no installed program uses any more (usually left by uninstalled Adobe/Office software). They are checked again right before deletion; any file in use is skipped.'
    }
  }
  New-Candidate 'Windows' 'Windows Update cleanup' @("$w\WinSxS") 0 'likely' 'DismCleanup' -Admin `
    -Reason "Microsoft's own tool (DISM StartComponentCleanup) removes old versions of Windows files that newer updates replaced. Your files and apps are not touched; you can no longer uninstall those older updates. Takes 10-30 minutes."
  $h = Get-RootFile "$env:SystemDrive\hiberfil.sys"
  if ($h -and $h.Length -gt 1GB) {
    New-Candidate 'Windows' 'Shrink the hibernation file' @($h.FullName) ([long]($h.Length / 2)) 'review' 'HibernateReduced' -Admin `
      -Reason 'Keeps Fast Startup working but removes full Hibernate (powercfg /h /type reduced). Undo with: powercfg /h /type full.'
    New-Candidate 'Windows' 'Turn hibernation off completely' @($h.FullName) $h.Length 'review' 'HibernateOff' -Admin `
      -Reason 'Frees the whole file, but also disables Fast Startup and Hibernate (powercfg -h off). On laptops you may want to keep Hibernate. Undo with: powercfg -h on.'
  }
  $dumps = @("$w\LiveKernelReports", "$w\Minidump", "$w\MEMORY.DMP")
  New-Candidate 'Windows' 'System crash dumps' $dumps ([long](($dumps | ForEach-Object { [math]::Max([long]0, [DiskCleaner.Scanner]::Measure($_)) } | Measure-Object -Sum).Sum)) 'safe' 'AdminDumps' -Admin `
    -Reason 'Memory dumps Windows wrote after crashes or driver hangs (.dmp files). Only useful for troubleshooting those crashes.'
  New-Candidate 'Windows' 'Windows Update download cache' @("$w\SoftwareDistribution\Download") ([long][math]::Max([long]0, [DiskCleaner.Scanner]::Measure("$w\SoftwareDistribution\Download"))) 'safe' 'WuDownload' -Admin `
    -Reason 'Update files Windows already installed. Skipped automatically while an update is installing.'
  New-Candidate 'Windows' 'Windows Disk Cleanup: old drivers, delivery optimization, upgrade logs' @('Disk Cleanup') 0 'likely' 'CleanMgr' -Admin `
    -Command 'Device Driver Packages,Delivery Optimization Files,Windows Upgrade Log Files,Windows Reset Log Files,System error memory dump files,System error minidump files,Thumbnail Cache' `
    -Reason "Runs Windows' own Disk Cleanup for these categories. It only removes old driver versions no device uses."
  $old = "$env:SystemDrive\Windows.old"
  if (Test-Path -LiteralPath $old) {
    New-Candidate 'Windows' 'Previous Windows installation (Windows.old)' @($old) ([long][math]::Max([long]0, [DiskCleaner.Scanner]::Measure($old))) 'likely' 'CleanMgr' -Admin -Command 'Previous Installations' `
      -Reason 'The old Windows kept after a big upgrade. Removing it means you can no longer go back to the previous version.'
  }
}

# ======================================================================= scan
function Invoke-Scan([string]$Drive, $Sync) {
  $script:Now = Get-Date; $script:CandId = 0; Reset-Guards
  $set = Get-Settings
  $drvLetter = $Drive.Substring(0, 2)
  $onSys = $drvLetter.Equals($env:SystemDrive, [StringComparison]::OrdinalIgnoreCase)
  if ($Sync) { $Sync.Status = "Scanning $Drive ..." }
  $S = [DiskCleaner.Scanner]::Run($Drive, 50MB)
  $claimed = New-Object 'System.Collections.Generic.HashSet[string]'
  $all = New-Object System.Collections.Generic.List[object]
  $steps = @(
    @('Windows items', { if ($onSys) { Find-WindowsItems $S $set } }),
    @('graphics caches', { Find-GpuCaches $S $set }), @('app caches', { Find-AppCaches $S $set }),
    @('temp files', { Find-TempAndDumps $S $set }), @('developer caches', { Find-PackageCaches $S $set }),
    @('leftovers', { Find-AppLeftovers $S $set }), @('project folders', { Find-DevArtifacts $S $set }),
    @('AI models', { Find-AiModels $S $set }), @('games', { Find-Games $S $set }),
    @('programs', { Find-Programs $S $set }), @('Downloads', { Find-Downloads $S $set }),
    @('duplicates', { Find-Duplicates $S $set $Sync }), @('big files', { Find-BigFiles $S $set $claimed }),
    @('the Recycle Bin', { Find-RecycleBin $S $set })
  )
  $errors = @()
  foreach ($st in $steps) {
    if ([DiskCleaner.Scanner]::Cancel) { break }
    if ($Sync) { $Sync.Status = "Looking for $($st[0]) on $drvLetter ..." }
    try {
      foreach ($c in @(& $st[1])) {
        if (-not $c) { continue }
        # A later rule may not offer something an earlier rule already covers.
        $paths = @($c.Paths | ForEach-Object { $_.TrimEnd('\').ToLowerInvariant() })
        $dup = @($paths | Where-Object { $p = $_; $claimed.Contains($p) -or ($claimed | Where-Object { $p.StartsWith($_ + '\') }) })
        if ($paths.Count -and $dup.Count -eq $paths.Count -and $c.Action -notin 'Uninstall', 'Manual') { continue }
        foreach ($p in $paths) { [void]$claimed.Add($p) }
        $all.Add($c)
      }
    } catch { $errors += "$($st[0]): $($_.Exception.Message)" }
  }
  $drv = New-Object IO.DriveInfo ($Drive.Substring(0, 1))
  [pscustomobject]@{
    Drive = $Drive; TotalBytes = $drv.TotalSize; FreeBytes = $drv.AvailableFreeSpace; Seconds = $S.Seconds
    Files = [DiskCleaner.Scanner]::FilesSeen; Denied = $S.Denied.Count; Errors = $errors
    TopFolders = $S.TopFolders(3, 300, 200MB); BigFiles = @($S.BigFiles | Select-Object -First 150)
    Candidates = @($all | Sort-Object SafetyRank, @{ e = { $_.Bytes }; Descending = $true })
  }
}

# ======================================================================= cleanup
function Remove-Dir([string]$p) { @(cmd /c "rd /s /q `"$p`"" 2>&1 | Where-Object { "$_".Trim() }) }   # rd never follows junctions
function Remove-One([string]$p) {
  if (Test-Path -LiteralPath $p -PathType Container) { return Remove-Dir $p }
  $e = $null; Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue -ErrorVariable e; @($e | ForEach-Object { $_.Exception.Message })
}
function Get-Exe([string]$cmd) {
  $cmd = $cmd.Trim()
  if ($cmd.StartsWith('"')) { $i = $cmd.IndexOf('"', 1); return @($cmd.Substring(1, $i - 1), $cmd.Substring($i + 1).Trim()) }
  $i = $cmd.ToLower().IndexOf('.exe'); if ($i -lt 0) { return @($cmd, '') }
  @($cmd.Substring(0, $i + 4), $cmd.Substring($i + 4).Trim())
}
function Wait-NoServicing([int]$Minutes) { $end = (Get-Date).AddMinutes($Minutes); while ((Get-Process TiWorker -ErrorAction SilentlyContinue) -and (Get-Date) -lt $end) { Start-Sleep -Seconds 20 }; -not (Get-Process TiWorker -ErrorAction SilentlyContinue) }

function Invoke-One($c, [switch]$DryRun) {
  $freed = [long]0; $note = ''
  $block = Get-Blockers $c
  if ($block) { return @(0, "Skipped: close $($block -join ', ') first") }
  $guarded = $c.Action -in 'DeleteContents', 'DeleteFolder', 'DeleteFiles', 'DeletePaths'
  if ($guarded) {
    $bad = @($c.Paths | Where-Object { Test-DeletePath $_ -AllowInProject:$c.AllowInProject })
    if ($bad) { return @(0, "Blocked by safety guard: $(Test-DeletePath $bad[0] -AllowInProject:$c.AllowInProject)") }
    $before = ($c.Paths | ForEach-Object { [math]::Max([long]0, [DiskCleaner.Scanner]::Measure($_)) } | Measure-Object -Sum).Sum
    if ($DryRun) { return @([long]$before, 'Test run: would delete') }
    foreach ($p in $c.Paths) {
      if (-not (Test-Path -LiteralPath $p)) { continue }
      if ($c.Action -eq 'DeleteContents') { foreach ($ch in Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue) { [void](Remove-One $ch.FullName) } }
      else { [void](Remove-One $p) }
    }
    $after = ($c.Paths | ForEach-Object { [math]::Max([long]0, [DiskCleaner.Scanner]::Measure($_)) } | Measure-Object -Sum).Sum
    $freed = [long]($before - $after)
    $note = if ($after -gt 1MB) { "Done; $(Format-Size $after) was in use and kept" } else { 'Done' }
    return @($freed, $note)
  }
  if ($DryRun) { return @([long][math]::Max([long]0, $c.Bytes), 'Test run: would run') }
  $f0 = (Get-PSDrive ($env:SystemDrive.Substring(0, 1))).Free
  switch ($c.Action) {
    'RecycleItem' {
      $r = $c.Paths[0]
      if ($r -notmatch '^[A-Za-z]:\\\$Recycle\.Bin\\' -or (Split-Path $r -Leaf) -notlike '$R*') { return @(0, 'Blocked: not a Recycle Bin item') }
      $freed = [math]::Max([long]0, [DiskCleaner.Scanner]::Measure($r)); [void](Remove-One $r)
      Remove-Item -LiteralPath (Join-Path (Split-Path $r) ('$I' + (Split-Path $r -Leaf).Substring(2))) -Force -ErrorAction SilentlyContinue
      return @([long]$freed, 'Done')
    }
    'Uninstall' {
      if ($c.Command -like 'steam://*') { Start-Process $c.Command; return @(0, 'Steam asked to uninstall (confirm in Steam)') }
      $x = Get-Exe $c.Command
      try { if ($x[1]) { Start-Process -FilePath $x[0] -ArgumentList $x[1] -Wait } else { Start-Process -FilePath $x[0] -Wait } } catch { return @(0, "Could not start the uninstaller: $($_.Exception.Message)") }
      $note = 'Uninstaller finished'
    }
    'Manual' { return @(0, "Do this yourself: $($c.Reason)") }
    'InstallerOrphans' {
      $reg = Get-RegisteredInstallerFiles
      if ($reg.Count -lt 10) { return @(0, 'Skipped: could not read which installer files Windows still uses') }
      $n = 0; $skip = 0
      foreach ($p in $c.Paths) {
        if ($p -notmatch '^[A-Za-z]:\\Windows\\Installer\\[^\\]+\.ms[ip]$' -or -not (Test-Path -LiteralPath $p)) { continue }
        if ($reg.Contains((Split-Path $p -Leaf))) { $skip++; continue }
        $len = (Get-Item -LiteralPath $p -Force).Length; Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if (-not (Test-Path -LiteralPath $p)) { $freed += $len; $n++ }
      }
      return @([long]$freed, "Deleted $n files; skipped $skip still in use")
    }
    'DismCleanup' {
      if (-not (Wait-NoServicing 20)) { return @(0, 'Skipped: Windows Update is busy; try again after a restart') }
      $out = @(dism.exe /Online /Cleanup-Image /StartComponentCleanup); $note = "DISM exit code $LASTEXITCODE"
    }
    'HibernateReduced' { powercfg /h /type reduced | Out-Null; $note = 'Hibernation file set to reduced' }
    'HibernateOff' { powercfg -h off | Out-Null; $note = 'Hibernation turned off' }
    'AdminDumps' {
      $files = @(Get-ChildItem -LiteralPath "$env:windir\LiveKernelReports" -Recurse -Force -File -Filter *.dmp -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath "$env:windir\Minidump" -Force -File -Filter *.dmp -ErrorAction SilentlyContinue)
      $m = Get-RootFile "$env:windir\MEMORY.DMP"; if ($m) { $files += $m }
      foreach ($f in $files) { $len = $f.Length; Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue; if (-not (Test-Path -LiteralPath $f.FullName)) { $freed += $len } }
      return @([long]$freed, "Deleted $($files.Count) dump files")
    }
    'WuDownload' {
      if ((Get-Process TiWorker -ErrorAction SilentlyContinue) -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) { return @(0, 'Skipped: Windows Update is busy or waiting for a restart') }
      $d = "$env:windir\SoftwareDistribution\Download"; $b = [math]::Max([long]0, [DiskCleaner.Scanner]::Measure($d))
      Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
      foreach ($ch in Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue) { [void](Remove-One $ch.FullName) }
      Start-Service wuauserv -ErrorAction SilentlyContinue
      return @([long]($b - [math]::Max([long]0, [DiskCleaner.Scanner]::Measure($d))), 'Done')
    }
    'CleanMgr' {
      $vc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'; $set = @()
      if ($c.Command -notmatch 'Previous Installations') { [void](Wait-NoServicing 15) }
      foreach ($h in $c.Command.Split(',')) { if (Test-Path -LiteralPath "$vc\$h") { Set-ItemProperty -LiteralPath "$vc\$h" -Name StateFlags0077 -Value 2 -Type DWord; $set += $h } }
      Start-Process cleanmgr.exe -ArgumentList '/sagerun:77' -Wait
      foreach ($h in $set) { Remove-ItemProperty -LiteralPath "$vc\$h" -Name StateFlags0077 -ErrorAction SilentlyContinue }
      $note = "Disk Cleanup ran: $($set -join ', ')"
    }
    default { return @(0, "Unknown action $($c.Action)") }
  }
  $f1 = (Get-PSDrive ($env:SystemDrive.Substring(0, 1))).Free
  @([long][math]::Max([long]0, $f1 - $f0), $note)
}

function Write-CleanLog($results) {
  $dir = Join-Path $script:DataDir 'logs'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $f = Join-Path $dir ("clean-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
  $results | Export-Csv -LiteralPath $f -NoTypeInformation -Encoding UTF8 -Append
}

# Runs the selected candidates. Admin ones go to one elevated batch (one UAC prompt) unless we are already admin.
function Invoke-Cleanup($Candidates, [switch]$DryRun, $Sync, [switch]$NoElevate) {
  Reset-Guards
  $results = New-Object System.Collections.Generic.List[object]
  $isAdmin = (Test-IsAdmin) -or $NoElevate   # the elevated runner passes -NoElevate so it can never re-elevate itself
  $mine = @($Candidates | Where-Object { $isAdmin -or -not $_.Admin })
  $elev = @($Candidates | Where-Object { -not $isAdmin -and $_.Admin })
  # 'Turn hibernation off' wins over 'shrink' when both are ticked.
  if (@($Candidates | Where-Object Action -eq 'HibernateOff').Count) { $mine = @($mine | Where-Object Action -ne 'HibernateReduced'); $elev = @($elev | Where-Object Action -ne 'HibernateReduced') }
  foreach ($c in $mine) {
    if ($Sync) { $Sync.Status = "Cleaning: $($c.Title)" }
    try { $r = Invoke-One $c -DryRun:$DryRun } catch { $r = @(0, "Error: $($_.Exception.Message)") }
    $c.Status = $r[1]
    $results.Add([pscustomobject]@{ Id = $c.Id; Title = $c.Title; FreedBytes = [long]$r[0]; Status = $r[1]; Paths = ($c.Paths -join ' | '); DryRun = [bool]$DryRun })
  }
  if ($elev.Count) {
    if ($Sync) { $Sync.Status = "Waiting for you to approve the Windows admin prompt ($($elev.Count) items) ..." }
    $job = Join-Path $script:DataDir 'admin-job.json'; $out = Join-Path $script:DataDir 'admin-result.json'
    Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
    @($elev | Select-Object Id, Title, Paths, Bytes, Action, Command, Close, AppRoot, AllowInProject, Reason) | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $job -Encoding UTF8
    $runner = Join-Path $script:EngineDir 'ElevatedRunner.ps1'
    $argLine = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File `"$runner`" -JobFile `"$job`" -ResultFile `"$out`"" + $(if ($DryRun) { ' -DryRun' } else { '' })
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList $argLine -Wait -ErrorAction Stop } catch { foreach ($c in $elev) { $c.Status = 'Skipped: admin permission was declined' } }
    if (Test-Path -LiteralPath $out) {
      $back = Get-Content -Raw -LiteralPath $out | ConvertFrom-Json   # assign first: PS 5.1 returns a JSON array as one object
      foreach ($r in $back) {
        $c = $elev | Where-Object Id -eq $r.Id | Select-Object -First 1
        if ($c) { $c.Status = $r.Status }
        $results.Add([pscustomobject]@{ Id = $r.Id; Title = $r.Title; FreedBytes = [long]$r.FreedBytes; Status = $r.Status; Paths = $r.Paths; DryRun = [bool]$DryRun })
      }
    }
  }
  Write-CleanLog $results
  $results
}
