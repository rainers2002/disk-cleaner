# build-exe.ps1 - builds "Disk Cleaner.exe" with the C# compiler that ships with Windows (.NET Framework 4).
$ErrorActionPreference = 'Stop'
$app = Split-Path $PSScriptRoot
$out = Join-Path $app 'Disk Cleaner.exe'
$appIco = Join-Path $app 'DiskCleaner.ico'
$tmp = Join-Path $env:TEMP ("DiskCleaner-build-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null
$tmpIco = Join-Path $tmp 'DiskCleaner.ico'
$csc = "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "$env:windir\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
$sma = [System.Management.Automation.PowerShell].Assembly.Location

try {
  & (Join-Path $PSScriptRoot 'make-icon.ps1') -Out $tmpIco
  try { Copy-Item -LiteralPath $tmpIco -Destination $appIco -Force -ErrorAction Stop } catch {}
  & $csc /nologo /target:winexe /optimize+ /platform:anycpu "/win32icon:$tmpIco" "/out:$out" /reference:System.Windows.Forms.dll "/reference:$sma" (Join-Path $PSScriptRoot 'Launcher.cs')
  if ($LASTEXITCODE -ne 0) { throw "Compiler failed ($LASTEXITCODE)" }
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
"built: $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB)"
