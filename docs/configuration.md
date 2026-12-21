# Configuration

`router-shaper` reads `/etc/router-shaper.conf`, a bash fragment of `KEY=value` lines. [`router/router-shaper.conf.example`](../router/router-shaper.conf.example) is a documented starting point.

## Reference

| key | example | meaning |
|---|---|---|
| `PROFILE` | `gaming` | `gaming` caps download at `DL_RATE` and upload at `UL_RATE`; `max` leaves both directions unshaped. Written by `router-shaper profile`. |
| `DL_RATE` | `25500kbit` | Download cap in `gaming` (wire rate, including overhead). |
| `UL_RATE` | `5400kbit` | Upload cap in `gaming`. |
| `RTT` | `100ms` | CAKE `rtt`, which sets CoDel's interval. Upload always; download in `max`. |
| `GAMING_RTT` | `30ms` | Download `rtt` in `gaming`. |
| `OVERHEAD` | `overhead 34 mpu 68 ptm` | CAKE link-layer compensation. |
| `ACK` | `yes` | Enable `ack-filter` on upload. |
| `WAN_IF` | `eth0` | The single interface. The installer sets it from the default route. The dashboard reads it from here too. |
| `LAN_SUBNET` | `192.168.1.0/24` | Used by the tc filters and the classifier. |
| `NOT_GAME_UDP` | `443, 9993, 19294-19344, 41641, 51820` | Optional. UDP ports (either end) that are *not* games: QUIC, ZeroTier, Discord, Tailscale, WireGuard. Every other UDP flow is marked as a game (Video tin). Empty marks all UDP. |
| `GAME_TCP` | `25565` | Optional. TCP ports (either end) that are games: Minecraft Java. Empty turns it off. |
| `GAME_RELAY` | `132.145.54.69` | Optional. Hosts whose TCP 443 is a tunnel carrying games, such as a Tailscale DERP relay for tailnet peers that can't connect directly. Traffic to and from them on TCP 443 is marked as a game (Video tin). The tunnel carries other tailnet traffic too, so it loses priority past the Video tin's 50% share, as any game does. Empty or unset turns it off. |
| `PORT_FORWARDS` | `udp/41641=192.168.1.128` | Optional. Inbound ports passed on to a LAN host, space-separated `proto/port=host`. The ISP router must forward the same port to this box, since the box is a second NAT. Applied on `start`/`restart`. |
| `SYN_ECN_FIX` | `yes` | Optional. Clear the ECT mark on TCP SYNs from the LAN so Linux servers accept ECN from Windows clients ([architecture](architecture.md#ecn-for-windows-clients)). `no` turns it off. |

## Choosing rates

**Upload.** Set `UL_RATE` about 10% below the upstream sync rate from your modem's status page, or sweep it with `tools/exp.py upload --caps ...`. Upload is usually the easier direction: the box is the sender's first hop, so shaping there is exact.

**Download.** Shaping download at the receiving end only works if the cap is below what the line actually delivers, and DSL capacity drifts. Measure rather than guess:

1. Set `PROFILE=gaming` and run `tools/exp.py download` (see [measurement](measurement.md)).
2. Find the knee: the highest cap where **steady p99** stays low. On the reference line, 5300 kbit/s behaved like no cap (p99 219 ms), 5100 was bimodal, and 4800 was controlled.
3. Back off about 10% for drift. The reference line uses 4500 kbit/s: steady median 18 ms, p99 26 ms.

After the owner's line was upgraded to about 32/6 Mbit/s, the December 2026 sweep put the knees at 27000 kbit/s down and 5700 up. The live config backs off about 5% from each: `DL_RATE=25500kbit`, `UL_RATE=5400kbit` ([results](research/line-upgrade-sweep-2026-12-21.md)).

Going further below the knee does not improve latency; it only costs throughput.

**Overhead.** VDSL2 uses PTM framing: `overhead 34 mpu 68 ptm` is a common starting point for IPoE-over-VDSL2. ADSL uses ATM (`atm` plus overhead for your encapsulation). Getting this wrong mostly shows up as an effective rate a few percent off.

## What it cannot fix

- **The first second of a new download.** A new download's slow-start burst queues at the DSLAM before the box sees it. On the reference line that was a p99 of about 120 ms for about 1.5 s, even in `gaming`. Only ISP-side queue management or paced senders fix this.
- **Traffic that bypasses the box**: devices with static gateway settings, or IPv6 if the ISP router advertises it (the box does not route IPv6).
- **Wi-Fi airtime contention** on the ISP router's access point.

## Commands

```
router-shaper start | stop | restart     build or tear down qdiscs and classifier
router-shaper down                       stop, then also remove NAT/forwarding (no longer a router)
router-shaper status                     per-direction CAKE statistics
router-shaper show                       one-line summary of the config
router-shaper profile gaming | max       switch live (tc qdisc change)
router-shaper mark                       rewrite the game-marking rules from the config
```
