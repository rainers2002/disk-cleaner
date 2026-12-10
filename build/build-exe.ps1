# build-exe.ps1 - builds "Disk Cleaner.exe" with the C# compiler that ships with Windows (.NET Framework 4).
# Run again after changing any app file: the scripts are packed inside the exe.
$ErrorActionPreference = 'Stop'
$app = Split-Path $PSScriptRoot
$out = Join-Path $app 'Disk Cleaner.exe'
$tmp = Join-Path $env:TEMP ("DiskCleaner-build-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null          # the icon is generated here, so the app folder stays tidy
$ico = Join-Path $tmp 'DiskCleaner.ico'
$csc = "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "$env:windir\Microsoft.NET\Framework\v4.0.30319\csc.exe" }

& (Join-Path $PSScriptRoot 'make-icon.ps1') -Out $ico
$res = foreach ($f in 'DiskCleaner.ps1', 'Engine.ps1', 'ElevatedRunner.ps1', 'FastScan.cs', 'Theme.xaml', 'README.md') {
  $p = Join-Path $app $f
  if (-not (Test-Path $p)) { throw "Missing $p" }
  "/resource:`"$p`",$f"
}
$res += "/resource:`"$ico`",DiskCleaner.ico"   # unpacked next to the scripts so the window can show the broom icon too
& $csc /nologo /target:winexe /optimize+ /platform:anycpu "/win32icon:$ico" "/out:$out" /reference:System.Windows.Forms.dll @res (Join-Path $PSScriptRoot 'Launcher.cs')
$code = $LASTEXITCODE
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
if ($code -ne 0) { throw "Compiler failed ($code)" }
"built: $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB)"
