#Requires -Version 5.1
param()

$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Build the MSVC artifacts on Windows using the Visual Studio C++ toolchain.'
}

Push-Location (Join-Path $PSScriptRoot '..')
try {
    Get-Command perl -ErrorAction Stop | Out-Null
    $target = 'x86_64-pc-windows-msvc'
    cargo build --offline --locked --release --target-dir target --target $target
    if ($LASTEXITCODE -ne 0) { throw "Cargo build failed ($LASTEXITCODE)." }

    $source = Join-Path (Join-Path 'target' $target) 'release'
    $output = Join-Path 'target' 'windows-release'
    New-Item -ItemType Directory -Force $output | Out-Null
    foreach ($name in @('pingvela_core.dll', 'pingvela_core.dll.lib', 'pingvela_core.lib')) {
        Copy-Item (Join-Path $source $name) $output
    }
    Copy-Item 'include/pingvela_core.h' $output
} finally {
    Pop-Location
}
