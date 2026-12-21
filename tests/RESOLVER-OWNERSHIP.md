# Native resolver ownership gates

Run from a clean checkout with an absolute compiler path and a new output path:

```powershell
./tests/run_resolver.ps1 -Daomai /path/to/daomai.exe -OutputDirectory /new/gate-directory -ThreadModule /path/to/tigr_thread
```

Windows runs Windows and Linux (WSL) by default. Native Linux runs Linux only.
`-Target Windows` selects the Windows smoke. A normal installed SDK discovers
its runtime automatically. For an explicitly recorded raw compiler diagnostic,
`-RuntimeSupportDirectory` must name the matching parent containing `rt/`, not
`rt/` itself: the latter shadows public modules such as `time` with private
runtime implementation files. Keep such source diagnostics separate from final
published-SDK qualification.

All executable fixtures are Tigr. PowerShell only prepares isolated syscall
controls, builds/runs them with deadlines, and writes receipts. It refuses to
reuse an evidence directory. A nonzero child status or timeout fails the gate;
`verification.json` records the functional verdict, compiler SHA-256, module
source hashes, exact invocations and terminal statuses even on failure.

| Fixture | Coverage |
| --- | --- |
| `test_resolver_lifetime.tg` | literal, real localhost lookup, immediate/repeated cancel, completed result, 1/10/100 rounds, final outstanding/deferred zero |
| `test_resolver_system.tg` | real libc completion and release without the managed public adapter |
| `test_resolver_controls.tg` | production native registry with only `gai_error` replaced: success/error completion, ongoing request retention, fair queue rotation, 4,096-job admission including deferred jobs, maximum 256 inspections per call |
| `test_resolver_errors.tg` | production public adapter and system layer with only request allocation or submission forced to fail; 1/10/100 rounds must return the reservation |
| `test_resolver_threads.tg` | 1/4/8/72 actual pthreads, 100 rounds per thread, raw atomic completion counter, joins followed by bounded drain |

The status controls use separately allocated, explicitly owned request records;
they never submit those records to glibc. The real fixtures resolve only
`localhost` and a numeric literal. Failure controls do not submit DNS at all.

## Why cancellation leaves the underlying lookup running

The old end path abandoned a request when native cancellation failed. A first
deferred-queue diagnostic also exposed a different case on glibc 2.41:
`gai_cancel` returned `EAI_CANCELED` while `gai_error` remained `EAI_INPROGRESS`,
so waiting for a terminal status after native cancellation never drained.
The public return-value contract distinguishes cancellation from ongoing work;
the [glibc 2.41 cancellation implementation](https://github.com/bminor/glibc/blob/glibc-2.41/resolv/gai_cancel.c)
and [request removal](https://github.com/bminor/glibc/blob/glibc-2.41/resolv/gai_misc.c)
explain the observed dequeue/status difference. No implementation code from
glibc is copied into this module.

Logical cancellation now returns `ABORTED` to the caller and transfers the still
running request to the module queue. Natural completion makes the request and
result reclaimable. Admission remains bounded throughout. There is no hidden
reaper thread, forced free, or write to glibc's private status fields.

## Qualification limits

An explicit cancellation/completion contract is required. Native automatic
observable destructor drops are not assumed: an early attempted `__del__`
addition failed the scope-exit control and was removed. A caller that discards
an unfinished job without `cancel()` has not fulfilled the API contract.

The fixture runner's PASS is functional. Inspect native allocation counters and
measure steady RSS separately; zero outstanding DNS requests alone does not
prove zero managed leaks or zero libc allocator retention. Repeated thread
creation also requires its own TLS teardown/RSS gate. Production workers should
remain long-lived. This suite is not a 200,000-WebSocket or physical-egress test.
