$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
New-Item -ItemType Directory -Force -Path (Join-Path $root 'bin') | Out-Null
& (Join-Path $root 'make-icon.ps1')
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $compiler /nologo /target:winexe /platform:anycpu /optimize+ /utf8output "/out:$root\bin\Xink.exe" "/win32icon:$root\bin\xink.ico" "/win32manifest:$root\src\app.manifest" "/resource:$root\bin\notification-icon.png,Xink.Notification.png" /r:System.Management.dll /r:System.Net.Http.dll /r:System.Security.dll /r:System.Web.Extensions.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Xml.dll "$root\src\Xink.cs" "$root\src\NotificationCard.cs"
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
Get-Item (Join-Path $root 'bin\Xink.exe') | Select-Object FullName,Length
