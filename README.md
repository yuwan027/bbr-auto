# tcp_bbr_auto

A Linux TCP congestion control module based on BBR, for paths that drop packets
even when they are not congested. It also comes with a sysctl profile.

BBR copes with random loss better than CUBIC, but steady loss still makes it
cut its window, mistake the path for a rate limiter and underestimate the
bandwidth. `bbr_auto` detects such paths per connection and stops reacting to
loss there.

It also fixes three situations where BBR misjudges a path for any connection:

- **Slow start-up when the delay rises.** BBR limits data in flight by the lowest
  RTT seen. If the path delay goes up while a connection starts, that limit looks
  like a full link and BBR stops ramping up. `bbr_auto` then rebases the limit on
  the current RTT and checks whether bandwidth follows.
- **Forgetting the bandwidth.** When the application sends little for a while, the
  old estimate expires and a tiny sample replaces it, so the next transfer crawls.
  `bbr_auto` does not let such periods age or replace the estimate.
- **Long silence after an outage.** The kernel doubles the retransmit timer up to
  120 seconds. `bbr_auto` stops at 4 seconds. How long a dead connection is kept
  does not change.

## How it works

Loss is measured per connection in windows of about one second.

- **Enter loss-tolerant mode**: three windows in a row lose more than 5%, while
  the RTT stays close to its minimum.
- **Leave it**: two windows in a row lose less than 2%, or the RTT has clearly
  grown, which means a queue is building up.
- **Give up on it**: a full link with shallow buffers drops packets without
  raising the RTT, and sending harder there only adds loss. If loss rises
  noticeably without the rate going up by half, the connection sends 25% less for
  about 1.5 seconds: loss it causes goes away, loss of the path stays. If two
  such checks in a row blame the connection, or loss passes 21%, it leaves and
  does not try again for 60 seconds.

None of this needs to know the bandwidth of the link.

In loss-tolerant mode a connection keeps its window on loss, skips BBR's
policer detection, remembers the best bandwidth for longer and probes harder.

## Results

Simulated in a VM on Linux 6.12: 32 ms RTT, 13% random loss, 300 Mbit/s, one
connection, 12 seconds per run, 10 runs each.

| | Median | Mean | Worst | Best |
|---|---|---|---|---|
| `bbr` | 146 Mbit/s | 127 | 17 | 194 |
| `bbr_auto` | 182 Mbit/s | 176 | 76 | 221 |

Without loss, or with 0.3% loss, it did not switch modes.

A full link, simulated on Linux 6.1: 20 Mbit/s, 60 ms RTT, a 20-packet buffer and
no random loss. Loss at the bottleneck with version 1.1, `bbr` for 24 seconds and `bbr_auto` for
42:

| Connections | `bbr` | `bbr_auto` at first | `bbr_auto` after about 30 s |
|---|---|---|---|
| 10 | 12-17% | 20-28% | 7-15% |
| 20 | 15-19% | 22-30% | 15-18% |

Other cases, Linux 6.1, up to 300 Mbit/s. Few runs each, so read them as a
direction:

| Case | 1.1 | 1.2 |
|---|---|---|
| RTT rises from 40 to 120 ms at start-up, 8-second average | 26-46 Mbit/s | 155-192 |
| Random loss moving between 8% and 16%, 60 seconds | gave up for 60 s | did not give up |
| 13% loss, first 25 MB of a new connection, slowest of 8 | 5.3 s | 2.2 s |
| 10 connections on a full 20 Mbit/s link, data sent again | about 30% | about 21% |

If the RTT rises to 170 ms and stays there, start-up is still slow in about half
of the runs.

- Lost packets still have to be sent again: 13% loss costs about 15% more traffic.
- In loss-tolerant mode it takes more than its share from plain BBR on the same
  bottleneck.
- A small receive window limits throughput whatever the sender does, because
  data behind a lost packet occupies the window until it is repaired.

## Install

Debian or Ubuntu, Linux 6.1 to 6.12. Tested on 6.1 and 6.12.

```sh
./install.sh
```

This builds the module with DKMS and installs `bbr-auto.service`, which loads it
on every boot and makes it the default for new connections. If the module is
missing, for example after a kernel upgrade it was not built for, the default is
`bbr`. Existing connections keep their algorithm. After an update, reboot to
replace a module that is in use.

Check it:

```sh
sysctl net.ipv4.tcp_congestion_control
ss -ti | grep bbr_auto
cat /sys/module/tcp_bbr_auto/parameters/flips   # entered, left, gave up, delay rebases, loss checks
```

Go back to BBR:

```sh
./uninstall.sh
```

## Parameters

In `/sys/module/tcp_bbr_auto/parameters/`. Changes apply immediately.

| Name | Default | Meaning |
|---|---|---|
| `enable` | `Y` | `N` turns loss-tolerant mode off |
| `delay_probe` | `Y` | `N` turns off the start-up change |
| `keep_bw` | `Y` | `N` lets the bandwidth estimate expire as in BBR |
| `fast_retry` | `Y` | `N` leaves the retransmit timer to the kernel |
| `on_pct` | 5 | Loss percentage above which a connection enters the mode |
| `off_pct` | 2 | Loss percentage below which it leaves |
| `a_cwnd` | 512 | Window gain, 256 = 1.0 |
| `a_up` | 320 | Pacing gain while probing |
| `a_down` | 224 | Pacing gain while draining |
| `a_cruise` | 288 | Pacing gain otherwise |
| `a_rtts` | 24 | Bandwidth filter length in round trips |

## sysctl profile

```sh
./sysctl.sh
```

Writes [`sysctl.conf`](sysctl.conf) to `/etc/sysctl.d/99-tuning.conf`, adds a
`tcp_mem` sized to the machine's RAM, and applies it. Other sysctl files are left
alone; if a file read later sets the same keys, the script lists those lines. It
works without the module; if `install.sh` was run, `bbr_auto` stays the default.

The profile targets servers with many connections. Existing network interfaces
switch to `fq` after a reboot. Restart services to give their connections the new
default buffer sizes.

To undo it, delete `/etc/sysctl.d/99-tuning.conf` and reboot.

`tcp_syn_retries = 2` makes connection attempts to dead hosts fail after about
7 seconds. `mtr -T` 0.95 waits longer than that and exits with
`Unexpected mtr-packet error` when a hop does not answer; use `mtr -T -Z 5`.

## License

GPL-2.0. `tcp_bbr_auto.c` is derived from `net/ipv4/tcp_bbr.c` in the Linux
kernel, which is dual BSD/GPL.
