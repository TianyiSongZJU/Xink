$ErrorActionPreference = 'Stop'
$dest = Join-Path $env:LOCALAPPDATA 'Xink'
New-Item -ItemType Directory -Path $dest -Force | Out-Null
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
& icacls.exe $dest /inheritance:r /grant:r "*$($sid.Value):(OI)(CI)F" '*S-1-5-18:(OI)(CI)F' | Out-Null
if ($LASTEXITCODE -ne 0) { throw '设置安装目录权限失败' }
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'bin\Xink.exe') -Destination $dest -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'bin\xink.ico') -Destination (Join-Path $dest 'Xink-cloud.ico') -Force
foreach ($file in @('configure.ps1','uninstall.ps1','README.md','PROTOCOL.md')) {
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot $file)) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $dest -Force }
}
$shell = New-Object -ComObject WScript.Shell
foreach ($folder in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
    $shortcut = $shell.CreateShortcut((Join-Path $folder 'Xink.lnk'))
    $shortcut.TargetPath = Join-Path $dest 'Xink.exe'
    $shortcut.WorkingDirectory = $dest
    $shortcut.IconLocation = "$dest\Xink-cloud.ico,0"
    $shortcut.Description = 'Xink - 同步校园网 IP 并启动 Oink'
    $shortcut.Save()
}
if (-not ('IconResources' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'src\IconResources.cs') }
[IconResources]::RefreshShellIcons()
# Oink's login entry uses the current-user Run key. Do not disable its UIAccess input service.
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$backup = Join-Path $dest 'startup-backup.json'
$entries = @((Get-ItemProperty $run).PSObject.Properties | Where-Object {
        $_.Name -notlike 'PS*' -and ($_.Name -match '^oink' -or $_.Value -match '(?i)[\\/]oink\.exe')
    } | ForEach-Object { @{ Name = $_.Name; Value = $_.Value } })
$saved = @()
if (Test-Path -LiteralPath $backup) { $saved = @(Get-Content -LiteralPath $backup -Raw | ConvertFrom-Json) }
foreach ($entry in $entries) {
    if ($entry.Name -notin @($saved | ForEach-Object { $_.Name })) { $saved += $entry }
}
ConvertTo-Json -InputObject @($saved) | Set-Content -LiteralPath $backup -Encoding utf8
foreach ($entry in $entries) {
    if ($null -ne $entry.Name) { Remove-ItemProperty -LiteralPath $run -Name $entry.Name -ErrorAction SilentlyContinue }
}
Write-Output "Installed: $dest\Xink.exe"
