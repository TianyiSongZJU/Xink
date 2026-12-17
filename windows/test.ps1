$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $compiler /nologo /target:exe "/out:$root\bin\Tests.exe" "/r:$root\bin\Xink.exe" /r:System.Net.Http.dll /r:System.Web.Extensions.dll "$root\tests\Tests.cs"
if ($LASTEXITCODE -ne 0) { throw 'Test compilation failed' }
& "$root\bin\Tests.exe"
if ($LASTEXITCODE -ne 0) { throw 'Tests failed' }
