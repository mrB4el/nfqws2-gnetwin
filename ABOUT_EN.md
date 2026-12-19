# What Gnetwin is for

[Installation and setup](README_EN.md) · [Русский](ABOUT.md)

Google Play opens, but an app update stalls after a few percent. YouTube shows thumbnails, but playback takes a long time to resume after seeking. In both cases, the interface and the actual download may use different servers and protocols. Opening a page tells you little about whether a large transfer will finish.

Gnetwin targets one specific case: **long-lived TCP connections to selected Google CDN networks on Keenetic routers running Entware and nfqws2**. It supplements a working configuration rather than replacing it. It requires no separate VPN server and does not change traffic routes.

## Why the first few packets may not be enough

At the start of a TCP connection, the endpoints negotiate receive window scaling. The client then advertises how much data it can accept, including in acknowledgment packets (ACKs). If a strategy changes the scale during the handshake but later stops adjusting the advertised window, the server may see a smaller window than the client intended. This can limit throughput.

In [nfqws2-keenetic 1.6.2](https://github.com/nfqws/nfqws2-keenetic/blob/v1.6.2/etc/init.d/common#L258-L334), the standard outbound TCP rule queues the first 64 packets. Separate FIN and RST rules do not cover ordinary ACKs beyond that point. The limit itself is not a bug: it reduces router workload. It becomes a problem when a strategy needs to keep processing packets beyond that threshold.

## What the project changes

1. **The Lua profile** adjusts the window during connection setup. After the TLS ClientHello, it compensates for the original scale when updating the advertised window. The TCP field has a maximum value, so full compensation is not always possible.
2. **Firewall rules** continue sending outbound packets from selected connections to NFQUEUE starting at packet `N+1`. The installer reads `N` from the active rule. Exceptions to PPE hardware acceleration keep these flows from bypassing the rules, at the cost of additional CPU load.
3. **Gnet Guard** checks the rules and networks once a minute. It can restore them after a service restart or package update if the profile and queue settings remain compatible. It does not reinstall deleted files or start a stopped service.

## Is it a good fit?

| Symptom | What to check |
|---|---|
| A download starts and then slows down | Confirm that it uses IPv4 TCP/443 and the server address belongs to `GNET443`. The matching NFQUEUE counter should increase during the transfer. |
| The catalog or thumbnails fail to load | Start with DNS, routing, device policy, domain lists, and the stock nfqws2 profiles. |
| Video uses HTTP/3 | This is QUIC over UDP. Gnetwin does not process that flow. Check the stock QUIC profile. |
| Only one CDN node is slow | Compare it with another node. The patch cannot fix an overloaded server, a capacity shortage, or a poor network route. |

Gnetwin selects traffic by IP address, not by application. Other Google services may share those networks, and your download server may fall outside them. Adding a domain to `user.list` does not change that scope.

**Judge the result by a completed update or sustained playback after seeking**, not just a rising counter. Compare before and after installation on the same device and route. See the [README](README_EN.md) for diagnostic and removal commands.
