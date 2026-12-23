# TCP

## Connect and listen

| Call | Meaning |
|---|---|
| `dial(addr, timeout_ms)` -> `Conn` | `"host:port"` (literal, `[v6]:port` or name). Every resolved address is tried, sharing the timeout. TCP_NODELAY is on. A negative timeout means no limit. An empty host means `127.0.0.1` |
| `dial_sockaddr(SockAddr, timeout_ms)` | connect to a parsed address |
| `dial_ips(ips, port, timeout_ms, opts)` | connect to the first already resolved address that accepts |
| `dial_opts(addr, timeout_ms, opts)`, `dial_sockaddr_opts(to, timeout_ms, opts)` | with [socket options](options.md) |
| `listen(addr, backlog)` -> `Listener` | `"127.0.0.1:0"` picks a free port. `":8080"` listens on all interfaces, dual stack, or IPv4 only when the system has no IPv6 |
| `listen_opts(addr, backlog, opts)` | with options applied before bind |

`Listener` methods: `accept()`, `try_accept()`, `set_deadline(ms)`, `addr()`, `set_opt`, `get_opt`, `bind_device`, `close()`. `accept` returns a `Conn`; check its `err`.

On Linux a listener sets `SO_REUSEADDR`, so the port can be bound again right after a close. It is never set on Windows, where it would let another program take over the port.

## Conn

| Method | Meaning |
|---|---|
| `read(buf, off, n)` | wait until the read deadline: bytes `> 0`, `0` when the peer closed, or `-code` |
| `read_full(buf, off, n)` | exactly `n` bytes or `-EOF`; `count` holds what arrived |
| `write(buf, off, n)` | all `n` bytes before the write deadline; `count` holds what was sent, also after a failure |
| `write_text(s)` | `write` of the UTF-8 bytes of `s` |
| `try_read`, `try_write` | one non-blocking attempt, `-WOULDBLOCK` when nothing can move; see [event loops](event-loop.md) |
| `wait_readable(timeout_ms)` | 1 when a read would not block, 0 on timeout, or `-code` |
| `set_deadline(ms)`, `set_read_deadline`, `set_write_deadline` | deadline `ms` from now; negative clears it |
| `shutdown_write()` | send FIN; the peer's `read` then returns 0 |
| `local_addr()`, `remote_addr()` | `SockAddr` |
| `set_nodelay(on)`, `set_keepalive(on)`, `set_keepalive_period(idle_s, interval_s, count)`, `set_buffers(rcv, snd)`, `set_ttl(n)`, `set_opt`, `get_opt`, `bind_device` | see [options](options.md) |
| `close()` | a second call returns `-CLOSED` |

Buffers are `list[u8]`. A range outside the buffer returns `-INVAL`. A single `read`, `try_read` or `try_write` moves at most 65536 bytes.

A deadline is a fixed instant, not a per-call timeout: set it again before each operation that should get fresh time. `deadline_after(ms)` and `remaining_ms(deadline)` work on the same clock, `now_ms()`.

## Example: deadline and end of stream

```tigr
from tigr_net import Conn, Listener, listen, dial, err_name

def main() -> None:
    ln: Listener = listen("127.0.0.1:0", 4)
    client: Conn = dial("127.0.0.1:" + str(ln.addr().port), 3000)
    server: Conn = ln.accept()
    buf: list[u8] = [u8(0), u8(0), u8(0), u8(0)]

    server.set_read_deadline(100)
    print(err_name(server.read(buf, 0, 4)))       # TIMEOUT

    client.write_text("hi")
    client.shutdown_write()
    server.set_read_deadline(3000)
    print(err_name(server.read_full(buf, 0, 4)))  # EOF
    print(server.count)                           # 2
    print(server.read(buf, 0, 4))                 # 0

    client.close()
    server.close()
    ln.close()

main()
```

## Wrappers

`read`, `write`, `close`, the deadline methods, `local_addr` and `remote_addr` are the interface that layers such as TLS, proxies or WebSocket should mirror. It is a documented contract, not a base class, because the Linux back end of DaoMai 0.2.4 rejected virtual method calls.

## Forwarding without copies

`Conn.try_read_raw(addr, n)` and `Conn.try_write_raw(addr, n)` read into and write from a block
the caller owns (`mem.alloc`). The bytes never pass through a `list[u8]`, which makes a relay
several times faster (`tests/bench_relay.tg`). The block must hold at least `n` bytes.
