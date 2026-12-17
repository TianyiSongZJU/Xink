param([switch]$RestoreStartup)
$ErrorActionPreference = 'Stop'
$dest = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Xink'))
if ($dest -ne ([IO.Path]::GetFullPath("$env:USERPROFILE\AppData\Local\Xink"))) { throw '安装路径不符合预期，请手动检查。' }
if (Get-Process Xink -ErrorAction SilentlyContinue) { throw '请先关闭 Xink 提示窗口后再卸载。' }
if ($RestoreStartup -and (Test-Path -LiteralPath "$dest\startup-backup.json")) {
    foreach ($entry in @(Get-Content -LiteralPath "$dest\startup-backup.json" -Raw | ConvertFrom-Json)) {
        if ($null -ne $entry.Name) { Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $entry.Name -Value $entry.Value }
    }
}
foreach ($folder in @([Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs'))) {
    $link = Join-Path $folder 'Xink.lnk'
    if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link }
}
if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
Write-Output 'Xink 已卸载，原版 Oink、源码和 WebDAV 文件保留。'
