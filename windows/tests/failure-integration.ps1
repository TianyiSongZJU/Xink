# Force only this launcher's HTTP traffic to an unavailable loopback proxy.
# No real credentials are changed and no invalid credentials are sent to WebDAV.
$ErrorActionPreference = 'Stop'
$config = Join-Path $env:LOCALAPPDATA 'Xink\Xink.exe.config'
if (Test-Path -LiteralPath $config) { throw 'Refusing to overwrite existing application configuration' }
try {
    [IO.File]::WriteAllText($config, @'
<?xml version="1.0" encoding="utf-8"?>
<configuration><system.net><defaultProxy enabled="true"><proxy usesystemdefault="false" proxyaddress="http://127.0.0.1:1" bypassonlocal="false" /></defaultProxy></system.net></configuration>
'@, [Text.UTF8Encoding]::new($false))
    $old = Get-Content "$env:LOCALAPPDATA\Xink\last-run.json" -Raw
    $p = Start-Process "$env:LOCALAPPDATA\Xink\Xink.exe" -PassThru
    $limit = [DateTime]::UtcNow.AddSeconds(80)
    do {
        Start-Sleep -Milliseconds 400
        $current = Get-Content "$env:LOCALAPPDATA\Xink\last-run.json" -Raw
        if ([DateTime]::UtcNow -gt $limit) { throw 'Failure test timeout' }
    } while ($current -eq $old)
    $result = $current | ConvertFrom-Json
    if ($result.upload -ne 'failed' -or $result.attempts -ne 3 -or $result.launch -eq 'failed') { throw 'Failure fallback did not match requirements' }
    Write-Output "Failure fallback verified. Xink dialog PID: $($p.Id)"
    Write-Output $current
} finally {
    if (Test-Path -LiteralPath $config) { Remove-Item -LiteralPath $config }
}
