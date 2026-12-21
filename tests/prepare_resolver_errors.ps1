param([Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$encoding=[Text.UTF8Encoding]::new($false)
$original=[IO.File]::ReadAllText((Join-Path $root 'tigr_net/linux/sys.tg')).Replace("`r`n","`n")
foreach($mode in @('alloc','submit')) {
    $source=$original
    if($mode -eq 'alloc') {
        $before='j: int = _l_calloc(1, _J_SIZE)'
        $after='j: int = 0'
    } else {
        $before='rc: int = int(_l_getaddrinfo_a(i32(1), j + _J_LIST, i32(1), 0))'
        $after='rc: int = -1'
    }
    if(-not $source.Contains($before)) { throw "Missing exact request failure seam: $mode" }
    $source=$source.Replace($before,$after)
    $stage=Join-Path $OutputDirectory $mode
    New-Item -ItemType Directory -Force $stage | Out-Null
    [IO.File]::WriteAllText((Join-Path $stage 'tigr_net_sys.tg'),$source,$encoding)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'test_resolver_errors.tg') -Destination (Join-Path $stage 'main.tg')
}
Write-Host "Prepared resolver failure controls under $OutputDirectory"
