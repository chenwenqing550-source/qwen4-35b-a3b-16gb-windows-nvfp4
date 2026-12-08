<#
.SYNOPSIS
    Verify zero Windows WDDM implicit paging (Dedicated == Local), VRAM ceiling, and active PCIe link
    for a running basalt.exe process.
.EXAMPLE
    .\check-wddm-paging.ps1 -GpuUuid "GPU-xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" -Samples 12 -MaxUsedMiB 15650
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$GpuUuid,
    [int]$Samples = 12,
    [int]$IntervalMs = 800,
    [int]$MaxUsedMiB = 15650
)

$ErrorActionPreference = 'Stop'

$procs = @(Get-Process -Name basalt -ErrorAction SilentlyContinue)
if ($procs.Count -ne 1) {
    throw "Expected exactly 1 running basalt.exe process, found $($procs.Count)."
}
$engPid = $procs[0].Id
$cmdLine = (Get-CimInstance Win32_Process -Filter "ProcessId=$engPid").CommandLine
Write-Host "Inspecting basalt.exe PID=$engPid Priority=$($procs[0].PriorityClass)"

if ($cmdLine -match '--(?:route-tail-skip|relaxed-drafting|route-prior)') {
    Write-Warning "Lossy option detected in CommandLine!"
} else {
    Write-Host "Lossless flag check: PASS (no route-tail-skip / relaxed-drafting / route-prior)"
}

$pat = "pid_${engPid}_*"
$paths = @(
    "\GPU Process Memory($pat)\Dedicated Usage",
    "\GPU Process Memory($pat)\Local Usage"
)

$peakUsed = 0
$maxEvictedBytes = [int64]0
$validSamples = 0

for ($i = 1; $i -le $Samples; $i++) {
    $line = & nvidia-smi.exe -i $GpuUuid --query-gpu=memory.used,memory.free,pcie.link.gen.current,pcie.link.width.current --format=csv,noheader,nounits
    $used, $free, $gen, $width = ($line -split ',\s*') | ForEach-Object { [int]$_ }
    if ($used -gt $peakUsed) { $peakUsed = $used }

    $evThis = [int64]0
    $cs = (Get-Counter -Counter $paths -ErrorAction SilentlyContinue).CounterSamples
    foreach ($grp in @($cs | Group-Object InstanceName)) {
        $ded = $grp.Group | Where-Object Path -Like '*\dedicated usage' | Select-Object -First 1
        $loc = $grp.Group | Where-Object Path -Like '*\local usage' | Select-Object -First 1
        if ($null -ne $ded -and $null -ne $loc -and $ded.CookedValue -gt 0) {
            $validSamples++
            $ev = [math]::Max(0, [int64]($ded.CookedValue - $loc.CookedValue))
            if ($ev -gt $evThis) { $evThis = $ev }
            if ($ev -gt $maxEvictedBytes) { $maxEvictedBytes = $ev }
        }
    }
    Write-Host ("[{0,2}/{1}] VRAM={2} MiB (free {3} MiB) | PCIe=Gen{4} x{5} | WDDM evicted={6:N2} MiB" -f $i, $Samples, $used, $free, $gen, $width, ($evThis / 1MB))
    Start-Sleep -Milliseconds $IntervalMs
}

Write-Host "`n=== SUMMARY ==="
Write-Host ("Peak VRAM: {0} MiB (limit {1} MiB) | Valid WDDM samples: {2} | Max evicted: {3:N2} MiB" -f $peakUsed, $MaxUsedMiB, $validSamples, ($maxEvictedBytes / 1MB))

if ($validSamples -eq 0) { throw "No non-zero WDDM GPU Process Memory counters observed." }
if ($maxEvictedBytes -gt 0) { throw "WDDM paging detected! Increase --vram-reserve-mib in 128 MiB steps until evicted == 0." }
if ($peakUsed -gt $MaxUsedMiB) { throw "Peak VRAM $peakUsed MiB exceeded threshold $MaxUsedMiB MiB." }
Write-Host "RESULT: PASS (Zero WDDM paging, within VRAM budget)"
