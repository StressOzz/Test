cat > /usr/bin/fastfetch <<'EOF'
#!/bin/sh

CYAN='\033[1;36m'
BLUE='\033[1;34m'
GREEN='\033[1;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

board="$(cat /tmp/sysinfo/model 2>/dev/null)"
[ -n "$board" ] || board="$(ubus call system board 2>/dev/null | jsonfilter -e '@.model')"
[ -n "$board" ] || board="Unknown"

os="$(. /etc/openwrt_release 2>/dev/null; echo "$DISTRIB_DESCRIPTION")"
kernel="$(uname -r)"
uptime="$(awk '{print int($1)}' /proc/uptime)"
up="$(awk -v s="$uptime" 'BEGIN {d=int(s/86400); h=int(s%86400/3600); m=int(s%3600/60); if(d) printf "%d days, ",d; printf "%d hrs, %d mins",h,m}')"

packages="$(apk info 2>/dev/null | wc -l | tr -d ' ')"
shell="ash $(busybox | head -n 1 | awk '{print $2}')"

cpu="$(awk -F ': ' '/system type|model name|Hardware/ {print $2; exit}' /proc/cpuinfo)"
[ -n "$cpu" ] || cpu="Unknown"
cores="$(grep -c '^processor' /proc/cpuinfo)"
[ "$cores" -gt 0 ] 2>/dev/null || cores=1

memory="$(awk '/MemTotal:/ {t=$2} /MemAvailable:/ {a=$2} END {if(!a) a=0; printf "%.2f MiB / %.2f MiB (%.0f%%)",(t-a)/1024,t/1024,(t-a)*100/t}' /proc/meminfo)"

disk="$(df -h /overlay 2>/dev/null | awk 'NR==2 {print $3 " / " $2 " (" $5 ") - overlay"}')"
[ -n "$disk" ] || disk="Unknown"

ip="$(ubus call network.interface.wan status 2>/dev/null | jsonfilter -e '@["ipv4-address"][0].address')"
[ -n "$ip" ] || ip="$(ip -4 addr show br-lan 2>/dev/null | awk '/inet / {sub(/\/.*/,"",$2); print $2; exit}')"
[ -n "$ip" ] || ip="Unknown"

terminal="local"
[ -n "$SSH_CONNECTION" ] && terminal="dropbear"

printf '\n'
printf "${CYAN}       ____        _       __     __${NC}       ${BLUE}root@%s${NC}\n" "$(hostname)"
printf "${CYAN}      / __ \\____  ___  ___/ /__  / /${NC}       ---------------------\n"
printf "${CYAN}     / / / / __ \\/ _ \\/ __  / _ \\/ /${NC}      ${BLUE}OS:${NC}       %s\n" "$os"
printf "${CYAN}    / /_/ / /_/ /  __/ /_/ /  __/ /${NC}      ${BLUE}Host:${NC}     %s\n" "$board"
printf "${CYAN}    \\____/ .___/\\___/\\__,_/\\___/_/${NC}      ${BLUE}Kernel:${NC}   Linux %s\n" "$kernel"
printf "${CYAN}        /_/                         ${NC}      ${BLUE}Uptime:${NC}   %s\n" "$up"
printf '                                            %bPackages:%b %s (apk)\n' "$BLUE" "$NC" "$packages"
printf '                                            %bShell:%b    %s\n' "$BLUE" "$NC" "$shell"
printf '                                            %bTerminal:%b %s\n' "$BLUE" "$NC" "$terminal"
printf '                                            %bCPU:%b      %s (%s)\n' "$BLUE" "$NC" "$cpu" "$cores"
printf '                                            %bMemory:%b   %s\n' "$BLUE" "$NC" "$memory"
printf '                                            %bDisk(/):%b %s\n' "$BLUE" "$NC" "$disk"
printf '                                            %bLocal IP:%b %s\n' "$BLUE" "$NC" "$ip"
printf '                                            %bLocale:%b  %s\n' "$BLUE" "$NC" "$(date +%Z)"
printf '\n'
printf '       \033[41m   \033[42m   \033[43m   \033[44m   \033[45m   \033[46m   \033[47m   \033[0m\n'
printf '\n'
EOF

chmod +x /usr/bin/fastfetch
fastfetch
