param([Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$encoding=[Text.UTF8Encoding]::new($false)
$source=[IO.File]::ReadAllText((Join-Path $root 'tigr_net/linux/resolve_jobs.tg')).Replace("`r`n","`n")
foreach($name in @('error')) {
    $external="@extern(`"C`", dll=`"libc.so.6`", name=`"gai_$name`")`ndef _$name(job: int) -> i32:`n    pass"
    $replacement="def _$name(job: int) -> i32:`n    return control_$name(job)"
    if(-not $source.Contains($external)) { throw "Missing exact resolver syscall seam: $name" }
    $source=$source.Replace($external,$replacement)
}
$source="from resolver_control_backend import error as control_error`n"+$source
$module=Join-Path $OutputDirectory 'tigr_net/linux'
New-Item -ItemType Directory -Force $module | Out-Null
[IO.File]::WriteAllText((Join-Path $module 'resolve_jobs.tg'),$source,$encoding)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'resolver_control_backend.tg') -Destination $OutputDirectory
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'test_resolver_controls.tg') -Destination (Join-Path $OutputDirectory 'main.tg')
Write-Host "Prepared resolver controls under $OutputDirectory"
