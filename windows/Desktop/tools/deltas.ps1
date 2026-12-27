# Build direct upgrades from every supported release. Never publish here.
param([Parameter(Mandatory)][string]$Target)
$ErrorActionPreference='Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
  $version=(Get-Content package.json -Raw | ConvertFrom-Json).version
  $targetDir=(Resolve-Path -LiteralPath $Target).Path
  $bases=Get-Content tools/delta-bases.json -Raw | ConvertFrom-Json -AsHashtable
  $versionOf = {
    param([string]$dir)
    $v=(Get-Item -LiteralPath (Join-Path $dir 'PingVela.exe')).VersionInfo.ProductVersion
    $app=node -e "console.log(JSON.parse(require('@electron/asar').extractFile(process.argv[1],'package.json')).version)" (Join-Path $dir 'resources/app.asar')
    if($LASTEXITCODE -or $app -ne $v){throw "Inconsistent build: $dir"}
    return $v
  }
  if((& $versionOf $targetDir) -ne $version){throw 'Wrong target version'}
  foreach($from in $bases.Keys){
    if([version]$from -ge [version]$version){continue}
    $dir=Join-Path 'out' $bases[$from]
    if((& $versionOf $dir) -ne $from){throw "Wrong base version $from"}
  }
  foreach($from in $bases.Keys){
    if([version]$from -ge [version]$version){continue}
    $dir=Join-Path 'out' $bases[$from]
    $file="../../releases/PingVela-$from-to-$version-Delta-x64.exe"
    if(Test-Path -LiteralPath "$file.json"){throw "Already signed: $file"}
    node tools/delta.mjs $from $version $dir $targetDir
    if($LASTEXITCODE){throw "Delta build failed: $from"}
    & ./tools/sign-windows.ps1 -File $file -FromVersion $from
  }
  node tools/finish-release.mjs $targetDir
  if($LASTEXITCODE){throw 'Release verification failed'}
} finally {Pop-Location}
