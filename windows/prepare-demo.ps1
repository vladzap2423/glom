# Build the Windows login demo from this repository's release packages.
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    New-Item -ItemType Directory -Force -Path packages,wheels | Out-Null
    Copy-Item ../releases/PingVela.1.0.0-rc.2.nupkg,../releases/pingvela-runtime-1.0.0-rc.2.tgz packages/
    Copy-Item ../max-requirements.lock .
    py -3.12 -m pip download --only-binary=:all: --require-hashes -r max-requirements.lock -d wheels
    if ($LASTEXITCODE) { throw 'Python dependency download failed' }
    dotnet publish LoginDemo -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o App
    if ($LASTEXITCODE) { throw 'LoginDemo build failed' }
} finally { Pop-Location }
