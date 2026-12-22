# +Móvil Panamá fiber: intermittent drops to ~15 Mbps

> **Resumen en español:** En una línea Internet Fibra 1.0 GIGA (1000 Megas) de +Móvil (Cable & Wireless Panamá), la bajada cae de forma intermitente a unos 15 Mbps y se queda ahí. Las caídas tienen casi siempre el mismo nivel (1 a 21 Mbps), sin pérdida de paquetes. Cambiar la dirección MAC Wi-Fi de la computadora devolvió la velocidad en 15 de 17 intentos, pero el problema siempre volvió. Del 19 al 21 de diciembre de 2026, 74 de 76 pruebas dieron menos de 30 Mbps. Si le pasa lo mismo, este repositorio tiene las herramientas para medirlo y documentarlo.

This is a record from one +Móvil (Cable & Wireless Panamá) customer on the "Internet Fibra 1.0 GIGA (1000 Megas)" plan. It is published so that other customers can compare it with what they see, and measure their own line. It is not the brand MásMóvil from Spain.

## Findings

Measured from one Mac over Wi-Fi, 24 November to 21 December 2026, with `networkQuality -s` about every 30 minutes while the Mac was awake.

- **597 speed tests. 204 (34 %) gave under 30 Mbps download** on a 1000 Mbps plan.
- **The slow state has a fixed level.** Slow tests gave 1–21 Mbps, median about 15 Mbps. The other tests had a median of 387–520 Mbps, depending on the period. Almost nothing falls in between: only 3 of 597 tests gave 30–50 Mbps. Upload also drops during a slow period, but less (30 November to 12 December: median 114 Mbps against 485 Mbps).
- **It is getting worse.** From 12 December 15:00 to 21 December, 120 of 244 tests (49 %) were slow. From 19 to 21 December, 74 of 76 were slow.
- **It is not packet loss.** During slow tests from 30 November to 12 December, mean loss was 0.03 % to the router and 0.00 % to `201.224.61.136`, the last Cable & Wireless hop before traffic leaves Panama.
- **A new Wi-Fi MAC address usually brings the speed back, for a while.** In 17 MAC changes made during a slow period, the speed came back 15 times: for example 16 to 329 Mbps, 9 to 233 Mbps, 20 to 514 Mbps. The slow state always returned, from minutes to days later. On 19 and 21 December, two changes did not help (7.6 to 9.6 Mbps, 17.7 to 15.0 Mbps).

![Download per test, 24 Nov to 12 Dec, log scale. Orange: under 30 Mbps. Black triangle: MAC change during a slow period.](speed-chart-to-2026-12-12.svg)

Chart labels are in Spanish: *Velocidad de bajada* = download speed.

### What this suggests

The pattern fits a speed limit, session or state tied to the device (its MAC address) in the router or the network. The data does **not** show the cause, and it does not prove that the limit is intentional.

### Limits of this evidence

- The speed also recovers without a MAC change. Some recoveries after a change can be chance.
- A MAC change also restarts the Wi-Fi connection and gives a new local IP. These tests do not separate those effects.
- All tests are over Wi-Fi from one computer. There is no wired test, and Wi-Fi signal was not logged.
- The tests use Apple's servers. The contract says that speed is measured against local CWP servers. The one test against a +Móvil server during a slow period gave 12.2 and 14.2 Mbps.
- Data exists only while the Mac was awake. The percentages count tests, not time.

The issue was reported to +Móvil with the full data on 30 November and 12 December 2026, asking them to check the router, the ONT and their network logs, and to confirm in writing whether a fair-use or speed policy was applied to the line.

## The tools

macOS only. Clone into `~/netlog`, because the scripts use that folder:

```
git clone https://github.com/janwirth/masmovil-panama-slowdown ~/netlog
```

### `netlog.sh`: log the line every 5 minutes

Each run logs ping loss and latency to the router, `201.224.61.136`, `1.1.1.1` and `8.8.8.8` (`ping.csv`), a traceroute (`traceroute.log`), your own and the router's MAC (`mac.csv`), and a quick 5 MB download (`quick.csv`). A full `networkQuality` test (`speed.log`) runs every 30 minutes, or straight away when the quick download is under 30 Mbps.

To run it every 5 minutes with launchd:

```
sed "s#HOME_DIR#$HOME#g" ~/netlog/local.netlog.plist > ~/Library/LaunchAgents/local.netlog.plist
launchctl load ~/Library/LaunchAgents/local.netlog.plist
```

### `new-mac.sh`: change the Wi-Fi MAC address and measure the effect

Gives Wi-Fi a random, locally administered MAC address. It measures the speed before and after, and how long the internet drops (usually 10–40 s). Each run adds a row to `mac-changes.csv`. It asks for your password. Run `./new-mac.sh --test` to check its calculations without changing anything.

### `app/`: NetlogReset menu bar app

![NetlogReset menu: download speed in green, "Watch" Wi-Fi name, "Reset now", "Open log", "Quit"](docs/menu.png)

The menu bar shows the download speed from the last full check. Click it to run a quick check: it stops as soon as the speed is over 50 Mbps, and the title turns green. White means a check is running. If the speed is still under 50 Mbps after 5 MB, the title turns yellow, and 1 s later red. On red, a window counts down 30 s and then runs `new-mac.sh`. Click "Dismiss" to skip it (this pauses automatic checks for 15 min) or "Do now" to skip the wait.

"Watch \<Wi-Fi name\>" in the menu turns on checks on that network: a quick check every 10 s, which stops as soon as the speed is over 50 Mbps, and a full check every 10 min, which keeps going until the speed stops climbing (about 15 MB). The menu bar shows the result of the last full check. The network is identified by the router's MAC address. The app asks for Location access only to show the Wi-Fi name, because macOS hides it otherwise. A quick check on a fast line uses about 1 MB and a full check about 15 MB, so watching uses roughly 11 GB a day.

Build and start it (needs the Xcode command line tools):

```
~/netlog/app/build.sh
```

The app cannot type your password, so `new-mac.sh` needs one sudoers rule:

```
f=$(mktemp); echo "$USER ALL=(root) NOPASSWD: /sbin/ifconfig en0 ether *" > $f && sudo visudo -cf $f && sudo install -m 440 -o root -g wheel $f /etc/sudoers.d/netlog-mac
```

This rule lets any program that runs as your user change the MAC address of `en0` without a password, and nothing else. To remove it, run `sudo rm /etc/sudoers.d/netlog-mac`.
