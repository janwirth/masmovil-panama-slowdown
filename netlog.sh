#!/bin/bash
# One sample: loss/latency to router, Cloudflare, Google; route; full speed test every 6 h, or every 30 min while the menu bar app finds the line slow. Run by launchd every 5 min.
cd ~/netlog
[ -f ping.csv ] || echo "time,iface,target,loss_pct,min,avg,max,stddev" > ping.csv
t=$(date '+%F %T')
iface=$(route -n get default 2>/dev/null | awk '/interface/{print $2}')
gw=$(route -n get default 2>/dev/null | awk '/gateway/{print $2}')
# Own MAC (macOS private Wi-Fi address can rotate) and router MAC, to correlate throttling with MAC changes.
[ -f mac.csv ] || echo "time,iface,mac,gw,gw_mac" > mac.csv
echo "$t,$iface,$(ifconfig $iface 2>/dev/null | awk '/ether/{print $2}'),$gw,$(arp -n $gw 2>/dev/null | awk '{print $4}')" >> mac.csv
# 201.224.61.136 = last C&W hop before traffic leaves Panama: loss there is inside their network.
for h in ${gw:-192.168.40.1} 201.224.61.136 1.1.1.1 8.8.8.8; do
  r=$(ping -c 100 -i 0.2 -q $h 2>&1 | tail -2 | tr '\n' ' ')
  loss=$(echo "$r" | grep -oE '[0-9.]+% packet loss' | cut -d% -f1)
  rtt=$(echo "$r" | grep -oE '[0-9.]+/[0-9.]+/[0-9.]+/[0-9.]+' | tr / ,)
  echo "$t,$iface,$h,${loss:-100},${rtt:-,,,}" >> ping.csv
done
{ echo "== $t"; traceroute -n -q 3 -w 2 -m 12 1.1.1.1; } >> traceroute.log 2>&1
# networkQuality moves about 2.3 GB (1.4 down, 0.9 up) on a fast line, so run it rarely.
# Run it every 6 h, or every 30 min while the app's last check (checks.csv, past 10 min) was slow.
last=$(grep "^== " speed.log 2>/dev/null | tail -1 | cut -c4-)
ago=$(( $(date +%s) - $(date -j -f "%F %T" "${last:-1970-01-01 00:00:00}" +%s 2>/dev/null || echo 0) ))
slow=$(tail -1 checks.csv 2>/dev/null | awk -F, -v since="$(date -v-10M "+%F %T")" '$1 >= since && $5 == "slow"')
{ [ $ago -ge 21600 ] || { [ -n "$slow" ] && [ $ago -ge 1800 ]; }; } && { echo "== $t"; networkQuality -s; } >> speed.log 2>&1
exit 0
