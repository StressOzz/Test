#!/bin/sh
# ============================================================================
#  Zapret2 Fs — модуль Zapret Manager
#  Ставит Zapret2 (1andrevich/zapret2-openwrt) и применяет стратегии
#  Flowseal (Flowseal/zapret-discord-youtube, general*.bat).
#
#  Стратегии и блобы в скрипте не хранятся: архив репозитория скачивается
#  заново при каждом применении, все general*.bat конвертируются на лету
#  в параметры nfqws2, блобы из bin/ кладутся в /opt/zapret2/files/fake/.
#
#  Для ACTIVE_DISCORD и ACTIVE_GAME — отдельный выбор блоба (по умолчанию
#  stun.bin). Пункты меню повторяют стиль Zapret Manager.
#
#  CLI:      sh zapret2fs.sh            меню
#            sh zapret2fs.sh status     JSON для панели
#            sh zapret2fs.sh apply      применить сохранённый выбор
#  Панель:   zapret2fs_action <команда> [аргументы]  → JSON
# ============================================================================

Z2FS_VER="1.0"
Z2FS_GH_REPO="${Z2FS_GH_REPO:-Flowseal/zapret-discord-youtube}"
Z2FS_GH_ARCHIVE="${Z2FS_GH_ARCHIVE:-https://github.com/$Z2FS_GH_REPO/archive/refs/heads/main.zip}"
Z2FS_REL_URL="${Z2FS_REL_URL:-https://github.com/1andrevich/zapret2-openwrt/releases/latest/download}"

Z2FS_BASE="${Z2FS_BASE:-/opt/zapret2}"
Z2FS_FAKE="${Z2FS_FAKE:-$Z2FS_BASE/files/fake}"
Z2FS_IPSET="${Z2FS_IPSET:-$Z2FS_BASE/ipset}"
# uci-конфиг (его правит LuCI) и рантайм-конфиг, который читает init
Z2FS_UCICFG="${Z2FS_UCICFG:-/etc/config/zapret2}"
Z2FS_SEC="${Z2FS_SEC:-zapret2.config}"
Z2FS_RTCFG="${Z2FS_RTCFG:-$Z2FS_BASE/config}"
Z2FS_INIT="${Z2FS_INIT:-/etc/init.d/zapret2}"
Z2FS_STATE="${Z2FS_STATE:-/etc/zapret2fs}"
Z2FS_WORK="${Z2FS_WORK:-/tmp/zapret2fs}"

Z2FS_PORTS_TCP="${Z2FS_PORTS_TCP:-80,443,2053,2083,2087,2096,8443}"
Z2FS_PORTS_UDP="${Z2FS_PORTS_UDP:-443,19294-19344,50000-50100}"
# Flowseal при включённом Game Filter подставляет такие диапазоны
Z2FS_GAME_TCP="${Z2FS_GAME_TCP:-1024-65535}"
Z2FS_GAME_UDP="${Z2FS_GAME_UDP:-1024-65535}"

GREEN='\033[1;32m'; CYAN='\033[1;36m'; YELLOW='\033[1;33m'; MAGENTA='\033[1;35m'
RED='\033[1;31m'; BOLD='\033[1m'; NC='\033[0m'

_z2fs_say()  { printf '%b\n' "$*"; }
_z2fs_plain() { GREEN=''; CYAN=''; YELLOW=''; MAGENTA=''; RED=''; BOLD=''; NC=''; }
_z2fs_ok()   { _z2fs_say "${GREEN}   ✓${NC} $*"; }
_z2fs_ng()   { _z2fs_say "${YELLOW}   !${NC} $*"; }
_z2fs_bad()  { _z2fs_say "${RED}ОШИБКА:${NC} $*"; }
_z2fs_step() { _z2fs_say "${CYAN}==>${NC} $*"; }

# JSON-экранирование (одна строка / многострочный текст)
_z2fs_esc() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/ /g' | tr -d '\000-\037'
}
_z2fs_esc_ml() {
	printf '%s\n' "$1" | tr -d '\000-\011\013-\037' |
		awk '{ gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); printf "%s\\n", $0 }'
}
_z2fs_size_txt() {
	awk -v b="$1" 'BEGIN { if (b >= 1048576) printf "%.1f МБ", b / 1048576; else if (b >= 1024) printf "%.1f КБ", b / 1024; else printf "%d Б", b }'
}
_z2fs_fsize() { [ -s "$1" ] && wc -c < "$1" | tr -d ' ' || echo 0; }

# ---------------------------------------------------------------- состояние
_z2fs_state_load() {
	Z2FS_STRAT="general"; Z2FS_DISCORD="stun.bin"; Z2FS_GAME="stun.bin"
	[ -f "$Z2FS_STATE/state" ] && . "$Z2FS_STATE/state" 2>/dev/null
	[ -n "$Z2FS_STRAT" ]   || Z2FS_STRAT="general"
	[ -n "$Z2FS_DISCORD" ] || Z2FS_DISCORD="stun.bin"
	[ -n "$Z2FS_GAME" ]    || Z2FS_GAME="stun.bin"
}

_z2fs_state_save() {
	mkdir -p "$Z2FS_STATE" 2>/dev/null
	{
		printf "Z2FS_STRAT='%s'\n"   "$Z2FS_STRAT"
		printf "Z2FS_DISCORD='%s'\n" "$Z2FS_DISCORD"
		printf "Z2FS_GAME='%s'\n"    "$Z2FS_GAME"
	} > "$Z2FS_STATE/state"
}

_z2fs_installed() { [ -x "$Z2FS_INIT" ] && [ -f "$Z2FS_RTCFG" ] && [ -f "$Z2FS_UCICFG" ]; }
_z2fs_running()   { pgrep -x nfqws2 >/dev/null 2>&1 || pgrep -f 'bin/nfqws2' >/dev/null 2>&1; }

# ---------------------------------------------------------------- загрузка
_z2fs_get() { # url dest
	[ -n "$1" ] || return 1
	if command -v wget >/dev/null 2>&1; then
		wget -q -T 90 -O "$2" "$1" 2>/dev/null && [ -s "$2" ] && return 0
	fi
	command -v uclient-fetch >/dev/null 2>&1 &&
		uclient-fetch -q -T 90 -O "$2" "$1" 2>/dev/null && [ -s "$2" ] && return 0
	command -v curl >/dev/null 2>&1 &&
		curl -fsSL -m 90 -o "$2" "$1" 2>/dev/null && [ -s "$2" ] && return 0
	return 1
}

_z2fs_pkg_install() {
	if command -v apk >/dev/null 2>&1; then apk add --allow-untrusted "$@" >/dev/null 2>&1
	else opkg update >/dev/null 2>&1; opkg install "$@" >/dev/null 2>&1; fi
}

_z2fs_pkg_remove() {
	if command -v apk >/dev/null 2>&1; then apk del "$@" >/dev/null 2>&1
	else opkg remove "$@" >/dev/null 2>&1; fi
}

# Свежий архив репозитория → $Z2FS_SRC
_z2fs_repo_fetch() {
	_z2fs_step "Загружаем репозиторий Flowseal"
	mkdir -p "$Z2FS_WORK" || return 1
	rm -rf "$Z2FS_WORK/src" "$Z2FS_WORK/repo.zip"
	mkdir -p "$Z2FS_WORK/src"
	_z2fs_get "$Z2FS_GH_ARCHIVE" "$Z2FS_WORK/repo.zip" ||
		{ _z2fs_bad "архив репозитория не скачался — проверьте интернет и GitHub"; return 1; }
	if ! command -v unzip >/dev/null 2>&1; then
		_z2fs_pkg_install unzip || { _z2fs_bad "нет unzip и не удалось его поставить"; return 1; }
	fi
	unzip -qo "$Z2FS_WORK/repo.zip" -d "$Z2FS_WORK/src" 2>/dev/null ||
		{ _z2fs_bad "архив повреждён"; return 1; }
	Z2FS_SRC="$(ls -d "$Z2FS_WORK"/src/*/ 2>/dev/null | head -n1)"
	Z2FS_SRC="${Z2FS_SRC%/}"
	[ -n "$Z2FS_SRC" ] && [ -f "$Z2FS_SRC/service.bat" ] ||
		{ _z2fs_bad "в архиве нет репозитория Flowseal"; return 1; }
	_z2fs_strat_list > "$Z2FS_WORK/strategies.txt"
	_z2fs_ok "стратегий: $(wc -l < "$Z2FS_WORK/strategies.txt" | tr -d ' '), блобов: $(ls "$Z2FS_SRC"/bin/*.bin 2>/dev/null | wc -l | tr -d ' ')"
}

_z2fs_src_ready() { [ -n "$Z2FS_SRC" ] && [ -f "$Z2FS_SRC/service.bat" ]; }

_z2fs_src_ensure() {
	[ -n "$Z2FS_SRC" ] || Z2FS_SRC="$(ls -d "$Z2FS_WORK"/src/*/ 2>/dev/null | head -n1)"
	Z2FS_SRC="${Z2FS_SRC%/}"
	_z2fs_src_ready || _z2fs_repo_fetch >/dev/null 2>&1
	_z2fs_src_ready
}

# Список стратегий: general*.bat из репозитория
_z2fs_strat_list() {
	if _z2fs_src_ready; then
		for f in "$Z2FS_SRC"/general*.bat; do
			[ -f "$f" ] && basename "$f" .bat
		done
	elif [ -s "$Z2FS_STATE/strategies.txt" ]; then
		cat "$Z2FS_STATE/strategies.txt"
	else
		return 1
	fi
}

_z2fs_strat_cache_save() { # stdin → кэш
	mkdir -p "$Z2FS_STATE"
	cat > "$Z2FS_STATE/strategies.txt"
}

# Список блобов: сначала репозиторий, потом то, что уже лежит на роутере
_z2fs_blob_list() {
	if _z2fs_src_ready && [ -d "$Z2FS_SRC/bin" ]; then
		for f in "$Z2FS_SRC"/bin/*.bin; do [ -f "$f" ] && basename "$f"; done
	elif [ -d "$Z2FS_FAKE" ]; then
		for f in "$Z2FS_FAKE"/*.bin; do [ -f "$f" ] && basename "$f"; done
	fi
}

_z2fs_blob_where() { # имя → путь (репозиторий приоритетнее)
	if _z2fs_src_ready && [ -f "$Z2FS_SRC/bin/$1" ]; then echo "$Z2FS_SRC/bin/$1"
	elif [ -f "$Z2FS_FAKE/$1" ]; then echo "$Z2FS_FAKE/$1"
	else return 1; fi
}

# Таблица «имя блоба → файл» из lua/blobs.lua репозитория
_z2fs_blobmap() {
	mkdir -p "$Z2FS_WORK"
	if _z2fs_src_ready && [ -f "$Z2FS_SRC/lua/blobs.lua" ]; then
		tr -d '\r' < "$Z2FS_SRC/lua/blobs.lua" | awk -F'"' '
			/^[ \t]*[A-Za-z_0-9]+[ \t]*=[ \t]*"/ {
				n = $1
				sub(/^[ \t]*/, "", n); sub(/[ \t]*=.*$/, "", n)
				print n, $2
			}' > "$Z2FS_WORK/blobmap.txt"
		return 0
	fi
	: > "$Z2FS_WORK/blobmap.txt"
}

# ---------------------------------------------------------------- конвертер
# Flowseal general*.bat (winws2) → NFQWS2_OPT (nfqws2 на OpenWrt)
# winws2 — это тот же zapret2, поэтому lua-desync и его параметры совпадают;
# убираем только виндовое (--wf-*, --lua-init) и подставляем пути роутера.
_z2fs_write_awk() {
	mkdir -p "$Z2FS_WORK"
	cat > "$Z2FS_WORK/conv.awk" <<'Z2FS_AWK'
function unq(s,   o, i, c, q) {
	o = ""; q = 0
	for (i = 1; i <= length(s); i++) {
		c = substr(s, i, 1)
		if (c == "\"") { q = !q; continue }
		if (q && c == " ") c = "_"
		o = o c
	}
	return o
}
function addref(n) {
	if (n == "" || n ~ /^0x/) return
	if (!(n in REFSEEN)) { REFSEEN[n] = 1; REFL[++NREF] = n }
}
# функции, у которых blob=<имя> — это ИМЯ ПЕРЕМЕННОЙ, куда кладётся клон
# (динамический блоб), а не файл. Такие имена не объявляются через --blob
function isprod(f) { return f == "tls_client_hello_clone" }
function refok(n) {
	if (n ~ /^0x/) return 1
	if (n in DYN) return 1
	if (n in UNK) return 0
	return (n in RES) || (n in BI)
}
BEGIN {
	while ((getline ln < MAP) > 0) {
		split(ln, a, " ")
		if (a[1] != "") M[a[1]] = a[2]
	}
	close(MAP)
	n = split("fake_default_tls fake_default_http fake_default_quic", bl, " ")
	for (i = 1; i <= n; i++) BI[bl[i]] = 1
	n = split("fake fakeddisorder fakedsplit hostfakesplit multidisorder multisplit syndata udplen send circular wssize tls_client_hello_clone oob rst synack drop pass ipfrag2 tcpseg autottl", fl, " ")
	for (i = 1; i <= n; i++) OKF[fl[i]] = 1
	# quic_upgrade и wssize_compensate в zapret2 нет — они из lua/ самого Flowseal,
	# поэтому подключаем их файлами и разрешаем только если файлы реально лежат
	if (LIQ == "1") OKF["quic_upgrade"] = 1
	if (LIW == "1") OKF["wssize_compensate"] = 1
}
/winws2\.exe"/ { on = 1; sub(/^.*winws2\.exe"/, "") }
on {
	l = $0
	sub(/[ \t]*\^[ \t]*$/, "", l)
	body = body " " l
}
END {
	body = unq(body)
	gsub(/%GameFilterTCP%/, GTCP, body)
	gsub(/%GameFilterUDP%/, GUDP, body)
	gsub(/%LISTS%/, "/opt/zapret2/ipset/fs-", body)
	gsub(/%BIN%/, FAKE "/", body)
	n = split(body, T, /[ \t]+/)

	for (i = 1; i <= n; i++) {
		t = T[i]
		if (t ~ /^--blob=/) {
			nm = substr(t, 8); sub(/:.*/, "", nm)
			BT[nm] = t
			continue
		}
		if (t ~ /^--lua-desync=/) {
			fn = t; sub(/^--lua-desync=/, "", fn); sub(/:.*/, "", fn)
			pr = isprod(fn)
			m = split(t, F, ":")
			for (j = 1; j <= m; j++) {
				if (F[j] ~ /^(blob|pattern|seqovl_pattern)=/) {
					if (pr && F[j] ~ /^blob=/) { DYN[substr(F[j], 6)] = 1; continue }
					addref(substr(F[j], index(F[j], "=") + 1))
				}
				else if (pr && F[j] ~ /^fallback=/)
					addref(substr(F[j], 10))
			}
		}
	}

	for (r = 1; r <= NREF; r++) {
		nm = REFL[r]
		if (nm == "ACTIVE_DISCORD")   RES[nm] = "--blob=ACTIVE_DISCORD:@" FAKE "/" DB
		else if (nm == "ACTIVE_GAME") RES[nm] = "--blob=ACTIVE_GAME:@" FAKE "/" GB
		else if (nm in BT)            RES[nm] = BT[nm]
		else if (nm in M)             RES[nm] = "--blob=" nm ":@" FAKE "/" M[nm]
		else if (nm == "zero256") {
			z = ""
			for (k = 0; k < 256; k++) z = z "00"
			RES[nm] = "--blob=zero256:0x" z
		}
		else if (nm in DYN)           RES[nm] = ""
		else if (nm in BI)            RES[nm] = ""
		else                          UNK[nm] = 1
	}

	kept = 0; drop = 0
	for (i = 1; i <= n; i++) {
		t = T[i]
		if (t == "" || t == "^") continue
		if (t ~ /^--wf-/ || t ~ /^--lua-init/ || t ~ /%LUA%/ || t ~ /^--blob=/) continue
		if (t == "--new") {
			if (kept == 0 || K[kept] == "--new") continue
			K[++kept] = "--new"; continue
		}
		if (t ~ /^--lua-desync=/) {
			fn = t; sub(/^--lua-desync=/, "", fn); sub(/:.*/, "", fn)
			if (!(fn in OKF)) { drop++; continue }
			m = split(t, F, ":"); bad = 0
			for (j = 1; j <= m; j++)
				if (F[j] ~ /^(blob|pattern|seqovl_pattern)=/)
					if (!refok(substr(F[j], index(F[j], "=") + 1))) bad = 1
			if (bad) {
				# :optional — nfqws2 сам пропустит шаг, если блоба нет; строку сохраняем
				if (t ~ /:optional(:|$)/) { keptopt++ }
				else { drop++; continue }
			}
		}
		K[++kept] = t
	}
	while (kept > 0 && K[kept] == "--new") kept--

	for (i = 1; i <= kept; i++) {
		if (K[i] ~ /^--lua-desync=quic_upgrade(:|$)/) uq = 1
		if (K[i] ~ /^--lua-desync=wssize_compensate(:|$)/) uw = 1
	}
	if (uq) print "--lua-init=@" LUAQ
	if (uw) print "--lua-init=@" LUAW
	print "--comment=Flowseal_" NAME
	for (r = 1; r <= NREF; r++) {
		nm = REFL[r]
		if ((nm in RES) && RES[nm] != "") print RES[nm]
	}
	for (i = 1; i <= kept; i++) print K[i]
	printf "[%s] параметров: %d, отброшено lua-desync: %d\n", NAME, kept, drop > "/dev/stderr"
	for (nm in UNK) printf "[%s] пропущен неизвестный блоб: %s\n", NAME, nm > "/dev/stderr"
}
Z2FS_AWK
}

# $1 имя стратегии, $2 discord-блоб, $3 game-блоб → параметры в stdout
_z2fs_convert() {
	_z2fs_cnm="$(printf '%s' "$1" | tr ' ' '_')"
	tr -d '\r' < "$Z2FS_SRC/$1.bat" | awk \
		-v NAME="$_z2fs_cnm" -v DB="$2" -v GB="$3" \
		-v GTCP="$Z2FS_GAME_TCP" -v GUDP="$Z2FS_GAME_UDP" \
		-v MAP="$Z2FS_WORK/blobmap.txt" -v FAKE="$Z2FS_FAKE" \
		-v LIQ="${Z2FS_LUAQ_OK:-0}" -v LIW="${Z2FS_LUAW_OK:-0}" \
		-v LUAQ="$Z2FS_BASE/lua/fs-quic-upgrade.lua" \
		-v LUAW="$Z2FS_BASE/lua/fs-wssize-compensate.lua" \
		-f "$Z2FS_WORK/conv.awk"
}

# ---------------------------------------------------------------- файлы
# Все блобы Flowseal → /opt/zapret2/files/fake/ (с заменой),
# списки → /opt/zapret2/ipset/fs-*.txt
_z2fs_sync_files() {
	mkdir -p "$Z2FS_FAKE" "$Z2FS_IPSET" || return 1
	cp -f "$Z2FS_SRC"/bin/*.bin "$Z2FS_FAKE"/ 2>/dev/null ||
		{ _z2fs_bad "не удалось скопировать блобы"; return 1; }
	chmod a+r "$Z2FS_FAKE"/*.bin 2>/dev/null
	n=0
	for f in "$Z2FS_SRC"/lists/*.txt; do
		[ -f "$f" ] || continue
		cp -f "$f" "$Z2FS_IPSET/fs-$(basename "$f")" && n=$((n + 1))
	done
	for u in list-general-user.txt list-exclude-user.txt ipset-exclude-user.txt; do
		[ -f "$Z2FS_IPSET/fs-$u" ] || : > "$Z2FS_IPSET/fs-$u"
	done
	_z2fs_ok "блобов → $Z2FS_FAKE ($(ls "$Z2FS_FAKE"/*.bin 2>/dev/null | wc -l | tr -d ' ') файлов), списков: $n"
	# quic_upgrade / wssize_compensate живут в lua/ репозитория Flowseal, а не в zapret2
	Z2FS_LUAQ_OK=0; Z2FS_LUAW_OK=0
	if [ -d "$Z2FS_BASE/lua" ]; then
		[ -f "$Z2FS_SRC/lua/quic-upgrade.lua" ] &&
			tr -d '\r' < "$Z2FS_SRC/lua/quic-upgrade.lua" > "$Z2FS_BASE/lua/fs-quic-upgrade.lua" 2>/dev/null &&
			Z2FS_LUAQ_OK=1
		[ -f "$Z2FS_SRC/lua/wssize-compensate.lua" ] &&
			tr -d '\r' < "$Z2FS_SRC/lua/wssize-compensate.lua" > "$Z2FS_BASE/lua/fs-wssize-compensate.lua" 2>/dev/null &&
			Z2FS_LUAW_OK=1
	fi
	[ "$Z2FS_LUAQ_OK$Z2FS_LUAW_OK" = "00" ] ||
		_z2fs_ok "Lua-модули Flowseal: quic_upgrade=$Z2FS_LUAQ_OK wssize_compensate=$Z2FS_LUAW_OK"
}

# ---------------------------------------------------------------- конфиг
# Пакет zapret2 читает параметры nfqws2 не напрямую из uci, а из
# $Z2FS_RTCFG (/opt/zapret2/config), куда их кладёт штатный sync_config.sh.
# Поэтому пишем в uci (как это делает LuCI), а затем синхронизируем.
_z2fs_sync_rt() {
	if [ -f "$Z2FS_BASE/sync_config.sh" ]; then
		sh "$Z2FS_BASE/sync_config.sh" >/dev/null 2>&1
	elif [ -f "$Z2FS_BASE/renew-cfg.sh" ]; then
		sh "$Z2FS_BASE/renew-cfg.sh" sync >/dev/null 2>&1
	else
		return 1
	fi
	sh -n "$Z2FS_RTCFG" 2>/dev/null
}

_z2fs_write_conf() { # $1 — файл с параметрами (по одному в строке)
	opt="$1"
	command -v uci >/dev/null 2>&1 || { _z2fs_bad "нет uci — это не OpenWrt"; return 1; }
	mkdir -p "$Z2FS_WORK" "$Z2FS_STATE"

	[ -n "$(uci -q get "$Z2FS_SEC.NFQWS2_ENABLE")" ] ||
		uci set "$Z2FS_SEC=zapret2" 2>/dev/null

	cp -f "$Z2FS_RTCFG" "$Z2FS_RTCFG.zf-bak" 2>/dev/null ||
		{ _z2fs_bad "не удалось сохранить $Z2FS_RTCFG"; return 1; }
	uci -q get "$Z2FS_SEC.NFQWS2_OPT" > "$Z2FS_STATE/prev_opt" 2>/dev/null

	# многострочное значение — ровно так же, как это делает def-cfg.sh пакета
	{
		printf "set %s.NFQWS2_ENABLE='1'\n" "$Z2FS_SEC"
		printf "set %s.NFQWS2_PORTS_TCP='%s'\n" "$Z2FS_SEC" "$Z2FS_PORTS_TCP"
		printf "set %s.NFQWS2_PORTS_UDP='%s'\n" "$Z2FS_SEC" "$Z2FS_PORTS_UDP"
		printf "set %s.NFQWS2_OPT=\"\n" "$Z2FS_SEC"
		cat "$opt"
		printf "\"\n"
		printf "commit %s\n" "${Z2FS_SEC%%.*}"
	} > "$Z2FS_WORK/uci.batch"

	uci batch < "$Z2FS_WORK/uci.batch" >/dev/null 2>&1 ||
		{ _z2fs_bad "uci не принял параметры"; _z2fs_conf_restore; return 1; }

	_z2fs_sync_rt ||
		{ _z2fs_bad "sync_config.sh не собрал $Z2FS_RTCFG"; _z2fs_conf_restore; return 1; }

	first="$(grep -m1 -- '--filter' "$opt" 2>/dev/null)"
	if [ -n "$first" ] && ! grep -qF -- "$first" "$Z2FS_RTCFG" 2>/dev/null; then
		_z2fs_bad "параметры не попали в $Z2FS_RTCFG"; _z2fs_conf_restore; return 1
	fi
	_z2fs_ok "параметры записаны в uci ($Z2FS_SEC) и синхронизированы в $Z2FS_RTCFG"
}

# Возврат к предыдущему состоянию: и файл, и значение в uci
_z2fs_conf_restore() {
	[ -f "$Z2FS_RTCFG.zf-bak" ] && cp -f "$Z2FS_RTCFG.zf-bak" "$Z2FS_RTCFG" 2>/dev/null
	if [ -f "$Z2FS_STATE/prev_opt" ] && [ -s "$Z2FS_STATE/prev_opt" ]; then
		{ printf "set %s.NFQWS2_OPT=\"\n" "$Z2FS_SEC"
		  cat "$Z2FS_STATE/prev_opt"
		  printf "\"\ncommit %s\n" "${Z2FS_SEC%%.*}"
		} | uci batch >/dev/null 2>&1
	fi
}

_z2fs_restart() {
	[ -x "$Z2FS_INIT" ] || return 1
	"$Z2FS_INIT" enable >/dev/null 2>&1
	"$Z2FS_INIT" restart >/dev/null 2>&1
	i=0
	while [ "$i" -lt 10 ]; do
		_z2fs_running && return 0
		sleep 1; i=$((i + 1))
	done
	return 1
}

# ---------------------------------------------------------------- установка
_z2fs_install() {
	[ -f /etc/openwrt_release ] || { _z2fs_bad "это не OpenWrt"; return 1; }
	if [ -f /etc/init.d/zapret ]; then
		_z2fs_bad "установлен основной Zapret — Zapret2 с ним несовместим, сначала удалите Zapret"
		return 1
	fi
	arch="$(. /etc/os-release 2>/dev/null; printf '%s' "$OPENWRT_ARCH")"
	[ -n "$arch" ] || { _z2fs_bad "не удалось определить архитектуру (OPENWRT_ARCH)"; return 1; }
	if command -v apk >/dev/null 2>&1; then ext=apk; else ext=ipk; fi

	_z2fs_step "Скачиваем Zapret2 для $arch (.$ext)"
	mkdir -p "$Z2FS_WORK"
	[ "$ext" = apk ] && _z2fs_get "$Z2FS_REL_URL/zapret2-1andrevich.pub" /etc/apk/keys/zapret2-1andrevich.pub
	_z2fs_get "$Z2FS_REL_URL/zapret2_${arch}.${ext}" "$Z2FS_WORK/zapret2.$ext" ||
		{ _z2fs_bad "в релизах нет файла zapret2_${arch}.${ext}"; return 1; }
	_z2fs_ok "пакет: $(_z2fs_size_txt "$(_z2fs_fsize "$Z2FS_WORK/zapret2.$ext")")"
	rm -f "$Z2FS_WORK/luci.$ext"
	_z2fs_get "$Z2FS_REL_URL/luci-app-zapret2.$ext" "$Z2FS_WORK/luci.$ext" && _z2fs_ng "LuCI-модуль Zapret2 тоже скачан"

	_z2fs_step "Устанавливаем"
	_z2fs_pkg_install "$Z2FS_WORK/zapret2.$ext" ||
		{ _z2fs_bad "пакет не установился"; return 1; }
	[ -f "$Z2FS_WORK/luci.$ext" ] && _z2fs_pkg_install "$Z2FS_WORK/luci.$ext"
	[ -x "$Z2FS_INIT" ] || { _z2fs_bad "нет $Z2FS_INIT после установки"; return 1; }
	[ -f "$Z2FS_RTCFG" ] || { _z2fs_bad "нет $Z2FS_RTCFG после установки"; return 1; }
	[ -f "$Z2FS_UCICFG" ] || { _z2fs_bad "нет $Z2FS_UCICFG после установки"; return 1; }
	_z2fs_ok "Zapret2 установлен"
	return 0
}

_z2fs_remove() {
	_z2fs_step "Останавливаем Zapret2"
	"$Z2FS_INIT" stop >/dev/null 2>&1
	"$Z2FS_INIT" disable >/dev/null 2>&1
	_z2fs_step "Удаляем пакеты"
	_z2fs_pkg_remove zapret2 luci-app-zapret2
	_z2fs_step "Удаляем файлы"
	rm -rf "$Z2FS_BASE" "$Z2FS_UCICFG" "$Z2FS_RTCFG.zf-bak" "$Z2FS_STATE" "$Z2FS_WORK" 2>/dev/null
	/etc/init.d/firewall reload >/dev/null 2>&1
	_z2fs_ok "Zapret2 и Zapret2 Fs удалены"
}

# ---------------------------------------------------------------- применение
# $1 = 1 — не качать репозиторий заново (использовать уже скачанный)
_z2fs_apply() {
	_z2fs_state_load
	_z2fs_installed || { _z2fs_bad "Zapret2 не установлен — сначала установите его"; return 1; }

	if [ "$1" != 1 ] || ! _z2fs_src_ready; then
		_z2fs_repo_fetch || return 1
	fi

	if [ ! -f "$Z2FS_SRC/$Z2FS_STRAT.bat" ]; then
		_z2fs_bad "стратегия «$Z2FS_STRAT» в репозитории не найдена"
		_z2fs_ng "доступно: $(_z2fs_strat_list | tr '\n' ' ' | sed 's/ $//')"
		return 1
	fi

	_z2fs_sync_files || return 1
	_z2fs_blobmap
	_z2fs_write_awk

	# блобы для ACTIVE_* копируем из репозитория, если их нет на роутере
	for b in "$Z2FS_DISCORD" "$Z2FS_GAME"; do
		src="$(_z2fs_blob_where "$b")" || {
			_z2fs_bad "блоб $b не найден ни в репозитории, ни в $Z2FS_FAKE"; return 1; }
		[ -f "$Z2FS_FAKE/$b" ] || cp -f "$src" "$Z2FS_FAKE/$b"
	done

	_z2fs_step "Конвертируем «$Z2FS_STRAT» (ACTIVE_DISCORD=$Z2FS_DISCORD, ACTIVE_GAME=$Z2FS_GAME)"
	_z2fs_convert "$Z2FS_STRAT" "$Z2FS_DISCORD" "$Z2FS_GAME" \
		> "$Z2FS_WORK/opt.txt" 2> "$Z2FS_WORK/conv.log"
	sed 's/^/   /' "$Z2FS_WORK/conv.log"
	grep -q -- '--filter-' "$Z2FS_WORK/opt.txt" ||
		{ _z2fs_bad "конвертация не дала ни одного профиля"; return 1; }

	_z2fs_write_conf "$Z2FS_WORK/opt.txt" || return 1
	_z2fs_step "Перезапускаем Zapret2"
	if _z2fs_restart; then
		_z2fs_state_save
		printf '%s\n' "$Z2FS_STRAT" > "$Z2FS_STATE/applied" 2>/dev/null
		_z2fs_ok "стратегия «$Z2FS_STRAT» применена, nfqws2 работает"
		return 0
	fi
	_z2fs_ng "nfqws2 не поднялся — возвращаю прежний конфиг"
	_z2fs_conf_restore
	_z2fs_restart >/dev/null 2>&1
	_z2fs_bad "стратегия «$Z2FS_STRAT» на этом роутере не заработала"
	return 1
}

# ---------------------------------------------------------------- проверка
_z2fs_check() {
	_z2fs_state_load
	bad=0; total=0; failed=""; missing=""
	_z2fs_src_ensure || { _z2fs_bad "репозиторий недоступен"; return 1; }
	_z2fs_blobmap; _z2fs_write_awk

	_z2fs_step "Конвертация всех стратегий"
	while IFS= read -r s; do
		[ -n "$s" ] || continue
		total=$((total + 1))
		if ! _z2fs_convert "$s" "$Z2FS_DISCORD" "$Z2FS_GAME" > "$Z2FS_WORK/chk.txt" 2>/dev/null; then
			failed="$failed$s "; bad=$((bad + 1)); continue
		fi
		grep -q -- '--filter-' "$Z2FS_WORK/chk.txt" ||
			{ failed="$failed$s "; bad=$((bad + 1)); continue; }
	done <<Z2FS_LIST
$(_z2fs_strat_list)
Z2FS_LIST
	[ "$bad" = 0 ] && _z2fs_ok "все $total стратегий конвертируются" ||
		_z2fs_ng "с ошибками: $bad из $total ($failed)"

	_z2fs_step "Файлы блобов"
	for b in $(ls "$Z2FS_FAKE"/*.bin 2>/dev/null); do
		[ -s "$b" ] || missing="$missing$(basename "$b") "
	done
	for b in "$Z2FS_DISCORD" "$Z2FS_GAME"; do
		[ -s "$Z2FS_FAKE/$b" ] || missing="$missing$b "
	done
	[ -z "$missing" ] && _z2fs_ok "все блобы на месте ($(ls "$Z2FS_FAKE"/*.bin 2>/dev/null | wc -l | tr -d ' '))" ||
		_z2fs_ng "нет файлов: $missing"

	_z2fs_step "Состояние"
	_z2fs_say "   Zapret2: $( _z2fs_installed && echo установлен || echo нет ), $(_z2fs_running && echo работает || echo остановлен)"
	_z2fs_say "   стратегия: $Z2FS_STRAT · discord: $Z2FS_DISCORD · game: $Z2FS_GAME"
	[ "$bad" = 0 ] && [ -z "$missing" ]
}

# ---------------------------------------------------------------- JSON-API
_z2fs_json_ok() { printf '{"ok":true%s}\n' "$1"; }
_z2fs_json_err() { printf '{"ok":false,"error":"%s"}\n' "$(_z2fs_esc "$1")"; }

_z2fs_cmd_status() {
	_z2fs_state_load
	inst=false; run=false
	_z2fs_installed && inst=true
	_z2fs_running && run=true
	bl=0; st=0
	[ -d "$Z2FS_FAKE" ] && bl=$(ls "$Z2FS_FAKE"/*.bin 2>/dev/null | wc -l | tr -d ' ')
	[ -s "$Z2FS_STATE/strategies.txt" ] && st=$(wc -l < "$Z2FS_STATE/strategies.txt" | tr -d ' ')
	printf '{"ok":true,"installed":%s,"running":%s,"strategy":"%s","discord":"%s","game":"%s","blobs":%s,"strategies":%s,"version":"%s"}\n' \
		"$inst" "$run" "$(_z2fs_esc "$Z2FS_STRAT")" "$(_z2fs_esc "$Z2FS_DISCORD")" \
		"$(_z2fs_esc "$Z2FS_GAME")" "$bl" "$st" "$Z2FS_VER"
}

_z2fs_cmd_strategies() {
	_z2fs_state_load
	if [ "$1" = refresh ] || [ ! -s "$Z2FS_STATE/strategies.txt" ]; then
		if _z2fs_repo_fetch >/dev/null 2>&1; then
			_z2fs_strat_list | _z2fs_strat_cache_save
		elif [ ! -s "$Z2FS_STATE/strategies.txt" ]; then
			_z2fs_json_err "не удалось получить список стратегий с GitHub"
			return 1
		fi
	fi
	printf '{"ok":true,"strategy":"%s","items":[%s]}\n' "$(_z2fs_esc "$Z2FS_STRAT")" "$(
		_z2fs_strat_list | awk -v cur="$Z2FS_STRAT" '
			{
				l = $0
				gsub(/\\/, "\\\\", l); gsub(/"/, "\\\"", l)
				printf "%s{\"id\":\"%s\",\"label\":\"%s\",\"active\":%s}", \
					(NR > 1 ? "," : ""), l, l, ($0 == cur ? "true" : "false")
			}'
	)"
}

_z2fs_cmd_blobs() {
	_z2fs_state_load
	_z2fs_src_ensure >/dev/null 2>&1
	printf '{"ok":true,"discord":"%s","game":"%s","items":[%s]}\n' \
		"$(_z2fs_esc "$Z2FS_DISCORD")" "$(_z2fs_esc "$Z2FS_GAME")" "$(
		_z2fs_blob_list | awk -v d="$Z2FS_DISCORD" -v g="$Z2FS_GAME" -v fake="$Z2FS_FAKE" '
			{
				f = fake "/" $0
				cmd = "test -s \"" f "\" && wc -c < \"" f "\" | tr -d \" \""
				cmd | getline sz; close(cmd)
				if (sz == "") sz = 0
				printf "%s{\"name\":\"%s\",\"have\":%s,\"size\":%s,\"discord\":%s,\"game\":%s}", \
					(NR > 1 ? "," : ""), $0, (sz > 0 ? "true" : "false"), (sz + 0), \
					($0 == d ? "true" : "false"), ($0 == g ? "true" : "false")
			}'
	)"
}

_z2fs_cmd_preview() {
	_z2fs_state_load
	name="${1:-$Z2FS_STRAT}"
	_z2fs_src_ensure || { _z2fs_json_err "репозиторий недоступен"; return 1; }
	[ -f "$Z2FS_SRC/$name.bat" ] || { _z2fs_json_err "стратегия «$name» не найдена"; return 1; }
	_z2fs_blobmap; _z2fs_write_awk
	_z2fs_convert "$name" "$Z2FS_DISCORD" "$Z2FS_GAME" > "$Z2FS_WORK/prev.txt" 2>/dev/null
	printf '{"ok":true,"strategy":"%s","text":"%s"}\n' "$(_z2fs_esc "$name")" \
		"$(_z2fs_esc_ml "$(cat "$Z2FS_WORK/prev.txt")")"
}

_z2fs_cmd_set_strategy() {
	_z2fs_state_load
	[ -n "$1" ] || { _z2fs_json_err "не указана стратегия"; return 1; }
	_z2fs_src_ensure >/dev/null 2>&1
	if _z2fs_src_ready; then
		[ -f "$Z2FS_SRC/$1.bat" ] || { _z2fs_json_err "стратегия «$1» не найдена в репозитории"; return 1; }
	fi
	Z2FS_STRAT="$1"; _z2fs_state_save
	if [ "$2" = apply ]; then
		_z2fs_apply 1 > "$Z2FS_WORK/set.log" 2>&1 || {
			printf '{"ok":false,"error":"%s"}\n' "$(_z2fs_esc_ml "$(tail -n 3 "$Z2FS_WORK/set.log")")"
			return 1
		}
		printf '{"ok":true,"strategy":"%s","applied":true,"running":%s}\n' \
			"$(_z2fs_esc "$1")" "$(_z2fs_running && echo true || echo false)"
		return 0
	fi
	printf '{"ok":true,"strategy":"%s","applied":false}\n' "$(_z2fs_esc "$1")"
}

_z2fs_cmd_set_blob() {
	_z2fs_state_load
	kind="$1"; name="$2"
	case "$kind" in discord|game) ;; *) _z2fs_json_err "тип блоба: discord или game"; return 1 ;; esac
	[ -n "$name" ] || { _z2fs_json_err "не указан блоб"; return 1; }
	case "$name" in */*|*..*) _z2fs_json_err "недопустимое имя блоба"; return 1 ;; esac
	_z2fs_src_ensure >/dev/null 2>&1
	src="$(_z2fs_blob_where "$name")" || { _z2fs_json_err "блоб $name не найден"; return 1; }
	[ -f "$Z2FS_FAKE/$name" ] || { mkdir -p "$Z2FS_FAKE"; cp -f "$src" "$Z2FS_FAKE/$name"; }
	if [ "$kind" = discord ]; then Z2FS_DISCORD="$name"; else Z2FS_GAME="$name"; fi
	_z2fs_state_save
	if [ "$3" = apply ]; then
		_z2fs_apply 1 > "$Z2FS_WORK/set.log" 2>&1 || {
			printf '{"ok":false,"error":"%s"}\n' "$(_z2fs_esc_ml "$(tail -n 3 "$Z2FS_WORK/set.log")")"
			return 1
		}
		printf '{"ok":true,"kind":"%s","blob":"%s","applied":true,"running":%s}\n' \
			"$kind" "$(_z2fs_esc "$name")" "$(_z2fs_running && echo true || echo false)"
		return 0
	fi
	printf '{"ok":true,"kind":"%s","blob":"%s","applied":false}\n' "$kind" "$(_z2fs_esc "$name")"
}

# ---------------------------------------------------------------- меню
_z2fs_pick() { # $1 — список строками → выбранная строка, диалог на stderr
	printf '%s\n' "$1" | awk '{ printf "  %2d) %s\n", NR, $0 }' >&2
	printf "Номер (Enter — отмена): " >&2
	read -r c
	case "$c" in ''|*[!0-9]*) return 1 ;; esac
	p="$(printf '%s\n' "$1" | sed -n "${c}p")"
	[ -n "$p" ] || return 1
	printf '%s' "$p"
}

_z2fs_ask_apply() {
	printf "Применить сейчас? [Y/n]: "; read -r a
	case "$a" in n|N) return 1 ;; *) return 0 ;; esac
}

_z2fs_menu() {
	while true; do
		_z2fs_state_load
		_z2fs_say ""
		_z2fs_say "${MAGENTA}${BOLD}═══ Zapret2 Fs v$Z2FS_VER ═══${NC}"
		_z2fs_say "Zapret2:        $(_z2fs_installed && echo "${GREEN}установлен${NC}" || echo "не установлен"), $(_z2fs_running && echo "${GREEN}работает${NC}" || echo "остановлен")"
		_z2fs_say "Стратегия:      ${CYAN}$Z2FS_STRAT${NC}  ${YELLOW}(Flowseal general*)${NC}"
		_z2fs_say "ACTIVE_DISCORD: ${CYAN}$Z2FS_DISCORD${NC}"
		_z2fs_say "ACTIVE_GAME:    ${CYAN}$Z2FS_GAME${NC}"
		[ -f "$Z2FS_STATE/applied" ] && _z2fs_say "Применена:      $(_z2fs_esc "$(cat "$Z2FS_STATE/applied")")"
		_z2fs_say ""
		_z2fs_say " 1. Установить Zapret2 и применить стратегию"
		_z2fs_say " 2. Выбрать стратегию (список из репозитория)"
		_z2fs_say " 3. Блоб для ACTIVE_DISCORD"
		_z2fs_say " 4. Блоб для ACTIVE_GAME"
		_z2fs_say " 5. Применить (свежая копия репозитория)"
		_z2fs_say " 6. Показать параметры стратегии"
		_z2fs_say " 7. Перезапустить Zapret2"
		_z2fs_say " 8. Проверка (все стратегии и блобы)"
		_z2fs_say " 9. Удалить Zapret2 и Zapret2 Fs"
		_z2fs_say " 0. Выход"
		printf "Выбор: "
		read -r ch
		case "$ch" in
			1) _z2fs_install && _z2fs_apply ;;
			2)
				_z2fs_step "Получаем список стратегий"
				if _z2fs_repo_fetch >/dev/null 2>&1; then
					_z2fs_strat_list | _z2fs_strat_cache_save
					_z2fs_ok "стратегий: $(wc -l < "$Z2FS_STATE/strategies.txt" | tr -d ' ')"
				else
					_z2fs_ng "GitHub недоступен — показываю сохранённый список"
				fi
				pick="$(_z2fs_pick "$(_z2fs_strat_list)")" || { _z2fs_ng "не выбрано"; continue; }
				Z2FS_STRAT="$pick"; _z2fs_state_save
				_z2fs_ok "выбрано: $pick"
				_z2fs_ask_apply && _z2fs_apply
				;;
			3|4)
				_z2fs_src_ensure >/dev/null 2>&1
				pick="$(_z2fs_pick "$(_z2fs_blob_list)")" || { _z2fs_ng "не выбрано"; continue; }
				if [ "$ch" = 3 ]; then Z2FS_DISCORD="$pick"; else Z2FS_GAME="$pick"; fi
				_z2fs_state_save
				_z2fs_ok "блоб выбран: $pick"
				_z2fs_ask_apply && _z2fs_apply 1
				;;
			5) _z2fs_apply ;;
			6)
				_z2fs_src_ensure >/dev/null 2>&1 &&
					{ _z2fs_blobmap; _z2fs_write_awk
					  _z2fs_step "Параметры «$Z2FS_STRAT»"
					  _z2fs_convert "$Z2FS_STRAT" "$Z2FS_DISCORD" "$Z2FS_GAME" 2>/dev/null | sed 's/^/   /'; }
				;;
			7) _z2fs_step "Перезапуск"; _z2fs_restart && _z2fs_ok "Zapret2 перезапущен" || _z2fs_ng "не запустился" ;;
			8) _z2fs_check ;;
			9)
				printf "Удалить Zapret2 и Zapret2 Fs? [y/N]: "; read -r a
				case "$a" in y|Y) _z2fs_remove ;; *) _z2fs_ng "отменено" ;; esac
				;;
			0|q|Q) return 0 ;;
			*) _z2fs_ng "нет такого пункта" ;;
		esac
	done
}

# ---------------------------------------------------------------- диспетчер
# Команда для панели (JSON). Аргументы: <команда> [аргумент] [apply]
zapret2fs_action() {
	_z2fs_plain    # в JSON цветовые коды не нужны
	case "$1" in
		status)       _z2fs_cmd_status ;;
		strategies)   _z2fs_cmd_strategies "$2" ;;
		blobs)        _z2fs_cmd_blobs ;;
		preview)      _z2fs_cmd_preview "$2" ;;
		set_strategy) _z2fs_cmd_set_strategy "$2" "$3" ;;
		set_blob)     _z2fs_cmd_set_blob "$2" "$3" "$4" ;;
		install)
			_z2fs_install > "$Z2FS_WORK/inst.log" 2>&1 || {
				printf '{"ok":false,"error":"%s"}\n' "$(_z2fs_esc_ml "$(tail -n 3 "$Z2FS_WORK/inst.log")")"
				return 1
			}
			_z2fs_apply > "$Z2FS_WORK/inst.log" 2>&1 || {
				printf '{"ok":false,"error":"%s"}\n' "$(_z2fs_esc_ml "$(tail -n 3 "$Z2FS_WORK/inst.log")")"
				return 1
			}
			printf '{"ok":true,"installed":true,"running":%s,"strategy":"%s"}\n' \
				"$(_z2fs_running && echo true || echo false)" "$(_z2fs_esc "$Z2FS_STRAT")"
			;;
		apply)
			_z2fs_apply > "$Z2FS_WORK/app.log" 2>&1 || {
				printf '{"ok":false,"error":"%s"}\n' "$(_z2fs_esc_ml "$(tail -n 3 "$Z2FS_WORK/app.log")")"
				return 1
			}
			printf '{"ok":true,"running":%s,"strategy":"%s"}\n' \
				"$(_z2fs_running && echo true || echo false)" "$(_z2fs_esc "$Z2FS_STRAT")"
			;;
		restart)
			_z2fs_restart && printf '{"ok":true,"running":true}\n' ||
				printf '{"ok":false,"error":"nfqws2 не запустился"}\n'
			;;
		remove)
			_z2fs_remove > "$Z2FS_WORK/rm.log" 2>&1 && printf '{"ok":true}\n' ||
				printf '{"ok":false,"error":"%s"}\n' "$(_z2fs_esc_ml "$(tail -n 3 "$Z2FS_WORK/rm.log")")"
			;;
		check)
			if _z2fs_check > "$Z2FS_WORK/chk.log" 2>&1; then r=true; else r=false; fi
			printf '{"ok":true,"clean":%s,"report":"%s"}\n' "$r" "$(_z2fs_esc_ml "$(cat "$Z2FS_WORK/chk.log")")"
			;;
		*) printf '{"ok":false,"error":"неизвестная команда: %s"}\n' "$(_z2fs_esc "$1")" ; return 1 ;;
	esac
}

_z2fs_main() {
	if [ -z "$Z2FS_ALLOW_NONROOT" ] && [ "$(id -u 2>/dev/null)" != 0 ]; then
		_z2fs_bad "запустите от root"; exit 1
	fi
	mkdir -p "$Z2FS_WORK" 2>/dev/null
	case "$1" in
		''|menu) _z2fs_menu ;;
		status|strategies|blobs|preview|set_strategy|set_blob|install|apply|restart|remove|check)
			zapret2fs_action "$@" ;;
		*) _z2fs_say "Использование: $0 [menu|status|strategies|blobs|preview|set_strategy|set_blob|install|apply|restart|remove|check]" ;;
	esac
}

# при подключении как модуль (Z2FS_LIB_ONLY=1) главный блок не запускается
[ -n "$Z2FS_LIB_ONLY" ] || { _z2fs_main "$@"; }
