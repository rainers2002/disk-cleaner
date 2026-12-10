# ElevatedRunner.ps1 - runs the admin-only cleanup items in one elevated process (started by Engine.ps1 with one UAC prompt).
param([Parameter(Mandatory = $true)][string]$JobFile, [Parameter(Mandatory = $true)][string]$ResultFile, [switch]$DryRun)
. (Join-Path $PSScriptRoot 'Engine.ps1')
$results = @()
try {
  $job = Get-Content -Raw -LiteralPath $JobFile | ConvertFrom-Json   # assign first: PS 5.1 returns a JSON array as one object
  $items = foreach ($j in $job) { $j | Add-Member -NotePropertyName Status -NotePropertyValue '' -Force -PassThru | Add-Member -NotePropertyName Admin -NotePropertyValue $true -Force -PassThru }
  $results = @(Invoke-Cleanup @($items) -DryRun:$DryRun -NoElevate)
} catch {
  $results = @([pscustomobject]@{ Id = 0; Title = 'Admin batch'; FreedBytes = 0; Status = "Error: $($_.Exception.Message)"; Paths = '' })
}
ConvertTo-Json -InputObject @($results) -Depth 3 | Set-Content -LiteralPath $ResultFile -Encoding UTF8
