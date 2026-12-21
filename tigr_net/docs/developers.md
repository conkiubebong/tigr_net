# Developing tigr_net

## Design

- **One logic, two system layers.** `sock.tg` contains no operating system call. `windows/sys.tg` and `linux/sys.tg` expose the same `sys_*` functions with portable error codes.
- **Payload through one native scratch block** per layer; a call copies only the bytes moved.
- **No threads in the module:** sockets are non-blocking, blocking calls poll against an absolute deadline, and `Poller` is the concurrency model. (The Linux `resolve_start` uses a glibc helper thread.)
- **Go semantics** (write writes all, absolute deadlines, `read` returns 0 at end of stream, `dial` tries every address) and a token based `Poller` in the style of `mio`.
- **Errors are ints,** not exceptions.
- Written in the subset the Linux back end compiles: no module `global`, no virtual calls, no floats, no `bytearray(n)` or `resize`. libc blocks come from `calloc`.

A custom system layer must provide every `sys_*` function that `sock.tg` imports from `tigr_net_sys`; see [`linux/sys.tg`](../linux/sys.tg).

## Compiler limits worked around

Recorded with DaoMai 0.2.4:

- No way to choose code by target, hence `tigr_net_sys.tg`.
- Linux back end: `mem.alloc` followed by `mem.write_u8` crashed; virtual method calls, `global` writes, `bytearray(n)` and `resize` were rejected; a `list[u8]` argument of a libc `@extern` crashed at the call.

## Tests

The tests are in the repository, not in the installed package.

```sh
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 -Daomai path\to\daomai.exe
```

`-NoLinux` skips the WSL parts.

| Test | Checks |
|---|---|
| `tests/test_golden.tg` | address parsing, text, classification, prefixes and host:port against `tests/vectors/golden.tsv`, produced by Go (`tests/golden/gen.go`) |
| `tests/test_sockets.tg` | real loopback sockets on Windows and Linux |
| `tests/test_features.tg` | options, Unix sockets, interfaces, a 600 socket `Poller`, non-blocking connect and lookup; no lookup leaves the machine |
| `tests/run_resolver.ps1` | bounded cancellation ownership, failure controls and real 1/4/8/72-thread lifecycle; see [gate details](../../tests/RESOLVER-OWNERSHIP.md) |
| `tests/run_privileged.ps1` | as root in WSL network namespaces: raw ICMP, ICMP sockets, bind to device, mark, multicast, and the interface listing against Go |

`tests/golden/rust_check.rs` is a second oracle. When it was run (rustc 1.100.1), Rust `std::net` agreed with Go on the non-zone address rows of the corpus; Rust's standard library does not accept IPv6 zones.

## Performance

`tests/bench.tg` measures loopback throughput and address parsing:

```sh
daomai build tests/bench.tg -o bench.exe
```

Recorded with DaoMai 0.2.4, one machine, loopback, 64 KiB chunks:

| | windows-x64 | linux-x64 (WSL2) |
|---|---|---|
| TCP loopback, one process, `try_write` and `try_read` | 151-159 MB/s | 140-166 MB/s |
| parse IPv6, format, parse `ip:port` | 106,000-112,000 per second | 138,000-163,000 per second |

## Compatibility

Version 0.2.0 only added names to 0.1. A program with its own `tigr_net_sys.tg` containing `from tigr_net.linux.sys import *` keeps working. The `Poller` limit of 255 sockets from 0.1 is gone. `now_us` and `sleep_ms` came in 0.2.1.

Modules checked against 0.2 as needing no change: `tigr_dns`, `tigr_websocket`, `tigr_http`, `tigr_task` and `tigr_proxy`.

## Origin

The address model and text rules are a port of Go `net/netip`, `net.SplitHostPort` and `net.JoinHostPort` (BSD-3-Clause, [`LICENSE-UPSTREAM`](../LICENSE-UPSTREAM)). The socket and readiness design draws on Rust `std::net`, `socket2` and `mio`; no code of those crates is copied. The interface listing follows Go `net.Interfaces`; the Rust crates `if-addrs` and `netdev` were read for the field set. The option surface follows `socket2` and Go `net.ListenConfig.Control`.

tigr_net itself is MIT or Apache-2.0 ([`LICENSE-MIT`](../LICENSE-MIT), [`LICENSE-APACHE`](../LICENSE-APACHE)).
