$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $compiler /nologo /utf8output /target:exe "/out:$root\bin\Integration.exe" "/r:$root\bin\Xink.exe" /r:System.Net.Http.dll /r:System.Web.Extensions.dll "$root\tests\Integration.cs"
if ($LASTEXITCODE -ne 0) { throw 'Integration test compilation failed' }
& "$root\bin\Integration.exe"
if ($LASTEXITCODE -ne 0) { throw 'Integration tests failed' }
