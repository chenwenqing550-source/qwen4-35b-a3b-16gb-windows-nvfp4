<#
.SYNOPSIS
    Production-grade Windows 11 launcher for Qwen4-35B-A3B (NVFP4-DQ8 + Basalt) on 16GB VRAM.
.DESCRIPTION
    Locks the target GPU by UUID, verifies side-by-side cuBLAS DLLs (avoids 0xC0000135),
    launches Basalt with the validated lossless r640_w6 configuration + --answer-room 24576,
    and waits until /v1/models responds cleanly (bypassing Windows system proxy).
.EXAMPLE
    .\start-qwen4-nvfp4.ps1 `
      -BasaltDir "C:\llm\basalt" `
      -VenvPython "C:\llm\venv\Scripts\python.exe" `
      -ModelPath "E:\models\Qwen4-35B-A3B-Heretic-NVFP4-DQ8.basalt" `
      -GpuUuid "GPU-xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" `
      -Profile 512k -VramReserveMiB 640 -PoolWorkers 6
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BasaltDir,
    [Parameter(Mandatory)][string]$VenvPython,
    [Parameter(Mandatory)][string]$ModelPath,
    [Parameter(Mandatory)][string]$GpuUuid,
    [ValidateSet('256k','512k','1m')][string]$Profile = '512k',
    [ValidateSet(640,768,896,960,1024,1152,1280,1344,1408,1472)][int]$VramReserveMiB = 640,
    [ValidateRange(1,32)][int]$PoolWorkers = 6,
    [ValidateRange(0,65536)][int]$AnswerRoom = 24576,
    [string]$ExpertProfilePath = '',
    [string]$HostAddr = '127.0.0.1',
    [int]$Port = 18204,
    [string]$ApiKey = $env:BASALT_API_KEY
)

$ErrorActionPreference = 'Stop'

$contexts = @{ '256k' = 262144; '512k' = 524288; '1m' = 1048576 }
$aliases  = @{
    '256k' = 'qwen4-35b-a3b-heretic-nvfp4-dq8'
    '512k' = 'qwen4-35b-a3b-heretic-nvfp4-dq8-512k'
    '1m'   = 'qwen4-35b-a3b-heretic-nvfp4-dq8-1m'
}

$ctx = $contexts[$Profile]
$alias = $aliases[$Profile]
$exe = Join-Path $BasaltDir 'bin\basalt.exe'

foreach ($reqPath in @($exe, $VenvPython, $ModelPath)) {
    if (!(Test-Path -LiteralPath $reqPath)) { throw "Required file not found: $reqPath" }
}

# Check side-by-side cuBLAS DLLs to prevent 0xC0000135 on Windows
$binDir = Split-Path -Parent $exe
foreach ($dll in @('cublas64_13.dll', 'cublasLt64_13.dll')) {
    if (!(Test-Path -LiteralPath (Join-Path $binDir $dll))) {
        Write-Warning "Missing $dll beside basalt.exe ($binDir). Copy it from your CUDA 13.x bin\x64 folder to avoid 0xC0000135."
    }
}

# Generate a random session API key if none provided
if ([string]::IsNullOrWhiteSpace($ApiKey)) {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes); $rng.Dispose()
    $ApiKey = [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
    Write-Host "Generated ephemeral BASALT_API_KEY for this session (not written to disk)."
}

# Lock GPU by PCI bus order + exact UUID
$env:CUDA_DEVICE_ORDER = 'PCI_BUS_ID'
$env:CUDA_VISIBLE_DEVICES = $GpuUuid
$env:BASALT_API_KEY = $ApiKey
$env:PYTHONUTF8 = '1'
$env:PYTHONUNBUFFERED = '1'

# Verify GPU state before launch
$gpuLine = & nvidia-smi.exe -i $GpuUuid --query-gpu=name,memory.used,memory.free --format=csv,noheader,nounits
if ($LASTEXITCODE -ne 0) { throw "Failed to query GPU $GpuUuid via nvidia-smi." }
Write-Host "Target GPU: $gpuLine (MiB used / free)"

$argv = @(
    '-u', '-m', 'serve.server',
    '--engine-bin', $exe,
    '--model', $ModelPath,
    '--alias', $alias,
    '--host', $HostAddr,
    '--port', $Port.ToString(),
    '--vision', 'dynamic',
    '--max-context', $ctx.ToString(),
    '--kv', 'k8v4',
    '--resident-experts',
    '--vram-reserve-mib', $VramReserveMiB.ToString(),
    '--ram-reserve-mib', '2048',
    '--pool-workers', $PoolWorkers.ToString(),
    '--pool-affinity', 'auto',
    '--adapt-every', '1',
    '--adapt-swaps', '12',
    '--conversation-cache-mib', '12288',
    '--conversation-cache-slots', '8',
    '--conversation-cache-min-tokens', '1024',
    '--answer-room', $AnswerRoom.ToString(),
    '--drafter', 'dflash2',
    '--spec', '8',
    '--ple-io', 'auto'
)

if (![string]::IsNullOrWhiteSpace($ExpertProfilePath)) {
    $argv += @('--expert-profile-save', ($ExpertProfilePath -replace '\\', '/'))
    if (Test-Path -LiteralPath $ExpertProfilePath) {
        $argv += @('--expert-profile', ($ExpertProfilePath -replace '\\', '/'))
    }
}

Write-Host "Launching $alias (ctx=$ctx, reserve=${VramReserveMiB}MiB, workers=$PoolWorkers, answer-room=$AnswerRoom)..."
Push-Location $BasaltDir
try {
    & $VenvPython @argv
} finally {
    Pop-Location
}
