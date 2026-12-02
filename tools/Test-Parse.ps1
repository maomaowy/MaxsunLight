# Parses every PowerShell file in the repository and fails on syntax errors.
# Used by build.ps1 and the GitHub Actions workflow.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$failed = 0

Get-ChildItem -LiteralPath $root -Recurse -Filter *.ps1 -File |
    Where-Object { $_.FullName -notlike '*\dist\*' } |
    Sort-Object FullName |
    ForEach-Object {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$errors)
        if ($errors.Count -gt 0) {
            $failed++
            Write-Host ('FAIL ' + $_.FullName)
            $errors | Select-Object -First 5 | ForEach-Object {
                Write-Host ('  line {0}: {1}' -f $_.Extent.StartLineNumber, $_.Message)
            }
        }
        else {
            Write-Host ('ok   ' + $_.Name)
        }
    }

if ($failed -gt 0) {
    Write-Host ('{0} file(s) failed to parse' -f $failed)
    exit 1
}

Write-Host 'All PowerShell files parsed successfully.'
exit 0
