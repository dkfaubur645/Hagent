param(
  [string]$DevEcoHome = "$env:LOCALAPPDATA\Programs\DevEco Studio"
)
$ErrorActionPreference = 'Stop'
$dev = (Resolve-Path -LiteralPath $DevEcoHome).Path
$env:DEVECO_SDK_HOME = Join-Path $dev 'sdk'
$env:JAVA_HOME = Join-Path $dev 'jbr'
$env:NODE_HOME = Join-Path $dev 'tools\node'
$env:PATH = "$dev\jbr\bin;$dev\tools\node;$dev\tools\ohpm\bin;$env:PATH"
Push-Location -LiteralPath $PSScriptRoot
try {
  & "$dev\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default --no-daemon
  if ($LASTEXITCODE -ne 0) { throw "Hvigor build failed ($LASTEXITCODE)" }
} finally {
  Pop-Location
}
