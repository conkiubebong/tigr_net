param(
    [Parameter(Mandatory=$true)][string]$Daomai,
    [Parameter(Mandatory=$true)][string]$OutputDirectory,
    [string]$RuntimeSupportDirectory='',
    [string]$ThreadModule='',
    [ValidateSet('Auto','Windows','Linux','Both')][string]$Target='Auto'
)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$windowsHost=[Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
if($Target -eq 'Auto') { $Target=if($windowsHost){'Both'}else{'Linux'} }
if(-not $windowsHost -and $Target -ne 'Linux') { throw 'Windows execution requires a Windows host.' }
$output=[IO.Path]::GetFullPath($OutputDirectory)
if(Test-Path -LiteralPath $output) { throw 'Use a new output directory; existing evidence is preserved.' }
New-Item -ItemType Directory -Path $output | Out-Null
$encoding=[Text.UTF8Encoding]::new($false)
$receipts=[Collections.Generic.List[object]]::new()
$passed=$false

function Invoke-Recorded([string]$Executable,[string[]]$Arguments,[string]$Name,[int]$TimeoutSeconds=90) {
    $start=[Diagnostics.ProcessStartInfo]::new()
    $start.FileName=$Executable
    $quoted=@(foreach($argument in $Arguments) {
        if($argument.Contains('"') -or $argument.Contains("`n") -or $argument.Contains("`r")) { throw 'Unsupported quote/newline in native argument.' }
        if($argument -match '[\s]' -or $argument.Length -eq 0) { '"'+$argument+'"' } else { $argument }
    })
    if($null -ne $start.GetType().GetProperty('ArgumentList')) {
        foreach($argument in $Arguments) { $start.ArgumentList.Add($argument) }
    } else { $start.Arguments=$quoted -join ' ' }
    $start.WorkingDirectory=$output
    $start.UseShellExecute=$false
    $start.CreateNoWindow=$true
    $start.RedirectStandardOutput=$true
    $start.RedirectStandardError=$true
    $process=[Diagnostics.Process]::new()
    $process.StartInfo=$start
    if(-not $process.Start()) { throw "Could not start $Name" }
    $stdout=$process.StandardOutput.ReadToEndAsync()
    $stderr=$process.StandardError.ReadToEndAsync()
    $timedOut=-not $process.WaitForExit($TimeoutSeconds*1000)
    if($timedOut) { $process.Kill(); $process.WaitForExit() }
    [IO.File]::WriteAllText((Join-Path $output "$Name.stdout.log"),$stdout.GetAwaiter().GetResult(),$encoding)
    [IO.File]::WriteAllText((Join-Path $output "$Name.stderr.log"),$stderr.GetAwaiter().GetResult(),$encoding)
    $code=$process.ExitCode
    $process.Dispose()
    $receipts.Add([pscustomobject]@{name=$Name;executable=$Executable;arguments=$Arguments;exit_code=$code;timeout=$timedOut})
    if($timedOut -or $code -ne 0) { throw "$Name failed; see its preserved logs." }
}

function Build-Fixture([string]$Entry,[string]$Binary,[string]$Platform,[string[]]$ExtraPaths=@()) {
    $arguments=@('build',$Entry,"--target=$Platform",'--strict','--release','--mem-stats','--path',$root)
    if($RuntimeSupportDirectory) { $arguments+=@('--path',$RuntimeSupportDirectory) }
    if($ThreadModule) { $arguments+=@('--path',$ThreadModule) }
    foreach($path in $ExtraPaths) { $arguments+=@('--path',$path) }
    $arguments+=@('-o',$Binary)
    Invoke-Recorded $Daomai $arguments ((Split-Path $Binary -Leaf)+'-build') 120
}

function Run-Fixture([string]$Binary,[string[]]$Arguments,[string]$Name,[string]$Platform) {
    if($Platform -eq 'Linux') {
        if($windowsHost) {
            $linuxPath=& wsl --exec wslpath -u $Binary
            if($LASTEXITCODE -ne 0) { throw 'wslpath failed.' }
            Invoke-Recorded 'wsl.exe' (@('--exec','timeout','60s',$linuxPath.Trim())+$Arguments) $Name 75
        } else { Invoke-Recorded 'timeout' (@('60s',$Binary)+$Arguments) $Name 75 }
    } else { Invoke-Recorded $Binary $Arguments $Name 60 }
}

try {
    Invoke-Recorded $Daomai @('--version') 'compiler-version' 10
    $platforms=if($Target -eq 'Both'){@('Windows','Linux')}else{@($Target)}
    foreach($platform in $platforms) {
        $stage=Join-Path $output $platform.ToLowerInvariant()
        New-Item -ItemType Directory -Path $stage | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'test_resolver_lifetime.tg') -Destination (Join-Path $stage 'main.tg')
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'resolver_lifetime_parts.tg') -Destination $stage
        if($platform -eq 'Linux') { [IO.File]::WriteAllText((Join-Path $stage 'tigr_net_sys.tg'),"from tigr_net.linux.sys import *`n",$encoding) }
        $binary=Join-Path $stage $(if($platform -eq 'Windows'){'resolver-lifetime.exe'}else{'resolver-lifetime'})
        Build-Fixture (Join-Path $stage 'main.tg') $binary $platform.ToLowerInvariant()
        foreach($rounds in @(1,10,100)) { Run-Fixture $binary @([string]$rounds) ("$platform-lifetime-$rounds") $platform }
        if($platform -eq 'Linux') {
            $control=Join-Path $output 'controls'
            & (Join-Path $PSScriptRoot 'prepare_resolver_controls.ps1') -OutputDirectory $control
            $binary=Join-Path $control 'resolver-controls'
            # The generated package shadows only the resolver status call.
            Build-Fixture (Join-Path $control 'main.tg') $binary 'linux' @($control)
            Run-Fixture $binary @() 'Linux-controls' 'Linux'
            $binary=Join-Path $stage 'resolver-system'
            Build-Fixture (Join-Path $PSScriptRoot 'test_resolver_system.tg') $binary 'linux'
            Run-Fixture $binary @() 'Linux-system' 'Linux'
            $errors=Join-Path $output 'errors'
            & (Join-Path $PSScriptRoot 'prepare_resolver_errors.ps1') -OutputDirectory $errors
            foreach($mode in @('alloc','submit')) {
                $directory=Join-Path $errors $mode
                $binary=Join-Path $directory "resolver-errors-$mode"
                Build-Fixture (Join-Path $directory 'main.tg') $binary 'linux'
                foreach($rounds in @(1,10,100)) { Run-Fixture $binary @($mode,[string]$rounds) "Linux-errors-$mode-$rounds" 'Linux' }
            }
            $binary=Join-Path $stage 'resolver-threads'
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'test_resolver_threads.tg') -Destination (Join-Path $stage 'threads.tg')
            Build-Fixture (Join-Path $stage 'threads.tg') $binary 'linux'
            foreach($count in @(1,4,8,72)) { Run-Fixture $binary @([string]$count) ("Linux-threads-$count") 'Linux' }
        }
    }
    $passed=$true
} finally {
    $source=@(Get-ChildItem -LiteralPath (Join-Path $root 'tigr_net') -Filter '*.tg' -Recurse | Sort-Object FullName | ForEach-Object { [pscustomobject]@{path=$_.FullName.Substring($root.Length+1);sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()} })
    [pscustomobject]@{functional_status=$(if($passed){'PASS'}else{'FAIL'});compiler=$Daomai;compiler_sha256=(Get-FileHash -LiteralPath $Daomai -Algorithm SHA256).Hash.ToLowerInvariant();runtime_support=$RuntimeSupportDirectory;source=$source;receipts=$receipts} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $output 'verification.json') -Encoding utf8
}
Write-Host 'Resolver native gates PASS; review allocation counters and long-run RSS separately.'
