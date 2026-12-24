@echo off
setlocal
cd /d "%~dp0"
for /f "delims=" %%i in ('where node.exe 2^>nul') do if not defined PINGVELA_NODE set "PINGVELA_NODE=%%i"
if not defined PINGVELA_NODE goto node
"%PINGVELA_NODE%" -e "const [a,b]=process.versions.node.split('.').map(Number);process.exit(process.arch==='x64' && (a>22 || a===22 && b>=13) ? 0 : 1)"
if errorlevel 1 goto node
if not exist "node_modules\.pingvela-ok" (
  echo Preparing the local runtime...
  call npm.cmd ci --ignore-scripts --no-audit --no-fund
  if errorlevel 1 goto failed
  "%PINGVELA_NODE%" node_modules\@pingvela\runtime\vendor\verify.cjs
  if errorlevel 1 goto failed
  echo ok>node_modules\.pingvela-ok
)
if not exist ".max-env\.ready" (
  echo Preparing MAX with Python 3.12 x64...
  py -3.12 -m venv .max-env
  if errorlevel 1 goto nomax
  ".max-env\Scripts\python.exe" -m pip install --disable-pip-version-check --no-index --find-links wheels --only-binary=:all: --require-hashes -r max-requirements.lock
  if errorlevel 1 goto nomax
  echo ok>.max-env\.ready
)
:launch
start "" "%~dp0App\PingVelaLogin.exe"
exit /b
:nomax
echo MAX requires Python 3.12 x64 with the py launcher. WhatsApp is still available.
pause
goto launch
:node
echo Install Node.js x64 with npm, version 22.13 or newer. Then reopen Start.cmd.
pause
exit /b 1
:failed
echo Runtime setup failed. Check internet access and npm, then retry.
pause
exit /b 1
