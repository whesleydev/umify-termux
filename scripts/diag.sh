#!/data/data/com.termux/files/usr/bin/bash
# diag — por que o aparelho reiniciou. roda no termux (sem proot)
set -uo pipefail
C0=$'\033[0m'; B=$'\033[1m'; D=$'\033[2;37m'
CY=$'\033[38;5;45m'; GR=$'\033[38;5;42m'; YE=$'\033[38;5;214m'; RD=$'\033[38;5;203m'

t() { printf '\n%s%s%s\n' "$CY$B" "$*" "$C0"; }
l() { printf '  %-22s %s\n' "$1" "$2"; }

t "aparelho"
l "modelo" "$(getprop ro.product.model 2>/dev/null) $(getprop ro.product.device 2>/dev/null)"
l "android" "$(getprop ro.build.version.release 2>/dev/null) (sdk $(getprop ro.build.version.sdk 2>/dev/null))"
l "kernel" "$(uname -r)"
l "uptime" "$(uptime -p 2>/dev/null || cat /proc/uptime)"
l "boot reason" "$(getprop ro.boot.bootreason 2>/dev/null || echo desconhecido)"

t "memoria"
free -m 2>/dev/null | sed 's/^/  /' || l "meminfo" "$(grep -E 'MemTotal|MemAvailable' /proc/meminfo | tr '\n' ' ')"
l "low memory killer" "$(getprop ro.lmk.critical_upgrade 2>/dev/null || echo -)"

t "temperatura agora"
MAXT=0
for z in /sys/class/thermal/thermal_zone*/temp; do
    [ -r "$z" ] || continue
    v=$(cat "$z" 2>/dev/null) || continue
    case "$v" in ''|*[!0-9-]*) continue;; esac
    [ "$v" -gt 1000 ] && v=$((v/1000))
    [ "$v" -gt "$MAXT" ] && MAXT=$v
done
l "zona mais quente" "${MAXT}°C"
for b in /sys/class/power_supply/battery/temp; do
    [ -r "$b" ] && l "bateria" "$(( $(cat "$b") / 10 ))°C"
done
l "carregando" "$(cat /sys/class/power_supply/battery/status 2>/dev/null || echo -)"

t "disco"
df -h /data 2>/dev/null | tail -1 | sed 's/^/  /' || df -h "$HOME" | tail -1 | sed 's/^/  /'

t "o que o kernel falou antes de morrer"
ACHOU=0
for f in /sys/fs/pstore/console-ramoops-0 /sys/fs/pstore/console-ramoops /proc/last_kmsg; do
    if [ -r "$f" ]; then
        ACHOU=1
        printf '  %sfonte: %s%s\n' "$D" "$f" "$C0"
        grep -iE 'panic|oops|watchdog|thermal|shutdown|oom-kill|killed process|undervolt|brownout|ufs|mmc.*error|EXT4-fs error' "$f" 2>/dev/null | tail -12 | sed 's/^/    /'
    fi
done
[ "$ACHOU" = 0 ] && printf '  %ssem acesso ao log do kernel (precisa de root). tente: sudo cat /proc/last_kmsg%s\n' "$D" "$C0"

t "crash log do android"
logcat -b crash -d 2>/dev/null | tail -15 | sed 's/^/  /' || printf '  %ssem acesso ao logcat%s\n' "$D" "$C0"

t "termux: mortes recentes"
logcat -d 2>/dev/null | grep -iE 'lowmemorykiller|lmkd.*kill|com.termux.*(died|kill)' | tail -8 | sed 's/^/  /' || true

t "veredito"
if [ "$MAXT" -ge 60 ]; then
    printf '  %squente agora: %s°C. acima de 60 o aparelho desliga sozinho.%s\n' "$RD" "$MAXT" "$C0"
elif [ "$MAXT" -ge 50 ]; then
    printf '  %smorno agora: %s°C. durante instalação pesada sobe rápido.%s\n' "$YE" "$MAXT" "$C0"
else
    printf '  %stemperatura normal agora: %s°C%s\n' "$GR" "$MAXT" "$C0"
fi
printf '  %sas três causas que reiniciam aparelho em instalação pesada:%s\n' "$D" "$C0"
printf '    1. térmica — bateria passa de ~45°C, o sistema desliga\n'
printf '    2. bateria velha — a tensão cai sob carga e o aparelho reinicia\n'
printf '    3. memória — o lmk mata processo; reboot só se derrubar o system_server\n'
printf '\n'
