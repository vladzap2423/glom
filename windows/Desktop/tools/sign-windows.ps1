param([Parameter(Mandatory)][string]$File,[string]$FromVersion)
$ErrorActionPreference='Stop'
$File=(Resolve-Path -LiteralPath $File).Path
$version=(Get-Item -LiteralPath $File).VersionInfo.ProductVersion
$expected=if($FromVersion){"Glom-$FromVersion-to-$version-Delta-x64.exe"}else{"Glom-$version-Setup-x64.exe"}
if((Split-Path $File -Leaf) -ne $expected){throw 'Unexpected installer name or version'}
$key=Join-Path $env:LOCALAPPDATA 'Glom-build/release-ed25519.dpapi'
if (!(Test-Path -LiteralPath $key)) {
  $key=Join-Path $env:LOCALAPPDATA 'PingVela-build/release-ed25519.dpapi'
}
$bytes=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($key),$null,'CurrentUser')
try {
  $params=@($File,$version)
  if($FromVersion){$params+=$FromVersion}
  [Convert]::ToBase64String($bytes) | node (Join-Path $PSScriptRoot 'sign-windows.cjs') @params
  if($LASTEXITCODE){throw 'Signing failed'}
}finally{[Array]::Clear($bytes)}
