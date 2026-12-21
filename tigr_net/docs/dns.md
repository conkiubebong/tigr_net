# Name resolution

`dial`, `listen` and `dial_udp` accept names. You can also look names up yourself.

| Call | Meaning |
|---|---|
| `resolve(host)` -> `Resolved` | `ips` and `err`. Blocking system resolver; a literal never asks the system |
| `resolve_start(host)` -> `ResolveJob` | `poll()` (0 running, 1 done, or `-code`), `wait(timeout_ms)`, `result()`, `cancel()` |
| `resolve_reap(max_jobs=64)` -> `int` | inspect a bounded batch of cancelled Linux jobs and return the number reclaimed; Windows returns 0 |
| `resolve_stats()` -> `list[int]` | `[limit, outstanding, deferred, reaped]`; Windows returns four zeros |
| `hosts_set(host, ips)`, `hosts_get(host)` | names your program resolved itself; `resolve` and `dial` use them before the system resolver. An empty list removes the name |
| `dial_ips(ips, port, timeout_ms, opts)` | connect to addresses you already have |

`resolve_start` is asynchronous on Linux only: the system resolver runs on a glibc helper thread (`getaddrinfo_a`), so `/etc/hosts` and nsswitch keep working. On Windows the lookup completes inside `resolve_start` and `poll()` returns 1 at once.

After `cancel()`, the result has `err == -ABORTED`.

Linux cancellation stops the caller waiting; the underlying NSS lookup continues.
The module retains that native request until `gai_error` reports completion, then
releases both its result and request storage. It does not call `gai_cancel`:
glibc 2.41 can report successful queued cancellation without publishing a terminal
request status. Consume every started job by polling it to completion
or calling `cancel()` before discarding it. There is no automatic scope-exit
close contract. Keep each job on its owning thread; `ResolveJob` is not a shared
mutable object.

There are at most 4,096 native asynchronous requests per process, including
cancelled requests still running. Admission at that limit returns `-AGAIN` in
the completed job result. Literals and `hosts_set` entries need no reservation.
This bounds the module's request records; glibc/NSS can allocate additional
resolver state of their own.

Call `resolve_reap()` periodically from a long-running event loop and after
joining lookup workers. A call inspects at most 256 deferred requests even if
given a larger budget. It never waits for DNS completion, and rotates running
requests so they cannot hide completed requests behind them. Starting a lookup
and polling one also perform small reap batches. With no calls into the module,
completed deferred requests stay owned until the next pump or process exit;
there is no hidden maintenance thread. A drain deadline must not force-free a
request glibc is still using.

```tigr
from tigr_net import ResolveJob, Resolved, resolve_start, resolve, hosts_set, parse_ip, err_name

def main() -> None:
    hosts_set("db.internal", [parse_ip("127.0.0.1")])
    print(resolve("db.internal").ips[0].text())     # 127.0.0.1

    job: ResolveJob = resolve_start("localhost")
    job.wait(5000)
    r: Resolved = job.result()
    print(err_name(r.err))                          # OK

main()
```

This is the hook for a custom resolver such as a DNS or DNS-over-HTTPS module: resolve, store with `hosts_set`, then `dial("name:port")`.
