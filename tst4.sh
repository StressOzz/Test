mkdir -p /usr/share/fastfetch

cat > /usr/share/fastfetch/logo.txt <<'LOGO'
                         ███████▒
                         ░▓████████░  ▒████░
                       ▒███▒             ▓███
                     ▒███▒                ▒███
                    ▓███░▓▓      ▓▓░       ███▒
    ░▒▒▒▒▒▒▒▒░     ███▒  ░░      ░░        ░███
 ░▒░░░░▒░░░░░▒█   ▒██▓                      ███░
        ░░░░░▒█   ▓██▓                      ███░
         ░░░░░█░  ▓██▓   ░███  ░███         ███
         ░░░░░▒█  ▒███     ▒█████          ███░
         ░░░░░▒█   ▒███                  ▒███░
   ░      ░░▒█▓      ████▒          ░▓█████▒
     ░▒▒▒░▓████        ▒██████████████▓░
           ░▓████▒           ███
              ▒████▓░       ▓██▒
                 ▓████▓     ███░
                   ░██████░░███
                      ░███████▓
                         ▒█████░
                          ▓██████
                          ▒███ ███
LOGO

cat > /usr/bin/fastfetch <<'EOF'
#!/bin/sh

C='\033[38;5;51m'
B='\033[38;5;39m'
P='\033[38;5;141m'
G='\033[38;5;82m'
W='\033[1;37m'
D='\033[38;5;245m'
NC='\033[0m'

LOGO='/usr/share/fastfetch/logo.txt'

. /etc/openwrt_release 2>/dev/null

host="$(cat /proc/sys/kernel/hostname 2>/dev/null)"
board="$(cat /tmp/sysinfo/model 2>/dev/null)"
kernel="$(uname -r)"

uptime="$(awk '{print int($1)}' /proc/uptime)"
up="$(awk -v s="$uptime" 'BEGIN {
d=int(s/86400); h=int(s%86400/3600); m=int(s%3600/60)
if(d) printf "%dd ",d
printf "%dh %dm",h,m
}')"

cpu="$(awk -F ': *' '/model name|Hardware|Processor|system type/ {
if($2!=""){print $2;exit}
}' /proc/cpuinfo)"
[ -n "$cpu" ] || cpu="$(uname -m)"

cores="$(grep -c '^processor' /proc/cpuinfo)"
[ "$cores" -gt 0 ] 2>/dev/null || cores=1

mem="$(awk '/MemTotal:/ {t=$2} /MemAvailable:/ {a=$2} END {
if(!a)a=0
if(t>0) printf "%.0f / %.0f MiB (%d%%)",(t-a)/1024,t/1024,(t-a)*100/t
}' /proc/meminfo)"

disk="$(df -h /overlay 2>/dev/null | awk 'NR==2 {
print $3 "/" $2 " (" $5 ")"
}')"

ip="$(ubus call network.interface.wan status 2>/dev/null | jsonfilter -e '@["ipv4-address"][0].address')"
[ -n "$ip" ] || ip="Unknown"

pkgs="$(apk info 2>/dev/null | wc -l | tr -d ' ')"

# Calculate visible logo width (UTF-8 block characters occupy one cell)
width="$(LC_ALL=C awk '{
s=$0
n=gsub(/[░▒▓█]/,"",s)
w=length(s)+n
if(w>max)max=w
} END {print max+0}' "$LOGO")"

lines="$(wc -l < "$LOGO" | tr -d ' ')"

printf '\n'

i=1
while [ "$i" -le "$lines" ]; do
    line="$(sed -n "${i}p" "$LOGO")"

    # Calculate current line's visible width
    line_width="$(printf '%s\n' "$line" | LC_ALL=C awk '{
s=$0
n=gsub(/[░▒▓█]/,"",s)
print length(s)+n
}')"

    padding=$((width - line_width))
    [ "$padding" -lt 0 ] && padding=0

    printf '%s' "$line"
    printf '%*s   ' "$padding" ''

    case "$i" in
        1)  printf "${P}root@%s${NC} ${D}// CYBER TERMINAL${NC}" "$host" ;;
        2)  printf "${D}============================================================${NC}" ;;
        3)  printf "${B}OS          ${NC}${W}%s${NC}" "$DISTRIB_DESCRIPTION" ;;
        4)  printf "${B}Host        ${NC}${W}%s${NC}" "$board" ;;
        5)  printf "${B}Kernel      ${NC}${W}%s${NC}" "$kernel" ;;
        6)  printf "${B}Uptime      ${NC}${W}%s${NC}" "$up" ;;
        7)  printf "${B}Packages    ${NC}${W}%s (apk)${NC}" "$pkgs" ;;
        8)  printf "${B}Shell       ${NC}${W}BusyBox ash${NC}" ;;
        9)  printf "${B}Terminal    ${NC}${W}Dropbear SSH${NC}" ;;
        10) printf "${B}CPU         ${NC}${W}%s${NC}" "$cpu" ;;
        11) printf "${B}Cores       ${NC}${W}%s${NC}" "$cores" ;;
        12) printf "${B}Memory      ${NC}${W}%s${NC}" "$mem" ;;
        13) printf "${B}Disk        ${NC}${W}%s${NC}" "$disk" ;;
        14) printf "${B}Local IP    ${NC}${W}%s${NC}" "$ip" ;;
        15) printf "${B}Architecture${NC}${W}%s${NC}" "$(uname -m)" ;;
        16) printf "${B}Timezone    ${NC}${W}%s${NC}" "$(date +%Z)" ;;
        17) printf "${B}Status      ${NC}${G}ONLINE${NC}" ;;
        18) printf "${B}System      ${NC}${W}OPENWRT${NC}" ;;
    esac

    printf '\n'
    i=$((i + 1))
done

printf '\n'
printf "${C}  ▰ ▰ ▰ ▰${NC} ${B}▰ ▰ ▰ ▰${NC} ${P}▰ ▰ ▰ ▰${NC}\n"
printf "${D}  CYBER CITY // NETWORK ESTABLISHED${NC}\n\n"
EOF

chmod +x /usr/bin/fastfetch
/usr/bin/fastfetch
