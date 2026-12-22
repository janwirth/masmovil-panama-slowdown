#!/bin/bash
# Give Wi-Fi a random MAC address. Measure speed before and after, and how long the internet drops.
# Usage: new-mac.sh          run it (asks for the sudo password; about 2-5 minutes)
#        new-mac.sh --print  only print a random MAC; changes nothing
#        new-mac.sh --test   check the calculations; changes nothing
# Results: mac-changes.csv (one row per run) and mac-changes.log (full networkQuality output).
IF=en0
DIR=$HOME/netlog
CSV=$DIR/mac-changes.csv
LOG=$DIR/mac-changes.log

mac() { ifconfig "$IF" | awk '/ether/{print $2}'; }
# Router IP and MAC. Both identify the network, because macOS hides the Wi-Fi name.
router() {
  local ip m
  ip=$(ipconfig getoption "$IF" router 2>/dev/null) && [ -n "$ip" ] || return 1
  m=$(arp -n "$ip" 2>/dev/null | awk -v i="$IF" '$0 ~ " on " i " " && $4 ~ /:/ {print $4; exit}')
  [ -n "$m" ] && echo "$ip/$m"
}
# The app runs this with no terminal, so a password prompt is impossible.
# With the sudoers rule in app/build.sh, ifconfig needs no password; else ask for one.
auth() { sudo -n -l /sbin/ifconfig "$IF" ether 02:00:00:00:00:00 >/dev/null 2>&1 || sudo -v; }
now() { perl -MTime::HiRes=time -e 'printf "%.2f\n", time'; }

newmac() {
  local h m i
  h=$(openssl rand -hex 6) || return 1
  # First byte: locally administered (bit 1 set), unicast (bit 0 clear).
  m=$(printf '%02x' $(( (0x${h:0:2} & 0xfc) | 0x02 )))
  for i in 2 4 6 8 10; do m="$m:${h:$i:2}"; done
  [[ $m =~ ^[0-9a-f][26ae](:[0-9a-f]{2}){5}$ ]] && echo "$m"
}

# stdin: networkQuality output. $1: Downlink or Uplink. Prints Mbps, or nothing if missing.
mbps() { awk -v k="$1 capacity:" 'index($0,k)==1{v=$3; if($4=="Gbps")v*=1000; if($4=="Kbps")v/=1000; if($4=="bps")v/=1000000; print v; exit}'; }

# stdin: "time router" for each ping reply. $1: only count replies through this router (optional).
# Adds up gaps over 2 s; shorter gaps can be normal packet loss.
dropout() { awk -v h="$1" 'h!="" && $2!=h{next} n++ && $1-p>2{s+=$1-p} {p=$1} END{printf "%.1f\n", s}'; }

# stdin: as above. $1: home router, $2: ignore replies before this time, $3: time now.
# True after 10 s of replies through the home router, with no gap over 2 s and no other network.
stable() {
  awk -v h="$1" -v t="$2" -v n="$3" '$1<=t{next} $2!=h{s=0;next} !s||$1-p>2{s=$1} {p=$1}
    END{exit !(s && p-s>=10 && n-p<3)}'
}

# One ping process per probe, so an old IP or route cannot skew the result.
# Skip a reply if the network changed during the ping.
probe() {
  local r
  while :; do
    r=$(router)
    ping -b "$IF" -c 1 -W 500 1.1.1.1 >/dev/null 2>&1 && [ -n "$r" ] && [ "$(router)" = "$r" ] && echo "$(now) $r"
    sleep 0.2
  done
}

# $1: before or after. Sets DOWN and UP.
speed() {
  local out i
  # The netlog job also runs networkQuality. Two tests at once would skew both.
  for i in {1..90}; do pgrep -x networkQuality >/dev/null || break; sleep 1; done
  echo "Testing speed $1 the change..."
  out=$(networkQuality -s 2>&1)
  { echo "== $(date '+%F %T') $1 mac=$(mac)"; echo "$out"; } >> "$LOG"
  DOWN=$(echo "$out" | mbps Downlink)
  UP=$(echo "$out" | mbps Uplink)
  echo "  Down: ${DOWN:-?} Mbps  Up: ${UP:-?} Mbps"
}

case "$1" in
  --print) newmac; exit ;;
  --test)
    # Same pattern as the 2026-12-01 run: home (H), then the iPhone hotspot (P), then home again.
    t=$(echo "10 H"; for i in {15..22}; do echo "$i P"; done; for i in {28..38}; do echo "$i H"; done)
    [ "$(echo "$t" | dropout H)" = 18.0 ] &&
    [ "$(echo "$t" | dropout)" = 11.0 ] &&
    [ "$(printf '10 H\n10.3 H\n' | dropout H)" = 0.0 ] &&
    echo "$t" | stable H 12 39 &&
    ! echo "$t" | head -9 | stable H 12 23 &&
    ! echo "$t" | head -15 | stable H 12 34 &&
    ! echo "$t" | stable H 12 45 &&
    ! (echo "$t"; echo "39 P") | stable H 12 39 &&
    [ "$(echo 'Downlink capacity: 0.000 bps' | mbps Downlink)" = 0 ] &&
    [ "$(echo 'Downlink capacity: 16.121 Mbps' | mbps Downlink)" = 16.121 ] &&
    [ "$(echo 'Uplink capacity: 1.2 Gbps' | mbps Uplink)" = 1200 ] &&
    [ -z "$(echo 'Downlink capacity: 5 Mbps' | mbps Uplink)" ] &&
    newmac >/dev/null && echo "tests OK" && exit 0
    echo "tests FAILED" >&2; exit 1 ;;
  "") ;;
  *) echo "Usage: $0 [--print|--test]" >&2; exit 2 ;;
esac

auth || exit 1
new=$(newmac) || { echo "Could not generate a MAC." >&2; exit 1; }
start=$(date '+%F %T')
old=$(mac)
oldip=$(ipconfig getifaddr "$IF")
ping -b "$IF" -c 1 -W 1000 1.1.1.1 >/dev/null 2>&1 # Fills the ARP table.
home=$(router) || { echo "Cannot identify the Wi-Fi router. Join your home Wi-Fi first." >&2; exit 1; }
case "$home" in 172.20.10.*) echo "This is an iPhone hotspot. Join your home Wi-Fi first." >&2; exit 1 ;; esac
echo "Router: $home"
echo "Old: $old  IP: ${oldip:-none}"
echo "New: $new"
speed before; down1=$DOWN up1=$UP
[ "$(router)" = "$home" ] || { echo "The network changed during the first speed test. Nothing was changed; run this again." >&2; exit 1; }

# Ask again if sudo timed out during the test, while Wi-Fi is still up.
auth || exit 1
tmp=$(mktemp) || exit 1
probe > "$tmp" & pid=$!
trap 'kill $pid 2>/dev/null; rm -f "$tmp"; networksetup -setairportpower "$IF" on' EXIT
trap 'exit 130' INT TERM
sleep 3
base=; grep -qF " $home" "$tmp" && base=1

echo "Changing MAC. Wi-Fi drops now..."
networksetup -setairportpower "$IF" off
sleep 1
sudo -n ifconfig "$IF" ether "$new" 2>/dev/null
networksetup -setairportpower "$IF" on
# Some Macs refuse the change while Wi-Fi is off, so retry before it rejoins.
for _ in {1..20}; do
  [ "$(mac)" = "$new" ] && break
  sudo -n ifconfig "$IF" ether "$new" 2>/dev/null
  sleep 0.1
done
on=$(now)

echo "Waiting for 10 s of stable home internet (up to 90 s)..."
up=
for _ in {1..90}; do
  stable "$home" "$on" "$(now)" < "$tmp" && { up=1; break; }
  sleep 1
done
kill $pid 2>/dev/null; wait $pid 2>/dev/null

other=$(awk -v h="$home" '$2!=h && !x[$2]++{printf "%s%s", c, $2; c=" "}' "$tmp")
drop= any=
if [ -n "$base" ] && [ -n "$up" ]; then
  drop=$(dropout "$home" < "$tmp")
  any=$(dropout < "$tmp")
fi
DOWN= UP= ip1=
if [ -n "$up" ]; then
  ip1=$(ipconfig getifaddr "$IF")
  speed after
fi
cur=$(mac)
ip=$(ipconfig getifaddr "$IF")
end=$(router)
if [ -z "$up" ]; then result=home_not_stable
elif [ "$end" != "$home" ] || [ -z "$ip" ] || [ "$ip" != "$ip1" ]; then
  # Part of the speed test may have used another network, so do not keep it.
  result=network_changed_during_test; DOWN= UP=
elif [ "$cur" = "$old" ]; then result=mac_not_changed
elif [ "$cur" != "$new" ]; then result=macos_chose_other_mac
elif ! awk -v d="$DOWN" -v u="$UP" 'BEGIN{exit !(d>0 && u>0)}'; then result=speed_test_failed
else result=ok
fi

[ -f "$CSV" ] || echo "time,old_mac,requested_mac,final_mac,old_ip,new_ip,down_before,up_before,down_after,up_after,home_dropout_s,any_network_dropout_s,home_router,other_routers,result" > "$CSV"
echo "$start,$old,$new,$cur,$oldip,$ip,$down1,$up1,$DOWN,$UP,$drop,$any,$home,$other,$result" >> "$CSV"

echo
echo "Result:   $result"
echo "MAC:      $old -> $cur"
echo "IP:       ${oldip:-none} -> ${ip:-none}"
echo "Download: ${down1:-?} -> ${DOWN:-?} Mbps"
echo "Upload:   ${up1:-?} -> ${UP:-?} Mbps"
echo "Home Wi-Fi dropout:  ${drop:-not measured}${drop:+ s (accurate to about 1 s)}"
echo "Any-network dropout: ${any:-not measured}${any:+ s}"
[ -n "$other" ] && echo "Also joined another network: $other"
echo "Saved:    $CSV"
case "$result" in
  home_not_stable) echo "Home Wi-Fi was not stable within 90 s. Check the Wi-Fi menu." >&2 ;;
  network_changed_during_test) echo "The network or IP changed during the second speed test, so that speed was not saved." >&2 ;;
  speed_test_failed) echo "The second speed test is incomplete. See $LOG" >&2 ;;
  mac_not_changed|macos_chose_other_mac) echo "macOS did not keep the requested MAC. To try another way, forget the network in System Settings > Wi-Fi > Advanced, then rejoin it." >&2 ;;
esac
[ "$result" = ok ]
