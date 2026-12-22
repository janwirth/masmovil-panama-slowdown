#!/bin/bash
# One sample: loss/latency to router, Cloudflare, Google; route; quick 5 MB download every run; full speed test every ~30 min, or when the quick one is slow. Run by launchd every 5 min.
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
# Quick check: 5 MB is about 2 s at the throttled ~20 Mbps. It reads low on fast lines (TCP ramp-up), so it only flags.
[ -f quick.csv ] || echo "time,iface,down_mbps" > quick.csv
q=$(curl -s -o /dev/null -m 20 -w "%{speed_download}" -r 0-4999999 "https://mensura.cdn-apple.com/api/v1/gm/large" | awk "{printf \"%.1f\", \$1*8/1000000}")
echo "$t,$iface,${q:-0}" >> quick.csv
{ [ $(( 10#$(date +%M) % 30 )) -lt 5 ] || awk -v q="${q:-0}" "BEGIN{exit !(q<30)}"; } && { echo "== $t"; networkQuality -s; } >> speed.log 2>&1
exit 0
