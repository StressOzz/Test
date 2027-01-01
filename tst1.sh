cat > /usr/bin/fastfetch <<'EOF'
#!/bin/sh

CYAN='\033[1;36m'
BLUE='\033[1;34m'
GREEN='\033[1;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

host="$(cat /proc/sys/kernel/hostname 2>/dev/null)"
board="$(cat /tmp/sysinfo/model 2>/dev/null)"
[ -n "$board" ] || board="Unknown"

. /etc/openwrt_release 2>/dev/null
os="$DISTRIB_DESCRIPTION"
kernel="$(uname -r)"

uptime="$(awk '{print int($1)}' /proc/uptime)"
up="$(awk -v s="$uptime" 'BEGIN {
d=int(s/86400); h=int(s%86400/3600); m=int(s%3600/60)
if(d) printf "%d days, ",d
printf "%d hrs, %d mins",h,m
}')"

packages="$(apk info 2>/dev/null | wc -l | tr -d ' ')"

cpu="$(awk -F ': *' '
/system type|model name|Hardware|Processor/ {
if(length($2)>0) {print $2; exit}
}' /proc/cpuinfo)"

[ -n "$cpu" ] || cpu="Unknown"
cores="$(grep -c '^processor' /proc/cpuinfo)"
[ "$cores" -gt 0 ] 2>/dev/null || cores=1

memory="$(awk '
/MemTotal:/ {t=$2}
/MemAvailable:/ {a=$2}
END {
if(!a) a=0
printf "%.2f MiB / %.2f MiB (%.0f%%)",(t-a)/1024,t/1024,(t-a)*100/t
}' /proc/meminfo)"

disk="$(df -h /overlay 2>/dev/null | awk 'NR==2 {
print $3 " / " $2 " (" $5 ") - overlay"
}')"
[ -n "$disk" ] || disk="Unknown"

ip="$(ubus call network.interface.wan status 2>/dev/null | jsonfilter -e '@["ipv4-address"][0].address')"
[ -n "$ip" ] || ip="$(ubus call network.interface.lan status 2>/dev/null | jsonfilter -e '@["ipv4-address"][0].address')"
[ -n "$ip" ] || ip="Unknown"

terminal="local"
[ -n "$SSH_CONNECTION" ] && terminal="dropbear"

locale="$(date +%Z)"
[ -n "$locale" ] || locale="Unknown"

line() {
	printf "${CYAN}%-38s${NC}  ${BLUE}%-10s${NC} %s\n" "$1" "$2" "$3"
}

printf '\n'
line '       _________' 'OS:' "$os"
line '      /        /\\' 'Host:' "$board"
line '     /  OPEN  /  \\' 'Kernel:' "Linux $kernel"
line '    /  WRT   /    \\' 'Uptime:' "$up"
line '   /________/      \\' 'Packages:' "$packages (apk)"
line '   \\        \\      /' 'Shell:' 'ash'
line '    \\________\\____/' 'Terminal:' "$terminal"
line '' 'CPU:' "$cpu ($cores)"
line '' 'Memory:' "$memory"
line '' 'Disk(/):' "$disk"
line '' 'Local IP:' "$ip"
line '' 'Locale:' "$locale"

printf '\n'
printf '       \033[41m   \033[42m   \033[43m   \033[44m   \033[45m   \033[46m   \033[47m   \033[0m\n'
printf '\n'
EOF

chmod +x /usr/bin/fastfetch
/usr/bin/fastfetch
