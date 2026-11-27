# Gaming vs Max throughput: what "Max got better" means for Gaming

Research note, 2026-11-27. Not committed. No code or live state was changed.
The live box was only read: `router-shaper show`, `tc -s qdisc`, `nft list chain`,
`/api/stats`, and a passive 60 s byte counter on `ifb-down`.

## Summary

- **Max did not get better in the code.** Git history shows no change to the
  `max` profile since the first commit (bf1aae2). What changed is **the line**:
  in mid-October Max delivered about 4.1 Mbit/s, so `DL_RATE` was cut to
  3200 kbit. By 2026-10-24 Max delivered about 6.2 Mbit/s. Today, passively,
  while the ISP-side queue was standing (the line flat out), `ifb-down`
  carried a steady **6.19 Mbit/s** of Ethernet frames (Max profile, no cap).
  That is about 6.37 Mbit/s in CAKE's own accounting, against roughly 5.1–5.2
  in September. Method: [sweep-plan-2026-11-27.md](sweep-plan-2026-11-27.md),
  phase 2.
- **Gaming mode didn't follow, because its cap is a fixed number.** The live
  config still has `DL_RATE=3200kbit`, about 3.08 Mbit/s of IP traffic after
  PTM and overhead. That is **under half** of what the line delivers now. Most
  of Gaming's throughput cost today is that stale number, not the price of flat
  latency.
- **Fairness, on your point that it isn't a mode:** the code agrees. Both
  profiles build `dual-dsthost` on download and `dual-srchost nat` on upload,
  and a2f5236 removed the old `FAIRNESS=priority` mode. **In practice, though,
  Max has no per-device fairness on download.** With `unlimited`, CAKE never
  holds a queue. Live download tins show 0 backlog and microsecond delays. The
  queue, and with it the choice of who gets the bandwidth, sits in the ISP's
  DSLAM, which is FIFO, so the device that opens the most connections wins.
  Upload is fair in both modes. If every device should always get a fair cut,
  the download needs a cap in both modes. A cap set close to line rate,
  instead of `unlimited`, is the way to get that.
- **Recommendation:** re-sweep and raise Gaming's `DL_RATE` to roughly
  85–88% of the line's capacity now, and replace Max's `unlimited` with a cap at
  about 95%. Then both modes keep the fair split and game priority, and Max
  gives up only a few percent of throughput.

## 1. What each mode actually does

Source: [router/router-shaper](../../router/router-shaper) (`rates()`, `start()`, `profile`),
[router-shaper.conf.example](../../router/router-shaper.conf.example), [docs/architecture.md](../architecture.md).

| | Gaming | Max throughput |
|---|---|---|
| Download qdisc (`ifb-down`) | `cake bandwidth $DL_RATE ... diffserv4 dual-dsthost ingress rtt $GAMING_RTT` | `cake unlimited ... diffserv4 dual-dsthost ingress rtt $RTT` |
| Live download | 3200 kbit, rtt 30 ms | unlimited, rtt 100 ms (live now) |
| Upload qdisc (`ifb-up`) | `cake bandwidth $UL_RATE ... diffserv4 dual-srchost nat wash rtt $RTT ack-filter` | same (unless `MAX_UNSHAPE_UPLOAD=yes`; live: no) |
| Live upload | 1800 kbit, rtt 100 ms | 1800 kbit, rtt 100 ms |
| Overhead | `overhead 34 mpu 68 ptm` (both directions, both modes) | same |
| ack-filter | upload only, both modes | same |
| Per-device fair split | works both directions: CAKE is the bottleneck | upload only; download nominal (see summary) |
| Game marking (nft `dscp_mark`, AF41 → Video tin) | profile-independent | same rules, but they only take effect on upload (download tins have no threshold when unlimited: live `thresh 0bit`) |

How the switch is applied: the dashboard POSTs `/api/profile`
([dashboard/server.ts:702](../../dashboard/server.ts:702)). The server runs
`router-shaper profile <x>`, which rewrites `PROFILE=` in the config, stops
cake-autorate for `max`, and then runs `tc qdisc change` with only the rate and
`rtt` ([router-shaper](../../router/router-shaper), `profile)` case). Queues and counters
survive, so switching mid-game causes no hitch. The UI reads `PROFILE` back
from the config file ([server.ts:663](../../dashboard/server.ts:663)), not from the
qdisc.

Game classification (a2f5236, plus a live-only change today): every UDP flow
except `NOT_GAME_UDP`, plus TCP 25565, is marked AF41. On the box since
2026-11-27 01:39 (not in git), Tailscale's 41641 is no longer excluded and
`GAME_RELAY` marks TCP 443 to and from the tailnet's DERP relay as AF41 too.
`diffserv4` serves Video first up to 50% of the shaped rate. Past that, the
tin drops to its lower "bandwidth sharing" weight (tc-cake(8)).

## 2. The recent changes, and whether each carries over to Gaming

| Change | What it did | Gaming mode | Recommendation |
|---|---|---|---|
| **The line itself** (memory note; today's passive reading) | Max went from about 4.1 to about 6.2–6.3 Mbit/s with no code change | **Does not carry over.** `DL_RATE=3200kbit` was set for the 4.1 Mbit/s line on 2026-10-18 and never raised. Gaming now delivers at most about 3.1 Mbit/s of IP traffic, about 49% of the line | **Re-sweep and raise `DL_RATE`.** The September sweep's flat-p99 point was 4500 kbit on a line that delivered 5.12 Mbit/s unlimited (88%). Scaled to today, that suggests about 5200–5500 kbit. Measure before setting it |
| **a2f5236** game = all UDP except known bulk, into Video | Caught Valorant (p50 359 B, missed by the old 300 B rule) and wide-port games | **Already carries over, and does most of its work in Gaming.** On download, tins only exist when CAKE shapes, so in Max this marking does nothing for the download direction. A higher `DL_RATE` also raises Video's share (50% of 3200 is 1.6 Mbit/s; of about 5400, about 2.7 Mbit/s), which leaves more room for false matches such as non-443 UDP video | Keep. Re-check how much non-game UDP lands in Video after raising the cap |
| **a2f5236** removed `FAIRNESS=priority` | One fair split for every device | Fits your "always fair" rule. Gaming enforces it on both directions; Max only on upload | Keep. Make Max fair on download too (see section 3) |
| **0385e7c** name-resolver retry | Dashboard naming only | No effect on shaping | None |
| **Live only, 2026-11-27**: `GAME_RELAY` + 41641 counted as a game | Tailnet games (Minecraft over Tailscale) get Video priority | **Partly conflicts.** Live upload Video tin right now holds a *bulk* flow: av_delay 22.8 ms, peak 72.9 ms, with Best Effort at 1.8 ms. Valorant is a sparse flow, so fq should still protect it inside the tin (Video `sp_delay` 159 µs), but the flow-start weakness this tin exists to fix (paper, Tables 1–2) comes back when the relay tunnel is busy. The relay TCP also carries non-game tailnet traffic | Keep for now, and measure Valorant's upload delay while the relay is busy. If it spikes, mark the relay `CS0` and rely on fq, or mark it AF41 only while its rate stays low. Also commit the live change to the repo, or revert it, because the repo and the box differ |

## 3. What Gaming still gives up, and is it worth it?

On the old line (paper Table 3, [paper/generated/tables.md](../../paper/generated/tables.md)),
4 streams, steady state:

- Max: 165 ms median, 229 ms p99, 4.28 Mbit/s goodput.
- Gaming at 4500/rtt 30: 18 ms median, 26 ms p99, 2.80 Mbit/s.

That looks like a 35% throughput cost, but two parts of it aren't inherent:

1. **The stale cap.** Today's cost is about 51% because of 3200 kbit alone. Not
   justified. Fix it by sweeping.
2. **The measurement exaggerates it.** `goodput_mbps` is curl bytes over 8 s,
   *slow start included* ([data/README.md](../../data/README.md)). A 4500 kbit
   cap is about 4.33 Mbit/s of IP traffic, so steady-state TCP should get
   about 4.1. The 2.8 reading is mostly the first seconds. Every capped row also
   used `rtt 30ms`, so the claim in `rates()` that `GAMING_RTT` costs no
   throughput isn't tested in the committed data. A 30 ms CoDel interval on
   paths of 20–50 ms RTT can hold TCP back during ramp-up.

What is inherent: a cap at about 85–90% of capacity, plus the remaining
first-second burst at the DSLAM (p99 about 120 ms for about 1.5 s, which no
setting on this box can fix; [docs/configuration.md](../configuration.md)). At about 90%, that is
about 10% of throughput in exchange for a steady median of about 18 ms instead
of about 165 ms, per-device fairness on download, and download game priority.
**Still justified for gaming, but only once the cap tracks the line.**

**Max as designed breaks the always-fair rule.** A cap of about 95% of
capacity, instead of `unlimited`, would keep CAKE in charge most of the time.
That gives fairness and game priority on download, at a cost of about 5%,
not the 3–4% the September measurement put on the cap. (The 5300 cap there,
on a 5.12 Mbit/s line, was already above capacity; the cap must sit below
what the line delivers.) The two modes would then differ only in how much
headroom they leave: Gaming has more margin for drift and new-flow bursts,
Max takes nearly everything. Both stay fair.

Options weighed:

- **`autorate-ingress`** (tc-cake(8): estimates capacity from arriving traffic
  and sets the shaper slightly below it). Unlike the warning in the man page,
  the bottleneck here *is* upstream of `ifb-down`, so it could track a
  drifting DSL rate. But it needs the line saturated to measure, and it acts on
  the same signal that hurt cake-autorate (about 30% loss, paper "Pilot
  observations"). Worth an A/B test, not a default.
- **cake-autorate**: already rejected with data (README finding 5). Don't
  revisit it.
- **`MAX_UNSHAPE_UPLOAD`**: keep `no`. At most about 0.2 Mbit/s to gain, and
  upload saturation is the worst bufferbloat case. Re-check only if the
  *upstream* sync also rose; the hub will show it.

## 4. Smaller findings (CAKE parameters)

- **Download trusts remote DSCP.** `ifb-down` runs `nowash`, and nft only
  *sets* AF41 for games, so every other inbound packet keeps whatever DSCP the
  internet gave it. Live download tins: Voice 2.84 M packets / 1.8 GB and Bulk
  0.63 M / 0.9 GB. Nothing on the box marks those classes, so remote senders
  do. In Gaming, unknown traffic in Voice is served ahead of the game tin, up
  to 25%. Recommendation: in `dscp_mark`, zero the DSCP on non-game download
  traffic (for example, `ip daddr $LAN_SUBNET ip dscp != af41 ip dscp set cs0`
  after the game rules). Measure first which flows land in download Voice.
- **`nat` / dual-host / `ingress` / overhead**: correct as they are.
  `nat` is needed upstream because tc egress comes after masquerade, and
  download doesn't need it ([architecture.md](../architecture.md)). `ingress` counts drops
  as delivered and keeps 2 packets per flow (tc-cake(8)). `ptm` is right for
  VDSL2. `overhead 34` is a conservative choice: tc-cake(8) defines
  `bridged-ptm` as 22 and `pppoe-ptm` as 30. If the hub uses neither PPPoE
  nor VLAN, 34 slightly under-uses the line, which is harmless.
- **ack-filter**: upload only, both modes. Correct: the ACK flood is upstream,
  and live upload BE shows 2.25 M ACKs dropped. Plain `ack-filter`, not
  `-aggressive`, is the safe choice.
- **Dashboard bug** (not shaping): [server.ts:321](../../dashboard/server.ts:321) reads
  `ackFilter: !!q.options?.["ack-filter"]`, but `tc -j` returns the string
  `"disabled"`, so the download card says the ack-filter is on when it is off.
  It should compare to `"enabled"`.

## 5. What to measure on the live box to confirm

Don't switch profiles or change rates without the user's OK. Every test
below loads the line and will hurt anyone gaming at the time.

1. **Line sync, down and up**: from the ISP hub's status page (user only; its
   login is theirs). This confirms the line itself improved.
2. **Download sweep** with `tools/exp.py download` at caps of about 4800, 5200,
   5500 and 5800 kbit, interleaved, with **longer trials (≥30 s)**, so
   goodput reflects steady state, not slow start. Pick the highest cap with a
   flat p99, then back off about 5–10%.
3. **`GAMING_RTT` 30 vs 100 ms** at that cap: goodput and p99. This tests the
   "no throughput cost" claim.
4. **Max at about 95% vs `unlimited`**: goodput, p99, and per-device split with
   two devices loading at once (one with many streams, one with a few). This
   checks that the fair cut holds.
5. **Valorant upload delay while the DERP relay is busy** (`tools/valcap.ps1`, or
   the Video tin's `sp_delay`/`pk_delay`), to settle `GAME_RELAY`.
6. **Which flows land in download Voice/Bulk**: a temporary nft counter rule
   on `ip dscp` for `ip daddr $LAN_SUBNET`, before deciding whether to bleach.

## Live readings used (2026-11-27 ~02:25)

- `router-shaper show`: `profile=max dl=3200kbit ul=1800kbit rtt=100ms ack=yes`.
- `ifb-down`: `bandwidth unlimited ... dual-dsthost nonat nowash ingress no-ack-filter rtt 100ms ptm overhead 34 mpu 68`; all tins at 0 backlog, `pk_delay` ≤ 12 µs.
- `ifb-up`: `bandwidth 1800Kbit ... dual-srchost nat wash ack-filter`; Video `av_delay 6.7 ms` (counters), `/api/stats` sample 22.8 ms average / 72.9 ms peak, with one bulk flow present.
- Passive `ifb-down` throughput, top 1 s windows over 60 s: 5.46, 5.61, 5.88, 6.30 Mbit/s.
- Live script and config differ from git: `GAME_RELAY` support and `NOT_GAME_UDP` without 41641, added 2026-11-27 01:39 (backups `*.bak-20261127-013933` on the box).

## 6. Sweep results (2026-11-27, about 04:05–04:20)

`tools/exp.py download --reps 4 --load 30`, 4 curl streams from the wired PC,
a 50 Hz UDP probe to the reflector, marking on, all caps at `rtt 30ms`, and
the reference run unlimited at `rtt 100ms`. The load file was thinkbroadband's
100 MB (tele2's no longer answers). Raw data:
`data/results-download-2026-11.jsonl` (untracked). The box was restored to
Max (unlimited, rtt 100 ms, all 5 marking rules) when the run finished.

Median of 4 reps. "Delivered" is `ifb-down`'s tx counter over the steady
window, every LAN host included. "CAKE units" is the same figure in CAKE's
accounting (×1558/1514).

| cap (kbit) | idle med / p99 | steady med | steady p99 (each rep) | steady loss | start p99 | delivered | CAKE units | share of cap |
|---|---|---|---|---|---|---|---|---|
| unlimited | 25 / 65 | **147** | 166 (168, 170, 161, 163) | **257** | 167 | 6.23 | 6.41 | — |
| 6100 | 21 / 37 | 22.3 | 54 (65, 43, 41, 87) | 0 | 121 | 4.84 | 4.98 | 82% |
| 5800 | 21 / 54 | 23.9 | 57 (69, 47, 48, 65) | 0 | 128 | 4.57 | 4.70 | 81% |
| 5450 | 21 / 45 | 21.7 | 44 (36, 34, 51, 91) | 0 | 106 | 4.09 | 4.21 | 77% |
| 5100 | 19 / 36 | 21.3 | **41** (30, 43, 39, 52) | 0 | 95 | 3.83 | 3.94 | 77% |
| 4800 | 21 / 52 | 21.6 | 45 (51, 41, 33, 48) | 0 | 105 | 3.56 | 3.66 | 76% |

What it shows:

1. **The line estimate holds.** Unlimited delivered 6.41 Mbit/s in CAKE
   units, against 6.37 estimated passively. With no cap, the queue moves to
   the DSLAM: 147 ms median, and about 6% of probes lost.
2. **Every cap up to 6100 keeps the median flat**, within 1–3 ms of idle, with
   no probe loss. The line now has room for a much higher Gaming cap than
   3200.
3. **The p99 differences between caps are mostly noise.** The line wasn't
   quiet: idle p99 alone ranged 36–65 ms, so other devices were active. 5100
   had the best and most consistent tail. 5800 and 6100 tails were about 15 ms
   worse.
4. **New finding: each cap delivers only 76–82% of its value.** At 3200 that
   would mean roughly 2.5 Mbit/s today. The likely cause is `ingress` (dropped
   packets count against the rate) together with `rtt 30ms` (CoDel drops
   early). The next run needs to tell them apart. Until then, this gap, not the
   cap itself, is the biggest throughput cost left in Gaming. It would also
   cost a capped Max mode about 22% (4.98 against 6.41).
5. The first second of a new download still spikes (start p99 95–128 ms) at
   every cap. That's the DSLAM burst no setting on this box can reach, as
   before.

Provisional recommendations:
- **Gaming `DL_RATE`:** **5100 kbit** (best tail; +54% over today's cap at the
  same median). 5450 is within the noise.
- **Max:** a cap keeps the fair split and flat latency, but at rtt 30 it costs
  22% of throughput. Test `rtt 100ms` at 6100 before deciding (next run).

Next run, phase 3, about 10 min: 6100 and 5100, each at `rtt 30ms` and
`rtt 100ms`, 4 reps:

```bash
python tools/exp.py download --reps 4 --load 30 --out data/results-download-2026-11.jsonl \
  --caps "6100:30ms,6100:100ms,5100:30ms,5100:100ms"
```

## 7. rtt check and where the missing throughput goes (2026-11-27, about 04:30–04:42)

Same setup, 4 reps, on a quieter line (idle median about 16 ms). A read-only
logger on the box recorded `tc -s -j qdisc show dev ifb-down` every 2 s
during the run, so CAKE's drops can be tied to each trial's steady window.
The box was back on Max (unlimited, rtt 100 ms) afterwards.

| cap / rtt | steady med | steady p99 (each rep) | loss | delivered (Mbit/s) | CAKE drop rate | ECN marks |
|---|---|---|---|---|---|---|
| 6100 / 30 ms | 20.7 | 35 (35, 63, 35, 33) | 0 | 4.66 | 11.8% | 0 |
| 6100 / 100 ms | 23.3 | 40 (32, 60, 34, 45) | 0 | 4.77 | 12.3% | 0 |
| 5100 / 30 ms | 20.5 | **32** (28, 31, 32, 40) | 0 | 3.83 | 11.3% | 0 |
| 5100 / 100 ms | 21.0 | 52 (73, 58, 29, 47) | 0 | 4.01 | 11.5% | 0 |

Findings:

1. **`rtt` doesn't explain the gap.** 100 ms delivers at most 2–5% more than
   30 ms and gives a looser tail. That confirms the comment in `rates()` that
   the short `GAMING_RTT` costs no throughput. **Keep `GAMING_RTT=30ms`.** Use
   30 ms for a capped Max too.
2. **The gap is drops: CAKE drops about 12% of download packets at either
   cap.** In `ingress` mode, dropped packets count against the rate,
   correctly, because they already crossed the DSL line. Delivered plus
   dropped comes to about 94% of the cap, which accounts for nearly all of the
   18–24% shortfall.
3. **Why so many drops: the line's bandwidth-delay product is tiny.** At
   about 6 Mbit/s and about 20 ms RTT, the whole pipe holds about 10 packets,
   so each of 4 flows runs with a window of 2–3 packets. Loss-based TCP
   (CUBIC) at that window size needs a loss rate in the tens of percent to
   stay in place. Many connections make it worse, and Steam opens many.
   Removing the cap doesn't remove that cost: the drops just move to the
   DSLAM's tail-drop.
4. **No ECN marks at all.** This PC has TCP ECN *disabled* (Windows default:
   `Get-NetTCPSetting` → `EcnCapability Disabled`), so every congestion signal
   CAKE sends is a drop, and drops waste line capacity. With ECN negotiated,
   CAKE marks instead of dropping, and the marked packets are delivered. Linux
   servers answer ECN whenever the client asks (`tcp_ecn=2`, the default), and
   most CDNs run Linux. **This is now the biggest lever for both modes'
   throughput**, and it costs nothing in latency. Not measured yet.

Updated recommendations:
- **Gaming:** `DL_RATE=5100kbit`, `GAMING_RTT=30ms`. Steady median 20.5 ms
  (idle 16), p99 about 32 ms, no loss; about 3.8 Mbit/s delivered, against
  about 2.5 at today's 3200.
- **Max, fair:** a cap of 6100 at rtt 30 ms. Median 21 ms and p99 about 35 ms
  against 147/166 unlimited, no loss, and the per-device split holds (not
  yet tested with two hosts). About 4.7 Mbit/s delivered against 6.2 unlimited
  (−25%). Most of that 25% is the drop problem in finding 3.
- **Next test: ECN.** Enable it on this PC
  (`Set-NetTCPSetting -SettingName Internet -EcnCapability Enabled`, elevated)
  and rerun 6100/30 and 5100/30. If the drop rate falls and delivered rises
  towards about 5.5, a capped, fair Max costs little. Then enable ECN on the
  other devices that can (macOS/iOS already negotiate it).

## 8. ECN A/B (2026-11-27, about 04:52–05:05)

**Why Windows couldn't test it:** with ECN enabled (`netsh int tcp set global
ecncapability=enabled`), Windows sends its ECN-setup SYN with ECE+CWR but also
marks the SYN's IP header ECT(0) (`tos 0x2`; captured at the box and on
arrival at the reflector). Linux's `tcp_ecn_create_request()` only accepts ECN
from a SYN that is *not* ECT (RFC 3168), so every Linux server tried, the
reflector included (`tcp_ecn=2`), answered without ECE. The same servers did
negotiate ECN (`SYN-ACK [S.E]`) for WSL2's Linux stack, through the same NAT
and path. `exp.py` gained `DL_CMD` (a command prefix such as
`wsl.exe -d Ubuntu-22.04 --`) so the load could come from WSL.

Setup: the same caps at rtt 30 ms, 4 streams, 30 s, curl in WSL, interleaved
blocks with `net.ipv4.tcp_ecn` set to 1, then 0, per rep, 4 reps. Raw data:
`data/results-ecn-{1,0}-2026-11.jsonl`. CAKE counters were logged on the box.

| cap | ECN | CAKE drops | ECN marks (% of pkts) | delivered (Mbit/s) | steady med | steady p99 (each rep) |
|---|---|---|---|---|---|---|
| 6100 | off | 14.7% | 0 | 4.74 | 20.7 | 30, 33, 51, 95 |
| 6100 | **on** | **1.4%** | 66% | **5.79 (+22%)** | 21.7 | 34, **130, 143, 141** |
| 5100 | off | 18.7% | 0 | 3.66 | 19.7 | 27, 50, 34, 49 |
| 5100 | **on** | **0.5%** | 75% | **4.88 (+33%)** | 19.7 | 29, 41, 31, 52 |

Findings:

1. **ECN removes almost all of the drop cost.** Drops fall from 15–19% to
   0.5–1.4%, and the delivered rate rises to about 95% of the cap. At 5100,
   ECN gets more through (4.88) than 6100 does without it (4.74).
2. **With ECN, 6100 is too close to the line.** Once CAKE can actually fill
   its cap, the arrivals run at about 97% of the line's 6.41, and in 3 of 4
   reps the tail went to 130–143 ms: the DSLAM queue was back. 5100 stayed
   flat. **The cap for a fair Max has to be lower than 6100 for ECN clients:
   about 5800, untested.**
3. **Who benefits in practice:** clients whose stack negotiates ECN correctly.
   That means Apple devices (which negotiate ECN by default) and Linux
   hosts with `tcp_ecn=1`. Windows (SYN marked ECT, refused by Linux
   servers) and Android (Linux default `tcp_ecn=2`, which doesn't ask) don't.
   Historic counters on the box show some real ECN traffic already: download
   Best Effort had 0.33 M marks against 1.76 M drops before these tests.
   Nothing on the box can turn ECN on for a client, so the drop-heavy
   numbers in section 7 are what Windows and Android devices get.

Recommendations after all three runs:
- **Gaming:** `DL_RATE=5100kbit` (applied to the box config 2026-11-27),
  `GAMING_RTT=30ms`. Flat median, p99 about 30–50 ms. It delivers about 3.7
  Mbit/s to Windows and Android, about 4.9 to ECN clients, against roughly
  2.5 at 3200.
- **Max, fair:** cap at about **5800** (rtt 30 ms), not 6100. Needs the
  `MAX_DL_RATE` script change and a confirming run with ECN on and off
  (`--caps "5800:30ms,6100:30ms"`, `DL_CMD` set, the same interleaving).
- **This PC:** Windows ECN is now *enabled* (it was disabled). It doesn't
  help against Linux servers, but it is harmless and does negotiate with
  some Microsoft servers. Revert it with
  `netsh int tcp set global ecncapability=disabled` (elevated) if wanted.

## 9. Making ECN work for Windows clients: clear ECT on SYNs (2026-11-27, about 05:20)

Rule, live on the box in its own table, `ip ecn_syn`, *not persistent*
(it is gone after a reboot and isn't part of `router-shaper`):

```
table ip ecn_syn {
  chain lan_syn {
    type filter hook forward priority mangle; policy accept;
    ip saddr 192.168.1.0/24 tcp flags & (syn | ack) == syn ip ecn != not-ect ip ecn set not-ect counter
  }
}
```

It rewrites only the IP-header ECN field of LAN SYNs from ECT to Not-ECT, which
is what RFC 3168 requires of a SYN anyway. The TCP ECE+CWR request is left
alone. With it, Windows' SYNs leave not-ECT, and 8 of 9 servers answered
`SYN-ACK [S.E]`: thinkbroadband, OVH, Hetzner, DataPacket, Cloudflare,
the reflector, and Steam's Cloudflare and Akamai CDNs. Only `dl.google.com`
declined.

A/B from plain Windows curl (ECN enabled on the PC), 5100 kbit, rtt 30 ms,
the rule toggled per interleaved block, 4 reps
(`data/results-synfix-{1,0}-2026-11.jsonl`):

| rule | CAKE drops | ECN marks | delivered (each rep) | steady med | steady p99 |
|---|---|---|---|---|---|
| off | 17.4% | 0 | 3.71 (3.86, 3.75, 3.49, 3.67) | 20.6 | 31, 29, 75, 35 |
| **on** | **3.4%** | 65% | **4.70** (4.94, 4.94, 4.47, 4.40) **+27%** | 20.0 | 28, 25, 106, 52 |

The medians match. The p99 outliers in reps 2–3 (both arms) came with other
LAN traffic: this PC's share fell below the total. Throughput rises by about a
quarter, close to the WSL result (+33%).

What it needs per device: ECN turned on in the OS. On Windows that's
`netsh int tcp set global ecncapability=enabled`, elevated, once per PC.
Apple devices already have it. Android and others still don't ask, and the
box can't safely ask for them (see the discussion with the user: it would
need a per-flow ECN proxy).

To keep it: add the rule to `router-shaper`'s `net_up()` (inside
`table ip one_armed_cake`, in a chain that `mark()` doesn't flush), so it
survives reboots and `router-shaper down` removes it.
