# Interactive reconfiguration: secrets are read without echo, never passed as command arguments.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
$user = Read-Host '坚果云账号'
$secret = Read-Host '坚果云应用密码' -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
try {
    $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    $info = [Diagnostics.ProcessStartInfo]::new((Join-Path $env:LOCALAPPDATA 'Xink\Xink.exe'), '--configure-stdin')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $process = [Diagnostics.Process]::Start($info)
    $process.StandardInput.WriteLine($user)
    $process.StandardInput.WriteLine($password)
    $process.StandardInput.Close()
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { throw '保存凭据失败' }
    $process.Dispose()
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
    $password = $null
    $secret.Dispose()
}
Write-Output '已使用当前 Windows 用户的 DPAPI 保存凭据。'
