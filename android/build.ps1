param([switch]$Test)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    New-Item -ItemType Directory -Force build/classes, build/test-classes | Out-Null
    $sources = @(Get-ChildItem src/main/java,local/src -Recurse -Filter *.java | ForEach-Object { $_.FullName })
    javac --release 8 -encoding UTF-8 -d build/classes $sources
    if ($LASTEXITCODE) { throw 'SDK compilation failed' }
    jar cf build/pingvela.jar -C build/classes .
    if ($LASTEXITCODE) { throw 'JAR packaging failed' }
    if ($Test) {
        $tests = @(Get-ChildItem src/test/java,local/test -Recurse -Filter *.java | ForEach-Object { $_.FullName })
        javac --release 8 -encoding UTF-8 -cp build/pingvela.jar -d build/test-classes $tests
        if ($LASTEXITCODE) { throw 'Test compilation failed' }
        java -cp 'build/pingvela.jar;build/test-classes' io.pingvela.sdk.SdkTest
        if ($LASTEXITCODE) { throw 'SDK tests failed' }
        java -cp 'build/pingvela.jar;build/test-classes' io.pingvela.local.TelegramTest
        if ($LASTEXITCODE) { throw 'Local Telegram tests failed' }
    }
} finally {
    Pop-Location
}
