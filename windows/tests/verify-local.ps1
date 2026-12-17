$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
[void][Reflection.Assembly]::LoadFrom((Join-Path $root 'bin\Xink.exe'))
$credential = [Xink.Program]::LoadCredential()
try {
    foreach ($file in Get-ChildItem -LiteralPath $root -File -Recurse | Where-Object Extension -in '.cs','.ps1','.md') {
        $text = [IO.File]::ReadAllText($file.FullName)
        if ($text.Contains($credential.User) -or $text.Contains($credential.Password)) { throw 'Credential found in source' }
    }
    Write-Output 'Source credential scan passed'
} finally { $credential.User = $null; $credential.Password = $null }
if (@(Get-Process Xink -ErrorAction SilentlyContinue).Count) { throw 'Xink still running' }
Write-Output 'No resident Xink process'
$source = (Get-FileHash (Join-Path $root 'bin\Xink.exe') -Algorithm SHA256).Hash
$installed = (Get-FileHash "$env:LOCALAPPDATA\Xink\Xink.exe" -Algorithm SHA256).Hash
if ($source -ne $installed) { throw 'Installed EXE differs from build' }
Write-Output "Installed build SHA256: $installed"
