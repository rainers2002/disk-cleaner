# build-exe.ps1 - builds "Disk Cleaner.exe" with the C# compiler that ships with Windows (.NET Framework 4).
$ErrorActionPreference = 'Stop'
$app = Split-Path $PSScriptRoot
$out = Join-Path $app 'Disk Cleaner.exe'
$ico = Join-Path $app 'DiskCleaner.ico'
$csc = "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "$env:windir\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
$sma = [System.Management.Automation.PowerShell].Assembly.Location

& (Join-Path $PSScriptRoot 'make-icon.ps1') -Out $ico
& $csc /nologo /target:winexe /optimize+ /platform:anycpu "/win32icon:$ico" "/out:$out" /reference:System.Windows.Forms.dll "/reference:$sma" (Join-Path $PSScriptRoot 'Launcher.cs')
if ($LASTEXITCODE -ne 0) { throw "Compiler failed ($LASTEXITCODE)" }
"built: $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB)"
