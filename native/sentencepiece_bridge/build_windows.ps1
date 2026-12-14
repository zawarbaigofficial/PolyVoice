$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Resolve-Path (Join-Path $ScriptDir "..\..")
$BuildDir = Join-Path $ScriptDir "build-windows-x64"

Write-Host "==> Configuring sentencepiece_bridge for Windows x64..."
cmake -S $ScriptDir -B $BuildDir -A x64

Write-Host "==> Building Release DLL..."
cmake --build $BuildDir --config Release --target sentencepiece_bridge

$DllSource = Join-Path $BuildDir "Release\sentencepiece_bridge.dll"
if (-not (Test-Path $DllSource)) {
  throw "Expected DLL not found at $DllSource"
}

$WindowsBinDir = Join-Path $RepoRoot "windows\native\x64"
New-Item -ItemType Directory -Force -Path $WindowsBinDir | Out-Null
Copy-Item -Force $DllSource (Join-Path $WindowsBinDir "sentencepiece_bridge.dll")

Write-Host "Installed $WindowsBinDir\sentencepiece_bridge.dll"
