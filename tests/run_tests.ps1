# Runs every test of tigr_net from a clean checkout.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 [-Daomai PATH] [-NoLinux]
# 1. tests/test_golden.tg   address parsing and formatting against Go net/netip golden vectors (daomai run)
# 2. tests/test_sockets.tg  real loopback sockets on ports the system picks (Windows native build)
# 3. the same socket test as a Linux x64 build run in WSL (skipped with -NoLinux or without WSL)
# 4. tests/test_features.tg (options, Unix sockets, interfaces, 600-socket poller, non-blocking dial and lookups) on Windows and Linux
# 5. tests/run_privileged.ps1: raw sockets, bind to device, multicast, ICMP sockets, interface golden in network namespaces (WSL, root; skipped with -NoLinux)
param([string]$Daomai = $(if ($env:DAOMAI) { $env:DAOMAI } else { 'daomai' }), [switch]$NoLinux)
$ErrorActionPreference = 'Continue'
if (-not $NoLinux) {
    $wslReady = $false
    try { & wsl.exe -e true *> $null; $wslReady = ($LASTEXITCODE -eq 0) } catch { }
    if (-not $wslReady) { $NoLinux = $true; Write-Host 'WSL distribution not available: Linux steps skipped' }
}
$root = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('tigr_net-tests-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $tmp | Out-Null
Set-Location $root
$fail = 0
Write-Host '== test_golden (daomai run)'
& $Daomai run --path $root tests/test_golden.tg; if ($LASTEXITCODE -ne 0) { $fail++ }
Write-Host '== test_sockets (windows-x64)'
& $Daomai build tests/test_sockets.tg --path $root -o "$tmp\ts.exe"
if ($LASTEXITCODE -ne 0) { $fail++ } else { & "$tmp\ts.exe"; if ($LASTEXITCODE -ne 0) { $fail++ } }
if (-not $NoLinux -and (Get-Command wsl -ErrorAction SilentlyContinue)) {
    Write-Host '== test_sockets (linux-x64 in WSL)'
    & $Daomai build tests/test_sockets.tg --target=linux --path "$root\tests\select_linux" --path $root -o "$tmp\ts_linux"
    if ($LASTEXITCODE -ne 0) { $fail++ } else {
        $drive = $tmp.Substring(0, 1).ToLower(); $rest = $tmp.Substring(2).Replace('\', '/')
        wsl -- bash -c "timeout 120 /mnt/$drive$rest/ts_linux"; if ($LASTEXITCODE -ne 0) { $fail++ }
    }
}
Write-Host '== test_copy_epoll (windows-x64)'
& $Daomai build tests/test_copy_epoll.tg --path $root -o "$tmp\tc.exe"
if ($LASTEXITCODE -ne 0) { $fail++ } else { & "$tmp\tc.exe"; if ($LASTEXITCODE -ne 0) { $fail++ } }
if (-not $NoLinux -and (Get-Command wsl -ErrorAction SilentlyContinue)) {
    Write-Host '== test_copy_epoll (linux-x64 in WSL)'
    & $Daomai build tests/test_copy_epoll.tg --target=linux --path "$root\tests\select_linux" --path $root -o "$tmp\tc_linux"
    if ($LASTEXITCODE -ne 0) { $fail++ } else {
        $drive = $tmp.Substring(0, 1).ToLower(); $rest = $tmp.Substring(2).Replace('\', '/')
        wsl -- bash -c "timeout 120 /mnt/$drive$rest/tc_linux"; if ($LASTEXITCODE -ne 0) { $fail++ }
    }
}
Write-Host '== test_features (windows-x64)'
Push-Location $tmp
& $Daomai build "$root\tests\test_features.tg" --path $root -o "$tmp\tf.exe"
if ($LASTEXITCODE -ne 0) { $fail++ } else { & "$tmp\tf.exe"; if ($LASTEXITCODE -ne 0) { $fail++ } }
Pop-Location
if (-not $NoLinux -and (Get-Command wsl -ErrorAction SilentlyContinue)) {
    Write-Host '== test_features (linux-x64 in WSL)'
    & $Daomai build tests/test_features.tg --target=linux --path "$root\tests\select_linux" --path $root -o "$tmp\tf_linux"
    if ($LASTEXITCODE -ne 0) { $fail++ } else {
        $drive = $tmp.Substring(0, 1).ToLower(); $rest = $tmp.Substring(2).Replace('\', '/')
        wsl -- bash -c "cd /tmp && timeout 120 /mnt/$drive$rest/tf_linux"; if ($LASTEXITCODE -ne 0) { $fail++ }
    }
    Write-Host '== privileged (network namespaces in WSL)'
    & powershell -NoProfile -ExecutionPolicy Bypass -File "$root\tests\run_privileged.ps1" -Daomai $Daomai; if ($LASTEXITCODE -ne 0) { $fail++ }
}
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
if ($fail -gt 0) { Write-Host "FAILED: $fail"; exit 1 }
Write-Host 'ALL PASSED'
