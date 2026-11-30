<#
  Dev check - parse every .ps1 in the repo without executing it.
  Windows PowerShell 5.1 or PowerShell 7:
      powershell -NoProfile -File tools\verify-ps1.ps1
#>
param([switch]$Quiet)

$root = Split-Path -Parent $PSScriptRoot
$failed = 0
$checked = 0

foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -Filter *.ps1 -File)) {
    $checked++
    $tokens = $null; $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors) | Out-Null
    if ($errors -and $errors.Count -gt 0) {
        $failed++
        Write-Host ("[x] {0}" -f $f.FullName.Replace($root, '.')) -ForegroundColor Red
        foreach ($e in $errors) {
            Write-Host ("      {0}:{1}  {2}" -f $e.Extent.StartLineNumber, $e.Extent.StartColumnNumber, $e.Message) -ForegroundColor Red
        }
    } elseif (-not $Quiet) {
        Write-Host ("[O] {0}" -f $f.FullName.Replace($root, '.')) -ForegroundColor Green
    }
}

Write-Host ''
Write-Host ("Parsed {0} file(s), {1} with errors." -f $checked, $failed) -ForegroundColor Cyan
exit $(if ($failed -gt 0) { 1 } else { 0 })
