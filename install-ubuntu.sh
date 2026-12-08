#!/usr/bin/env bash
# install-ubuntu.sh · roda DENTRO do ubuntu (proot) como root.
#   proot-distro login ubuntu
#   bash install-ubuntu.sh
# instala tudo, configura tor/warp e deixa o comando turkia.
set -uo pipefail

VER="1.3.1"
BUILD="20261126-b"
PASSO=0; TOTAL=10; FEITOS=0; FALHAS=0
PESOS=(6 24 12 7 14 4 12 2 2 17)
INICIO_TUDO=$SECONDS
TMPD="${TMPDIR:-/tmp}/turkia-inst.$$"
mkdir -p "$TMPD"

if [ -t 1 ] || [ -n "${TURKIA_FORCE_UI:-}" ]; then
    UI=1
    C0=$'\033[0m'; B=$'\033[1m'; D=$'\033[2;37m'
    CY=$'\033[38;5;45m'; GR=$'\033[38;5;42m'; YE=$'\033[38;5;214m'; RD=$'\033[38;5;203m'; WH=$'\033[97m'
    CLR=$'\033[2K'
else
    UI=0; C0=""; B=""; D=""; CY=""; GR=""; YE=""; RD=""; WH=""; CLR=""
fi

# roda o instalador inteiro com prioridade baixa: menos pico de calor
if [ -z "${TURKIA_NICED:-}" ] && [ -f "${BASH_SOURCE[0]:-}" ] && command -v ionice >/dev/null 2>&1; then
    TURKIA_NICED=1 exec nice -n 10 ionice -c 3 bash "${BASH_SOURCE[0]}" "$@"
fi

tem()    { command -v "$1" >/dev/null 2>&1; }
versao() { "$1" --version 2>&1 | head -1 | cut -c1-56; }
mmss()   { printf '%02d:%02d' $(( $1 / 60 )) $(( $1 % 60 )); }

barra() { # $1 = 0..100
    local p=$1 cheio vazio b=""
    [ "$p" -lt 0 ] && p=0
    [ "$p" -gt 100 ] && p=100
    cheio=$(( p * 30 / 100 )); vazio=$(( 30 - cheio ))
    while [ "$cheio" -gt 0 ]; do b="${b}█"; cheio=$((cheio-1)); done
    while [ "$vazio" -gt 0 ]; do b="${b}░"; vazio=$((vazio-1)); done
    printf '%s' "$b"
}

limpa() { tr '\r' '\n' < "$1" 2>/dev/null | sed -e 's/\x1b\[[0-9;]*[A-Za-z]//g' -e 's/^[[:space:]]*//' -e '/^$/d'; }
ultima() { limpa "$1" | tail -n 1 | cut -c1-72; }
conta()  { local n; n=$(limpa "$1" | grep -Ec "$2" 2>/dev/null || true); printf '%s' "${n:-0}"; }

# progresso real por tipo de etapa
pct() {
    local tipo="$1" logf="$2"
    case "$tipo" in
        apt)
            local tot=${APT_TOTAL:-0} feitos
            feitos=$(conta "$logf" '^(Setting up|Unpacking|Desempacotando|Configurando) ')
            if [ "$tot" -gt 0 ]; then
                local v=$(( feitos * 100 / (tot * 2) ))
                [ "$v" -gt 99 ] && v=99
                printf '%s' "$v"
            else
                printf '0'
            fi ;;
        file:*)
            local arq="${tipo#file:}" tot=${ARQ_TOTAL:-0} atual=0
            [ -f "$arq" ] && atual=$(stat -c%s "$arq" 2>/dev/null || echo 0)
            if [ "$tot" -gt 0 ] 2>/dev/null; then
                printf '%s' $(( atual * 100 / tot ))
            else
                printf '0'
            fi ;;
        count:*)
            local re="${tipo#count:}"; re="${re%:*}"
            local tot="${tipo##*:}" n
            n=$(conta "$logf" "$re")
            if [ "$tot" -gt 0 ] 2>/dev/null; then printf '%s' $(( n * 100 / tot )); else printf '0'; fi ;;
        curl)
            # ultima linha do curl --progress-bar: "####  45.2%"
            local pc
            pc=$(limpa "$logf" | grep -oE '[0-9]+(\.[0-9]+)?%' | tail -1 | tr -d '%')
            [ -z "${pc:-}" ] && pc=0
            printf '%s' "${pc%.*}" ;;
        warp)
            # duas fases: wgcf (0-50) e wireproxy (50-100)
            local txt pc fase=0
            txt=$(limpa "$logf")
            if printf '%s\n' "$txt" | grep -q 'FASE:wireproxy'; then
                fase=1
                txt=$(printf '%s\n' "$txt" | sed -n '/FASE:wireproxy/,$p')
            fi
            pc=$(printf '%s\n' "$txt" | grep -oE '[0-9]+(\.[0-9]+)?%' | tail -1 | tr -d '%')
            [ -z "${pc:-}" ] && pc=0
            pc=${pc%.*}
            if [ "$fase" = 1 ]; then printf '%s' $(( 50 + pc / 2 )); else printf '%s' $(( pc / 2 )); fi ;;
        *) printf '%s' "-1" ;;
    esac
}

desenhar() { # $1 nome  $2 pct etapa (-1 = sem medida)  $3 inicio  $4 log  $5 peso
    local nome="$1" p="$2" ini="$3" logf="$4" peso="$5"
    local global detalhe tempo
    if [ "$p" -lt 0 ]; then
        global=$FEITOS
        detalhe="${SPIN:$((SPIN_IDX % 4)):1} trabalhando"
    else
        global=$(( FEITOS + peso * p / 100 ))
        [ "$global" -gt 100 ] && global=100
        detalhe="${p}% desta etapa"
    fi
    SPIN_IDX=$((SPIN_IDX+1))
    tempo=$(mmss $(( SECONDS - ini )))
    local linha1 linha2
    linha1=$(printf '%s  %s%s%s  %s%3d%%%s  %s%d/%d %s%s  %s%s%s' \
        "$CY" "$(barra "$global")" "$C0" "" "$WH$B" "$global" "$C0" "$D" "$PASSO" "$TOTAL" "$nome" "$C0" "$D" "$tempo" "$C0")
    linha2=$(printf '  %s%s%s · %s' "$D" "$detalhe" "$C0" "$(ultima "$logf")")
    printf '\r%s%s\n%s%s\033[1A' "$CLR" "$linha1" "$CLR" "$linha2"
}

desenhar_fim() { # $1 nome $2 rc $3 dur $4 peso $5 log
    local nome="$1" rc="$2" dur="$3" peso="$4" logf="$5"
    FEITOS=$(( FEITOS + peso ))
    local b pctt detalhe cor
    b="$(barra "$FEITOS")"
    pctt=$(printf '%3d%%' "$FEITOS")
    cor="$CY"
    if [ "$rc" -eq 0 ]; then
        detalhe="${GR}✓${C0} $(ultima "$logf")"
    else
        cor="$RD"
        detalhe="${RD}✗ $(ultima "$logf")${C0}"
    fi
    printf '\r%s  %s%s%s  %s%s%s  %s%d/%d %s%s  %s%s%s\n' \
        "$CLR" "$cor" "$b" "$C0" "$WH$B" "$pctt" "$C0" "$D" "$PASSO" "$TOTAL" "$nome" "$C0" "$D" "$(mmss "$dur")" "$C0"
    printf '%s  %s\n' "$CLR" "$detalhe"
}


temp_max() {
    local max=0 z v
    for z in /sys/class/thermal/thermal_zone*/temp; do
        [ -r "$z" ] || continue
        v=$(cat "$z" 2>/dev/null) || continue
        case "$v" in ''|*[!0-9-]*) continue;; esac
        [ "$v" -gt 1000 ] && v=$((v/1000))
        [ "$v" -gt "$max" ] && max=$v
    done
    printf '%s' "$max"
}

# pausa se o aparelho esquentar demais — reboot no meio da instalacao e' termico
guarda() {
    local lim="${TURKIA_TEMP_MAX:-62}" t espera=0
    t=$(temp_max)
    [ -z "${t:-}" ] && return 0
    while [ "$t" -ge "$lim" ]; do
        espera=$((espera+10))
        printf '\r%s  %squente: %s°C · esperando esfriar (%ss) · limite %s°C%s' "$CLR" "$YE" "$t" "$espera" "$lim" "$C0"
        sleep 10
        t=$(temp_max)
        [ -z "${t:-}" ] && return 0
    done
    [ "$espera" -gt 0 ] && printf '\r%s  %sesfriou: %s°C · seguindo%s\n' "$CLR" "$GR" "$t" "$C0"
    return 0
}

SPIN='|/-\\'; SPIN_IDX=0

etapa() { # $1 nome  $2 tipo-progresso  $3 peso  $4.. comando
    local nome="$1" tipo="$2" peso="$3"; shift 3
    PASSO=$((PASSO+1))
    local logf="$TMPD/$PASSO.log"; : > "$logf"
    local ini=$SECONDS
    if [ "$UI" != 1 ]; then
        printf '\n[%d/%d] %s\n' "$PASSO" "$TOTAL" "$nome"
    else
        printf '\n'
    fi
    guarda
    "$@" >> "$logf" 2>&1 &
    local pid=$! p
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$UI" = 1 ]; then
            p=$(pct "$tipo" "$logf")
            desenhar "$nome" "$p" "$ini" "$logf" "$peso"
        fi
        sleep 0.25
    done
    wait "$pid"; local rc=$?
    local dur=$(( SECONDS - ini ))
    if [ "$UI" = 1 ]; then
        desenhar_fim "$nome" "$rc" "$dur" "$peso" "$logf"
    else
        printf '  %s (%ss)\n' "$([ $rc -eq 0 ] && echo ok || echo FALHOU)" "$dur"
    fi
    [ "$rc" -ne 0 ] && FALHAS=$((FALHAS+1))
    return $rc
}

apt_total() { # quantos pacotes serao tocados, para o progresso ser real
    local n
    n=$(apt-get -s install -y --no-install-recommends "$@" 2>/dev/null \
        | grep -E '^[0-9]+ upgraded' | head -1 \
        | awk -F', ' '{gsub(/[^0-9]/,"",$1); gsub(/[^0-9]/,"",$2); print $1+$2}')
    printf '%s' "${n:-0}"
}

tamanho_remoto() {
    curl -fsSI -m 15 "$1" 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="content-length:"{print $2}' | tail -1
}

# ---------------------------------------------------------------- passos
PKGS="curl wget ca-certificates git gnupg unzip zip tar xz-utils zstd
less nano vim tmux zsh fzf ripgrep fd-find jq bc procps net-tools dnsutils iproute2
python3 python3-pip python3-venv build-essential pkg-config
tor privoxy socat file tree iputils-ping"

step_base() {
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    # shellcheck disable=SC2086
    apt-get install -y -qq --no-install-recommends $PKGS
}
step_node() {
    export DEBIAN_FRONTEND=noninteractive
    if command -v node >/dev/null 2>&1 && [ "$(node -v | cut -c2-3)" -ge 20 ] 2>/dev/null; then
        echo "node $(node -v) ja presente"
        return 0
    fi
    if curl -fsSL https://deb.nodesource.com/setup_22.x 2>/dev/null | bash - >/dev/null 2>&1 \
       && apt-get install -y -qq nodejs >/dev/null 2>&1; then
        echo "node $(node -v) via nodesource"
        return 0
    fi
    local a v
    a=$(uname -m); case "$a" in aarch64|arm64) a=arm64;; x86_64) a=x64;; esac
    v=$(curl -fsSL https://nodejs.org/dist/index.json | jq -r '[.[]|select(.lts!=false)][0].version')
    curl -fL --progress-bar -o /tmp/node.tar.xz "https://nodejs.org/dist/$v/node-$v-linux-$a.tar.xz"
    tar xJf /tmp/node.tar.xz -C /usr/local --strip-components=1
    rm -f /tmp/node.tar.xz
    echo "node $(node -v) via tarball oficial"
}
step_pnpm() {
    npm install -g pnpm 2>&1 | tail -1
    echo "pnpm $(pnpm -v)"
    npm install -g @google/gemini-cli 2>&1 | tail -1 || echo "gemini opcional falhou"
    command -v gemini >/dev/null 2>&1 && echo "gemini $(gemini --version 2>/dev/null | head -1)"
    return 0
}
step_opencode() {
    if command -v opencode >/dev/null 2>&1; then echo "opencode ja presente"; return 0; fi
    curl -fsSL -o /tmp/oc.sh https://opencode.ai/v2/install
    bash /tmp/oc.sh 2>&1 | tail -3
    rm -f /tmp/oc.sh
    export PATH="$HOME/.opencode/bin:/usr/local/bin:$PATH"
    grep -q '.opencode/bin' "$HOME/.bashrc" 2>/dev/null || echo 'export PATH="$HOME/.opencode/bin:$PATH"' >> "$HOME/.bashrc"
    command -v opencode >/dev/null 2>&1 || { echo "opencode nao entrou no PATH"; return 1; }
    echo "opencode $(opencode --version 2>/dev/null | head -1)"
}
step_tor() {
    mkdir -p /var/lib/tor /var/log/tor /var/log/privoxy
    cat > /etc/tor/torrc <<'TORRC'
SocksPort 127.0.0.1:9050
ControlPort 127.0.0.1:9051
CookieAuthentication 1
CookieAuthFile /var/lib/tor/control_auth_cookie
CookieAuthFileGroupReadable 1
DataDirectory /var/lib/tor
Log notice file /var/log/tor/notices.log
TORRC
    cat > /etc/privoxy/config <<'PRIV'
listen-address 127.0.0.1:8118
forward-socks5t / 127.0.0.1:9050 .
confdir /etc/privoxy
logdir /var/log/privoxy
PRIV
    echo "torrc e privoxy escritos · 9050 socks · 9051 controle · 8118 http"
}
step_warp() {
    local a v
    a=$(uname -m); case "$a" in aarch64|arm64) a=arm64;; x86_64) a=amd64;; esac
    mkdir -p /opt/warp
    if [ ! -x /opt/warp/wgcf ]; then
        v=$(curl -fsSL https://api.github.com/repos/ViRb3/wgcf/releases/latest | jq -r .tag_name | tr -d v)
        curl -fL --progress-bar -o /opt/warp/wgcf "https://github.com/ViRb3/wgcf/releases/download/v$v/wgcf_${v}_linux_${a}"
        chmod +x /opt/warp/wgcf
        echo "wgcf $v"
    else
        echo "wgcf ja presente"
    fi
    echo "FASE:wireproxy"
    if [ ! -x /opt/warp/wireproxy ]; then
        v=$(curl -fsSL https://api.github.com/repos/windtf/wireproxy/releases/latest | jq -r .tag_name | tr -d v)
        curl -fL --progress-bar -o /tmp/wp.tgz "https://github.com/windtf/wireproxy/releases/download/v$v/wireproxy_linux_${a}.tar.gz"
        tar xzf /tmp/wp.tgz -C /opt/warp 2>/dev/null; rm -f /tmp/wp.tgz
        chmod +x /opt/warp/wireproxy
        echo "wireproxy $v"
    else
        echo "wireproxy ja presente"
    fi
    ln -sf /opt/warp/wgcf /usr/local/bin/wgcf
    ln -sf /opt/warp/wireproxy /usr/local/bin/wireproxy
    echo "links em /usr/local/bin"
}
step_preset() {
    mkdir -p "$HOME/.config/opencode/agent"
    if curl -fsSL -o "$HOME/.config/opencode/agent/Jailbreak.md" \
        https://raw.githubusercontent.com/whesleydev/umify-termux/main/vendor/agent-Jailbreak.md 2>/dev/null \
        && [ -s "$HOME/.config/opencode/agent/Jailbreak.md" ]; then
        echo "Jailbreak.md instalado ($(wc -l < "$HOME/.config/opencode/agent/Jailbreak.md") linhas)"
    else
        echo "preset nao baixou — segue sem ele"
    fi
    return 0
}
TURKIA_B64="IyEvdXNyL2Jpbi9lbnYgYmFzaAojIHR1cmtpYSDCtyBpbnRlcmZhY2UgZG8gYWdlbnRlOiBvcGVuY29kZSArIHNhw61kYSB0b3Ivd2FycC9wcm94eSwgY29tIGdpcm8gZSByZXRvbWFkYQpzZXQgLXVvIHBpcGVmYWlsCgpWRVI9IjEuMC4wIgpTVEFURT0iJHtUVVJLSUFfU1RBVEU6LSRIT01FLy5jb25maWcvdHVya2lhfSIKQ09ORj0iJFNUQVRFL2NvbmZpZy5lbnYiCkxPRz0iJFNUQVRFL3R1cmtpYS5sb2ciClBJREY9IiRTVEFURS9waWRzIgpSVU5MT0c9IiRTVEFURS9ydW4ubG9nIgpta2RpciAtcCAiJFNUQVRFIgoKRUdSRVNTPSJ0b3IiOyBQUk9YWV9VUkw9IiI7IFNPQ0tTX1BPUlQ9NDAwMDA7IEhUVFBfUE9SVD00MDAwMTsgV0VCX1BPUlQ9NDA5NgojIHNoZWxsY2hlY2sgZGlzYWJsZT1TQzEwOTAKWyAtZiAiJENPTkYiIF0gJiYgLiAiJENPTkYiCgpDMD0kJ1wwMzNbMG0nOyBCPSQnXDAzM1sxbSc7IEQ9JCdcMDMzWzI7MzdtJwpDWT0kJ1wwMzNbMzg7NTs0NW0nOyBHUj0kJ1wwMzNbMzg7NTs0Mm0nOyBZRT0kJ1wwMzNbMzg7NTsyMTRtJzsgUkQ9JCdcMDMzWzM4OzU7MjAzbSc7IFdIPSQnXDAzM1s5N20nCgpsb2coKSB7IHByaW50ZiAnJXMgJXNcbicgIiQoZGF0ZSAnKyVGICVUJykiICIkKiIgPj4gIiRMT0ciOyB9CnNhbHZhcigpIHsgcHJpbnRmICdFR1JFU1M9JXNcblBST1hZX1VSTD0lc1xuJyAiJEVHUkVTUyIgIiRQUk9YWV9VUkwiID4gIiRDT05GIjsgfQp0ZW0oKSB7IGNvbW1hbmQgLXYgIiQxIiA+L2Rldi9udWxsIDI+JjE7IH0KcG9ydGEoKSB7IChleGVjIDM8Pi9kZXYvdGNwLzEyNy4wLjAuMS8iJDEiKSAyPi9kZXYvbnVsbCAmJiB7IGV4ZWMgMzwmLSAzPiYtOyByZXR1cm4gMDsgfTsgcmV0dXJuIDE7IH0Kdml2bygpIHsgcGdyZXAgLWYgIiQxIiA+L2Rldi9udWxsIDI+JjE7IH0KCmlwX2F0dWFsKCkgewogICAgbG9jYWwgaXA9IiIKICAgIGlmIFsgIiRFR1JFU1MiID0gdG9yIF0gfHwgWyAiJEVHUkVTUyIgPSB3YXJwIF07IHRoZW4KICAgICAgICBpcD0kKGN1cmwgLWZzUyAtbSAxMCAtLXNvY2tzNS1ob3N0bmFtZSAiMTI3LjAuMC4xOiRTT0NLU19QT1JUIiBodHRwczovL2FwaS5pcGlmeS5vcmcgMj4vZGV2L251bGwpCiAgICBmaQogICAgWyAtbiAiJGlwIiBdIHx8IGlwPSQoY3VybCAtZnNTIC1tIDggaHR0cHM6Ly9hcGkuaXBpZnkub3JnIDI+L2Rldi9udWxsKQogICAgcHJpbnRmICclcycgIiR7aXA6LT99Igp9CgptYXRhcigpIHsKICAgIFsgLWYgIiRQSURGIiBdIHx8IHJldHVybiAwCiAgICB3aGlsZSByZWFkIC1yIHA7IGRvIFsgLW4gIiR7cDotfSIgXSAmJiBraWxsICIkcCIgMj4vZGV2L251bGw7IGRvbmUgPCAiJFBJREYiCiAgICA6ID4gIiRQSURGIgp9Cgp0b3Jfc3ViaXIoKSB7CiAgICBpZiAhIHRlbSB0b3I7IHRoZW4gcHJpbnRmICclcyB0b3IgbmFvIGluc3RhbGFkbyAodHVya2lhIHVwZGF0ZSlcbicgIiRSRCIgPiYyOyByZXR1cm4gMTsgZmkKICAgIHZpdm8gJ150b3IgLWYgL2V0Yy90b3IvdG9ycmMnIHx8IHsgdG9yIC1mIC9ldGMvdG9yL3RvcnJjID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIjsgfQogICAgZm9yIF8gaW4gJChzZXEgMSA0NSk7IGRvIHBvcnRhIDkwNTAgJiYgYnJlYWs7IHNsZWVwIDE7IGRvbmUKICAgIHBvcnRhIDkwNTAgfHwgeyBwcmludGYgJyVzIHRvciBuYW8gYWJyaXUgYSA5MDUwXG4nICIkUkQiID4mMjsgcmV0dXJuIDE7IH0KICAgIHRlbSBwcml2b3h5ICYmIHsgdml2byBwcml2b3h5IHx8IHsgcHJpdm94eSAvZXRjL3ByaXZveHkvY29uZmlnID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIjsgfTsgfQogICAgcGtpbGwgLWYgInNvY2F0IFRDUC1MSVNURU46JFNPQ0tTX1BPUlQiIDI+L2Rldi9udWxsCiAgICBzb2NhdCBUQ1AtTElTVEVOOiRTT0NLU19QT1JULGZvcmsscmV1c2VhZGRyIFRDUDoxMjcuMC4wLjE6OTA1MCA+L2Rldi9udWxsIDI+JjEgJiBlY2hvICQhID4+ICIkUElERiIKICAgIHNvY2F0IFRDUC1MSVNURU46JEhUVFBfUE9SVCxmb3JrLHJldXNlYWRkciBUQ1A6MTI3LjAuMC4xOjgxMTggPi9kZXYvbnVsbCAyPiYxICYgZWNobyAkISA+PiAiJFBJREYiCiAgICBzbGVlcCAxCiAgICBsb2cgInRvciBubyBhciDCtyA5MDUwIC0+ICRTT0NLU19QT1JUIgp9Cgp0b3JfZ2lyYXIoKSB7CiAgICBsb2NhbCBjaz0vdmFyL2xpYi90b3IvY29udHJvbF9hdXRoX2Nvb2tpZQogICAgWyAtciAiJGNrIiBdIHx8IHJldHVybiAzCiAgICBweXRob24zIC0gIiRjayIgPDwnUFknIDI+L2Rldi9udWxsIHx8IHJldHVybiAzCmltcG9ydCBzb2NrZXQsIHN5cywgYmluYXNjaWkKYyA9IG9wZW4oc3lzLmFyZ3ZbMV0sICdyYicpLnJlYWQoKQpzID0gc29ja2V0LmNyZWF0ZV9jb25uZWN0aW9uKCgiMTI3LjAuMC4xIiwgOTA1MSksIHRpbWVvdXQ9OCkKcy5zZW5kYWxsKGInQVVUSEVOVElDQVRFICcgKyBiaW5hc2NpaS5oZXhsaWZ5KGMpICsgYidcclxuJykKaWYgbm90IHMucmVjdigyNTYpLnN0YXJ0c3dpdGgoYicyNTAnKTogc3lzLmV4aXQoMykKcy5zZW5kYWxsKGInU0lHTkFMIE5FV05ZTVxyXG4nKQpzeXMuZXhpdCgwIGlmIHMucmVjdigyNTYpLnN0YXJ0c3dpdGgoYicyNTAnKSBlbHNlIDMpClBZCn0KCndhcnBfc3ViaXIoKSB7CiAgICB0ZW0gd2djZiAmJiB0ZW0gd2lyZXByb3h5IHx8IHsgcHJpbnRmICclcyB3YXJwIGluY29tcGxldG8gKHR1cmtpYSB1cGRhdGUpXG4nICIkUkQiID4mMjsgcmV0dXJuIDE7IH0KICAgIGxvY2FsIGQ9IiRTVEFURS93YXJwIjsgbWtkaXIgLXAgIiRkIgogICAgY2QgIiRkIiB8fCByZXR1cm4gMQogICAgWyAtZiB3Z2NmLWFjY291bnQudG9tbCBdIHx8IHdnY2YgcmVnaXN0ZXIgLS1hY2NlcHQtdG9zID4vZGV2L251bGwgMj4mMQogICAgd2djZiBnZW5lcmF0ZSA+L2Rldi9udWxsIDI+JjEKICAgIFsgLWYgd2djZi1wcm9maWxlLmNvbmYgXSB8fCB7IHByaW50ZiAnJXMgcGVyZmlsIGRvIHdhcnAgbmFvIGdlcm91XG4nICIkUkQiID4mMjsgcmV0dXJuIDE7IH0KICAgIGF3ayAtdiBwPSIkU09DS1NfUE9SVCIgJwogICAgICAgIEJFR0lOIHsgcHJpbnQgIltJbnRlcmZhY2VdIiB9CiAgICAgICAgL14oUHJpdmF0ZUtleXxBZGRyZXNzfEROU3xNVFV8UHVibGljS2V5fEVuZHBvaW50KS8geyBwcmludDsgbmV4dCB9CiAgICAgICAgRU5EIHsgcHJpbnQgIiI7IHByaW50ICJbU29ja3M1XSI7IHByaW50ICJCaW5kQWRkcmVzcyA9IDEyNy4wLjAuMToiIHAgfQogICAgJyB3Z2NmLXByb2ZpbGUuY29uZiA+IHdpcmVwcm94eS5jb25mCiAgICBwa2lsbCAtZiAid2lyZXByb3h5IC1jIiAyPi9kZXYvbnVsbAogICAgd2lyZXByb3h5IC1jIHdpcmVwcm94eS5jb25mID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIgogICAgZm9yIF8gaW4gJChzZXEgMSAyNSk7IGRvIHBvcnRhICIkU09DS1NfUE9SVCIgJiYgYnJlYWs7IHNsZWVwIDE7IGRvbmUKICAgIHBvcnRhICIkU09DS1NfUE9SVCIgfHwgeyBwcmludGYgJyVzIHdpcmVwcm94eSBuYW8gYWJyaXVcbicgIiRSRCIgPiYyOyByZXR1cm4gMTsgfQogICAgcGtpbGwgLWYgInNvY2F0IFRDUC1MSVNURU46JEhUVFBfUE9SVCIgMj4vZGV2L251bGwKICAgIHNvY2F0IFRDUC1MSVNURU46JEhUVFBfUE9SVCxmb3JrLHJldXNlYWRkciBUQ1A6MTI3LjAuMC4xOiRTT0NLU19QT1JUID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIgogICAgc2xlZXAgMQogICAgbG9nICJ3YXJwIG5vIGFyIMK3ICRTT0NLU19QT1JUIgp9Cgp3YXJwX2dpcmFyKCkgewogICAgcm0gLWYgIiRTVEFURS93YXJwL3dnY2YtYWNjb3VudC50b21sIiAiJFNUQVRFL3dhcnAvd2djZi1wcm9maWxlLmNvbmYiCiAgICBwa2lsbCAtZiAid2lyZXByb3h5IC1jIiAyPi9kZXYvbnVsbAogICAgc2xlZXAgMQogICAgd2FycF9zdWJpcgp9CgpzdWJpcigpIHsKICAgIG1hdGFyCiAgICBjYXNlICIkRUdSRVNTIiBpbgogICAgICAgIHRvcikgdG9yX3N1YmlyIDs7CiAgICAgICAgd2FycCkgd2FycF9zdWJpciA7OwogICAgICAgIHByb3h5fG5vbmUpIDogOzsKICAgIGVzYWMKfQoKZ2lyYXIoKSB7CiAgICBjYXNlICIkRUdSRVNTIiBpbgogICAgICAgIHRvcikgdG9yX2dpcmFyICYmIGxvZyAidG9yOiBuZXdueW0iIHx8IHsgcHJpbnRmICcgICVzZ2lybyBmYWxob3Ulc1xuJyAiJFJEIiAiJEMwIjsgcmV0dXJuIDE7IH0gOzsKICAgICAgICB3YXJwKSB3YXJwX2dpcmFyICYmIGxvZyAid2FycDogY29udGEgbm92YSIgOzsKICAgICAgICAqKSBwcmludGYgJyAgJXNzZW0gcm90YcOnw6NvIHBhcmEgJXMlc1xuJyAiJEQiICIkRUdSRVNTIiAiJEMwIjsgcmV0dXJuIDEgOzsKICAgIGVzYWMKICAgIHNsZWVwIDIKICAgIHByaW50ZiAnICBpcDogJXNcbicgIiQoaXBfYXR1YWwpIgp9CgpleHBvcnRhcigpIHsKICAgIGNhc2UgIiRFR1JFU1MiIGluCiAgICAgICAgdG9yfHdhcnApCiAgICAgICAgICAgIGV4cG9ydCBBTExfUFJPWFk9InNvY2tzNTovLzEyNy4wLjAuMTokU09DS1NfUE9SVCIgYWxsX3Byb3h5PSJzb2NrczU6Ly8xMjcuMC4wLjE6JFNPQ0tTX1BPUlQiCiAgICAgICAgICAgIGV4cG9ydCBIVFRQX1BST1hZPSJodHRwOi8vMTI3LjAuMC4xOiRIVFRQX1BPUlQiIEhUVFBTX1BST1hZPSJodHRwOi8vMTI3LjAuMC4xOiRIVFRQX1BPUlQiCiAgICAgICAgICAgIGV4cG9ydCBodHRwX3Byb3h5PSIkSFRUUF9QUk9YWSIgaHR0cHNfcHJveHk9IiRIVFRQU19QUk9YWSIKICAgICAgICAgICAgOzsKICAgICAgICBwcm94eSkKICAgICAgICAgICAgZXhwb3J0IEFMTF9QUk9YWT0iJFBST1hZX1VSTCIgYWxsX3Byb3h5PSIkUFJPWFlfVVJMIgogICAgICAgICAgICBleHBvcnQgSFRUUF9QUk9YWT0iJFBST1hZX1VSTCIgSFRUUFNfUFJPWFk9IiRQUk9YWV9VUkwiCiAgICAgICAgICAgIGV4cG9ydCBodHRwX3Byb3h5PSIkUFJPWFlfVVJMIiBodHRwc19wcm94eT0iJFBST1hZX1VSTCIKICAgICAgICAgICAgOzsKICAgICAgICAqKSA6IDs7CiAgICBlc2FjCn0KClBBVF9HSVJBPSd1c2FnZSBsaW1pdHxvdXQgb2YgdXNhZ2V8aW5zdWZmaWNpZW50IGNyZWRpdHN8cGF5bWVudCByZXF1aXJlZHxpcCAoaXMgKT9ibG9ja2VkfGJsb2NrZWQgaXB8NDAzLipyZWdpb258cmVnaW9uLio0MDN8cXVvdGEuP2V4Y2VlZGVkfHNzbCBoYW5kc2hha2UgZmFpbGVkfG5ldF9lcnJvciAtWzAtOV0rJwpQQVRfTkFPPSdjb21wYWN0aW9ufGNvbnRleHQgbGVuZ3RoIGV4Y2VlZGVkfG1heGltdW0gY29udGV4dHxtb2RlbCBub3QgZm91bmR8aW52YWxpZCBtb2RlbHxjb250ZW50IHBvbGljeScKCiMgcm9kYSBvIG9wZW5jb2RlIHZpZ2lhbmRvIG8gbG9nOiBsaW1pdGUgLT4gZ2lyYSAtPiBzZWd1ZQp2aWdpYXIoKSB7CiAgICA6ID4gIiRSVU5MT0ciCiAgICAoIGV4cG9ydGFyOyBleGVjICIkQCIgKSAyPiYxIHwgdGVlIC1hICIkUlVOTE9HIiAmCiAgICBsb2NhbCB0cD0kISBnaXJvcz0wCiAgICBlY2hvICIkdHAiID4+ICIkUElERiIKICAgIHdoaWxlIGtpbGwgLTAgIiR0cCIgMj4vZGV2L251bGw7IGRvCiAgICAgICAgc2xlZXAgMwogICAgICAgIGlmIGdyZXAgLUVxaSAiJFBBVF9HSVJBIiAiJFJVTkxPRyIgMj4vZGV2L251bGw7IHRoZW4KICAgICAgICAgICAgaWYgZ3JlcCAtRXFpICIkUEFUX05BTyIgIiRSVU5MT0ciIDI+L2Rldi9udWxsOyB0aGVuCiAgICAgICAgICAgICAgICA6ID4gIiRSVU5MT0ciCiAgICAgICAgICAgIGVsc2UKICAgICAgICAgICAgICAgIGdpcm9zPSQoKGdpcm9zKzEpKQogICAgICAgICAgICAgICAgcHJpbnRmICdcbiAgJXPihrsgbGltaXRlIMK3IGdpcmFuZG8gJXMgwrcgZ2lybyAlcyVzXG5cbicgIiRZRSIgIiRFR1JFU1MiICIkZ2lyb3MiICIkQzAiCiAgICAgICAgICAgICAgICBnaXJhcgogICAgICAgICAgICAgICAgc2xlZXAgMgogICAgICAgICAgICAgICAgOiA+ICIkUlVOTE9HIgogICAgICAgICAgICBmaQogICAgICAgIGZpCiAgICBkb25lCiAgICB3YWl0ICIkdHAiIDI+L2Rldi9udWxsCn0KCmVzdGFkb19yb3RhKCkgewogICAgbG9jYWwgdD1wYXJhZG8gdz1wYXJhZG8gcD1wYXJhZG8KICAgIHZpdm8gJ150b3IgLWYgL2V0Yy90b3IvdG9ycmMnICYmIHQ9YXRpdm8KICAgIHZpdm8gJ3dpcmVwcm94eSAtYycgJiYgdz1hdGl2bwogICAgdml2byBwcml2b3h5ICYmIHA9YXRpdm8KICAgIHByaW50ZiAnICAlLThzICVzJS02cyVzICAlLThzICVzJS02cyVzICAlLThzICVzJS02cyVzXG4nIFwKICAgICAgICAidG9yIiAiJCggWyAkdCA9IGF0aXZvIF0gJiYgcHJpbnRmICclcycgIiRHUiIgfHwgcHJpbnRmICclcycgIiREIikiICIkdCIgIiRDMCIgXAogICAgICAgICJ3YXJwIiAiJCggWyAkdyA9IGF0aXZvIF0gJiYgcHJpbnRmICclcycgIiRHUiIgfHwgcHJpbnRmICclcycgIiREIikiICIkdyIgIiRDMCIgXAogICAgICAgICJwcml2b3h5IiAiJCggWyAkcCA9IGF0aXZvIF0gJiYgcHJpbnRmICclcycgIiRHUiIgfHwgcHJpbnRmICclcycgIiREIikiICIkcCIgIiRDMCIKfQoKY2FiZWNhbGhvKCkgewogICAgcHJpbnRmICclcyAgdHVya2lhICVzJXMgICBvcGVuY29kZSDCtyB0b3Igwrcgd2FycCVzXG4nICIkQ1kkQiIgIiRWRVIiICIkRCIgIiRDMCIKICAgIHByaW50ZiAnICAlc2VncmVzcyVzICVzJXMlcyAgICAlc2lwJXMgJXNcbicgIiREIiAiJEMwIiAiJFdIIiAiJEVHUkVTUyIgIiRDMCIgIiREIiAiJEMwIiAiJChpcF9hdHVhbCkiCiAgICBlc3RhZG9fcm90YQogICAgcHJpbnRmICdcbicKfQoKbWVudSgpIHsKICAgIHdoaWxlIHRydWU7IGRvCiAgICAgICAgY2xlYXIgMj4vZGV2L251bGwgfHwgdHJ1ZQogICAgICAgIGNhYmVjYWxobwogICAgICAgIHByaW50ZiAnICAlczElcyBhYnJpciBvcGVuY29kZVxuJyAiJEdSIiAiJEMwIgogICAgICAgIHByaW50ZiAnICAlczIlcyBhYnJpciBvcGVuY29kZSB3ZWIgKDEyNy4wLjAuMTolcylcbicgIiRHUiIgIiRDMCIgIiRXRUJfUE9SVCIKICAgICAgICBwcmludGYgJyAgJXMzJXMgY29udmVyc2FyIChvcGVuY29kZSBydW4pXG4nICIkR1IiICIkQzAiCiAgICAgICAgcHJpbnRmICcgICVzNCVzIHNhw61kYTogdG9yXG4nICIkR1IiICIkQzAiCiAgICAgICAgcHJpbnRmICcgICVzNSVzIHNhw61kYTogd2FycFxuJyAiJEdSIiAiJEMwIgogICAgICAgIHByaW50ZiAnICAlczYlcyBzYcOtZGE6IHByb3h5IHByw7NwcmlvXG4nICIkR1IiICIkQzAiCiAgICAgICAgcHJpbnRmICcgICVzNyVzIHNhw61kYTogZGlyZXRvXG4nICIkR1IiICIkQzAiCiAgICAgICAgcHJpbnRmICcgICVzOCVzIGdpcmFyIGlwXG4nICIkR1IiICIkQzAiCiAgICAgICAgcHJpbnRmICcgICVzOSVzIHZlcmlmaWNhciBhbWJpZW50ZVxuJyAiJEdSIiAiJEMwIgogICAgICAgIHByaW50ZiAnICAlczEwJXMgYXR1YWxpemFyXG4nICIkR1IiICIkQzAiCiAgICAgICAgcHJpbnRmICcgICVzMTElcyB2ZXIgbG9nXG4nICIkR1IiICIkQzAiCiAgICAgICAgcHJpbnRmICcgICVzMCVzIHNhaXJcblxuICAnICIkR1IiICIkQzAiCiAgICAgICAgcmVhZCAtciBvcAogICAgICAgIGNhc2UgIiRvcCIgaW4KICAgICAgICAgICAgMSkgc3ViaXI7IGV4cG9ydGFyOyB2aWdpYXIgb3BlbmNvZGUgOzsKICAgICAgICAgICAgMikgc3ViaXI7IGV4cG9ydGFyOyBvcGVuY29kZSB3ZWIgLS1ob3N0bmFtZSAxMjcuMC4wLjEgLS1wb3J0ICIkV0VCX1BPUlQiIDs7CiAgICAgICAgICAgIDMpIHByaW50ZiAnICBtZW5zYWdlbTogJzsgcmVhZCAtciBtOyBzdWJpcjsgdmlnaWFyIG9wZW5jb2RlIHJ1biAiJG0iIDs7CiAgICAgICAgICAgIDQpIEVHUkVTUz10b3I7IHNhbHZhcjsgc3ViaXI7IHByaW50ZiAnICAlc3RvciBwcm9udG8lc1xuJyAiJEdSIiAiJEMwIjsgc2xlZXAgMSA7OwogICAgICAgICAgICA1KSBFR1JFU1M9d2FycDsgc2FsdmFyOyBzdWJpcjsgcHJpbnRmICcgICVzd2FycCBwcm9udG8lc1xuJyAiJEdSIiAiJEMwIjsgc2xlZXAgMSA7OwogICAgICAgICAgICA2KSBwcmludGYgJyAgdXJsIChzb2NrczU6Ly8gb3UgaHR0cDovLyk6ICc7IHJlYWQgLXIgdTsgUFJPWFlfVVJMPSIkdSI7IEVHUkVTUz1wcm94eTsgc2FsdmFyOyBwcmludGYgJyAgJXNwcm94eSBzYWx2byVzXG4nICIkR1IiICIkQzAiOyBzbGVlcCAxIDs7CiAgICAgICAgICAgIDcpIEVHUkVTUz1ub25lOyBzYWx2YXI7IG1hdGFyOyBwcmludGYgJyAgJXNkaXJldG8lc1xuJyAiJEdSIiAiJEMwIjsgc2xlZXAgMSA7OwogICAgICAgICAgICA4KSBnaXJhcjsgc2xlZXAgMSA7OwogICAgICAgICAgICA5KSB2ZXJpZmljYXIgOzsKICAgICAgICAgICAgMTApIGF0dWFsaXphciA7OwogICAgICAgICAgICAxMSkgbGVzcyAiJExPRyIgMj4vZGV2L251bGwgfHwgY2F0ICIkTE9HIiAyPi9kZXYvbnVsbCB8fCBlY2hvICcgIHNlbSBsb2cnIDs7CiAgICAgICAgICAgIDApIGV4aXQgMCA7OwogICAgICAgIGVzYWMKICAgICAgICBwcmludGYgJ1xuICAlc2VudGVyIHBhcmEgdm9sdGFyJXMnICIkRCIgIiRDMCI7IHJlYWQgLXIgXwogICAgZG9uZQp9Cgp2ZXJpZmljYXIoKSB7CiAgICBsb2NhbCBmYWxoYXM9MAogICAgcHJpbnRmICdcbiVzICB2ZXJpZmljYWNhbyVzXG5cbicgIiRCIiAiJEMwIgogICAgZm9yIHQgaW4gY3VybCBnaXQgcHl0aG9uMyBub2RlIG5wbSBwbnBtIG9wZW5jb2RlIHRvciBwcml2b3h5IHNvY2F0IHdnY2Ygd2lyZXByb3h5IGpxOyBkbwogICAgICAgIGlmIHRlbSAiJHQiOyB0aGVuCiAgICAgICAgICAgIHByaW50ZiAnICAlc+KckyVzICUtMTBzICVzXG4nICIkR1IiICIkQzAiICIkdCIgIiQoIiR0IiAtLXZlcnNpb24gMj4mMSB8IGhlYWQgLTEgfCBjdXQgLWMxLTUyKSIKICAgICAgICBlbHNlCiAgICAgICAgICAgIHByaW50ZiAnICAlc+KclyVzICUtMTBzICVzYXVzZW50ZSVzXG4nICIkUkQiICIkQzAiICIkdCIgIiREIiAiJEMwIjsgZmFsaGFzPSQoKGZhbGhhcysxKSkKICAgICAgICBmaQogICAgZG9uZQogICAgcHJpbnRmICdcbicKICAgIHByaW50ZiAnICAlLTEycyAlc1xuJyAiZWdyZXNzIiAiJEVHUkVTUyIKICAgIHByaW50ZiAnICAlLTEycyAlc1xuJyAiaXAgc2HDrWRhIiAiJChpcF9hdHVhbCkiCiAgICBwcmludGYgJyAgJS0xMnMgJXNcbicgInBvcnRhIGxvY2FsIiAiJFNPQ0tTX1BPUlQiCiAgICBwcmludGYgJyAgJS0xMnMgJXNcbicgInByZXNldHMiICIkKGxzICIkSE9NRS8uY29uZmlnL29wZW5jb2RlL2FnZW50IiAyPi9kZXYvbnVsbCB8IHdjIC1sKSBhcnF1aXZvKHMpIgogICAgcHJpbnRmICdcbicKICAgIGlmIFsgIiRmYWxoYXMiIC1lcSAwIF07IHRoZW4KICAgICAgICBwcmludGYgJyAgJXN0dWRvIG5vIGx1Z2FyJXNcbicgIiRHUiIgIiRDMCIKICAgIGVsc2UKICAgICAgICBwcmludGYgJyAgJXMlcyBhdXNlbnRlKHMpIOKAlCByb2RlOiB0dXJraWEgdXBkYXRlJXNcbicgIiRZRSIgIiRmYWxoYXMiICIkQzAiCiAgICBmaQogICAgbG9nICJ2ZXJpZnk6ICRmYWxoYXMgZmFsaGEocykiCn0KCmF0dWFsaXphcigpIHsKICAgIHByaW50ZiAnICAlc2F0dWFsaXphbmRvJXNcbicgIiREIiAiJEMwIgogICAgYXB0LWdldCB1cGRhdGUgLXFxICYmIGFwdC1nZXQgaW5zdGFsbCAteSAtcXEgLS1uby1pbnN0YWxsLXJlY29tbWVuZHMgdG9yIHByaXZveHkgc29jYXQganEgY3VybCA+L2Rldi9udWxsIDI+JjEKICAgIHRlbSBwbnBtICYmIHBucG0gYWRkIC1nIHBucG1AbGF0ZXN0ID4vZGV2L251bGwgMj4mMQogICAgaWYgdGVtIG9wZW5jb2RlOyB0aGVuCiAgICAgICAgcHJpbnRmICcgIG9wZW5jb2RlICVzXG4nICIkKG9wZW5jb2RlIC0tdmVyc2lvbiAyPi9kZXYvbnVsbCB8IGhlYWQgLTEpIgogICAgZWxzZQogICAgICAgIGN1cmwgLWZzU0wgaHR0cHM6Ly9vcGVuY29kZS5haS92Mi9pbnN0YWxsIHwgYmFzaCA+L2Rldi9udWxsIDI+JjEKICAgICAgICBwcmludGYgJyAgb3BlbmNvZGUgJXNcbicgIiQob3BlbmNvZGUgLS12ZXJzaW9uIDI+L2Rldi9udWxsIHwgaGVhZCAtMSkiCiAgICBmaQogICAgcHJpbnRmICcgICVzcHJvbnRvJXNcbicgIiRHUiIgIiRDMCIKfQoKY2FzZSAiJHsxOi1tZW51fSIgaW4KICAgIG1lbnV8IiIpIG1lbnUgOzsKICAgIHJ1bikgc2hpZnQ7IHN1YmlyOyBleHBvcnRhcjsgdmlnaWFyIG9wZW5jb2RlIHJ1biAiJEAiIDs7CiAgICB3ZWIpIHN1YmlyOyBleHBvcnRhcjsgZXhlYyBvcGVuY29kZSB3ZWIgLS1ob3N0bmFtZSAxMjcuMC4wLjEgLS1wb3J0ICIkV0VCX1BPUlQiIDs7CiAgICBzZXJ2ZSkgc3ViaXI7IGV4cG9ydGFyOyBleGVjIG9wZW5jb2RlIHNlcnZlIC0taG9zdG5hbWUgMTI3LjAuMC4xIC0tcG9ydCAiJFdFQl9QT1JUIiA7OwogICAgY2hhdCkgc2hpZnQ7IHN1YmlyOyBleHBvcnRhcjsgdmlnaWFyIG9wZW5jb2RlIHJ1biAiJEAiIDs7CiAgICBlZ3Jlc3MpCiAgICAgICAgY2FzZSAiJHsyOi19IiBpbgogICAgICAgICAgICB0b3J8d2FycHxwcm94eXxub25lKSBFR1JFU1M9IiQyIjsgc2FsdmFyOyBzdWJpcjsgcHJpbnRmICdlZ3Jlc3M6ICVzIMK3IGlwOiAlc1xuJyAiJEVHUkVTUyIgIiQoaXBfYXR1YWwpIiA7OwogICAgICAgICAgICAqKSBwcmludGYgJ3VzbzogdHVya2lhIGVncmVzcyB0b3J8d2FycHxwcm94eXxub25lXG4nIDs7CiAgICAgICAgZXNhYyA7OwogICAgcm90YXRlKSBnaXJhciA7OwogICAgc3RhdHVzKSBjYWJlY2FsaG8gOzsKICAgIHZlcmlmeXx2ZXJpZmljYXIpIHZlcmlmaWNhciA7OwogICAgdXBkYXRlfGF0dWFsaXphcikgYXR1YWxpemFyIDs7CiAgICBsb2cpIHRhaWwgLW4gNDAgIiRMT0ciIDI+L2Rldi9udWxsIHx8IGVjaG8gInNlbSBsb2ciIDs7CiAgICBzdG9wKSBtYXRhcjsgcGtpbGwgLXggdG9yIDI+L2Rldi9udWxsOyBwa2lsbCAteCBwcml2b3h5IDI+L2Rldi9udWxsOyBwa2lsbCAtZiAnd2lyZXByb3h5IC1jJyAyPi9kZXYvbnVsbDsgZWNobyBwYXJhZG8gOzsKICAgIGFqdWRhfGhlbHB8LWh8LS1oZWxwKQogICAgICAgIGNhdCA8PCdUWFQnCnR1cmtpYSDigJQgaW50ZXJmYWNlIGRvIGFnZW50ZSBubyB1YnVudHUgKHByb290KQoKICB0dXJraWEgICAgICAgICAgICAgICAgICAgIG1lbnUKICB0dXJraWEgcnVuICJtZW5zYWdlbSIgICAgIG9wZW5jb2RlIHJ1biwgY29tIHZpZ2lhIGRlIGxpbWl0ZQogIHR1cmtpYSB3ZWIgICAgICAgICAgICAgICAgb3BlbmNvZGUgd2ViIGVtIDEyNy4wLjAuMTo0MDk2CiAgdHVya2lhIHNlcnZlICAgICAgICAgICAgICBzZXJ2aWRvciBoZWFkbGVzcwogIHR1cmtpYSBlZ3Jlc3MgdG9yfHdhcnB8cHJveHl8bm9uZQogIHR1cmtpYSByb3RhdGUgICAgICAgICAgICAgZ2lyYSBvIGlwCiAgdHVya2lhIHN0YXR1cyAgICAgICAgICAgICBlc3RhZG8gZGFzIHJvdGFzCiAgdHVya2lhIHZlcmlmeSAgICAgICAgICAgICBjb25mZXJlIGFzIGZlcnJhbWVudGFzCiAgdHVya2lhIHVwZGF0ZSAgICAgICAgICAgICBhdHVhbGl6YSBvcGVuY29kZSBlIHBhY290ZXMKICB0dXJraWEgbG9nICAgICAgICAgICAgICAgIMO6bHRpbWFzIGxpbmhhcwogIHR1cmtpYSBzdG9wICAgICAgICAgICAgICAgZGVycnViYSB0b3IsIHByaXZveHksIHdpcmVwcm94eQpUWFQKICAgICAgICA7OwogICAgKikgcHJpbnRmICdjb21hbmRvIGRlc2NvbmhlY2lkbzogJXMgKHR1cmtpYSBhanVkYSlcbicgIiQxIiA7Owplc2FjCg=="

step_turkia() {
    cat > /usr/local/bin/turkia <<'TURKIA_EOF'
#!/usr/bin/env bash
# turkia · interface do agente: opencode + saída tor/warp/proxy, com giro e retomada
set -uo pipefail

VER="1.0.0"
STATE="${TURKIA_STATE:-$HOME/.config/turkia}"
CONF="$STATE/config.env"
LOG="$STATE/turkia.log"
PIDF="$STATE/pids"
RUNLOG="$STATE/run.log"
mkdir -p "$STATE"

EGRESS="tor"; PROXY_URL=""; SOCKS_PORT=40000; HTTP_PORT=40001; WEB_PORT=4096
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF"

C0=$'\033[0m'; B=$'\033[1m'; D=$'\033[2;37m'
CY=$'\033[38;5;45m'; GR=$'\033[38;5;42m'; YE=$'\033[38;5;214m'; RD=$'\033[38;5;203m'; WH=$'\033[97m'

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
salvar() { printf 'EGRESS=%s\nPROXY_URL=%s\n' "$EGRESS" "$PROXY_URL" > "$CONF"; }
tem() { command -v "$1" >/dev/null 2>&1; }
porta() { (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && { exec 3<&- 3>&-; return 0; }; return 1; }
vivo() { pgrep -f "$1" >/dev/null 2>&1; }

ip_atual() {
    local ip=""
    if [ "$EGRESS" = tor ] || [ "$EGRESS" = warp ]; then
        ip=$(curl -fsS -m 10 --socks5-hostname "127.0.0.1:$SOCKS_PORT" https://api.ipify.org 2>/dev/null)
    fi
    [ -n "$ip" ] || ip=$(curl -fsS -m 8 https://api.ipify.org 2>/dev/null)
    printf '%s' "${ip:-?}"
}

matar() {
    [ -f "$PIDF" ] || return 0
    while read -r p; do [ -n "${p:-}" ] && kill "$p" 2>/dev/null; done < "$PIDF"
    : > "$PIDF"
}

tor_subir() {
    if ! tem tor; then printf '%s tor nao instalado (turkia update)\n' "$RD" >&2; return 1; fi
    vivo '^tor -f /etc/tor/torrc' || { tor -f /etc/tor/torrc >/dev/null 2>&1 & echo $! >> "$PIDF"; }
    for _ in $(seq 1 45); do porta 9050 && break; sleep 1; done
    porta 9050 || { printf '%s tor nao abriu a 9050\n' "$RD" >&2; return 1; }
    tem privoxy && { vivo privoxy || { privoxy /etc/privoxy/config >/dev/null 2>&1 & echo $! >> "$PIDF"; }; }
    pkill -f "socat TCP-LISTEN:$SOCKS_PORT" 2>/dev/null
    socat TCP-LISTEN:$SOCKS_PORT,fork,reuseaddr TCP:127.0.0.1:9050 >/dev/null 2>&1 & echo $! >> "$PIDF"
    socat TCP-LISTEN:$HTTP_PORT,fork,reuseaddr TCP:127.0.0.1:8118 >/dev/null 2>&1 & echo $! >> "$PIDF"
    sleep 1
    log "tor no ar · 9050 -> $SOCKS_PORT"
}

tor_girar() {
    local ck=/var/lib/tor/control_auth_cookie
    [ -r "$ck" ] || return 3
    python3 - "$ck" <<'PY' 2>/dev/null || return 3
import socket, sys, binascii
c = open(sys.argv[1], 'rb').read()
s = socket.create_connection(("127.0.0.1", 9051), timeout=8)
s.sendall(b'AUTHENTICATE ' + binascii.hexlify(c) + b'\r\n')
if not s.recv(256).startswith(b'250'): sys.exit(3)
s.sendall(b'SIGNAL NEWNYM\r\n')
sys.exit(0 if s.recv(256).startswith(b'250') else 3)
PY
}

warp_subir() {
    tem wgcf && tem wireproxy || { printf '%s warp incompleto (turkia update)\n' "$RD" >&2; return 1; }
    local d="$STATE/warp"; mkdir -p "$d"
    cd "$d" || return 1
    [ -f wgcf-account.toml ] || wgcf register --accept-tos >/dev/null 2>&1
    wgcf generate >/dev/null 2>&1
    [ -f wgcf-profile.conf ] || { printf '%s perfil do warp nao gerou\n' "$RD" >&2; return 1; }
    awk -v p="$SOCKS_PORT" '
        BEGIN { print "[Interface]" }
        /^(PrivateKey|Address|DNS|MTU|PublicKey|Endpoint)/ { print; next }
        END { print ""; print "[Socks5]"; print "BindAddress = 127.0.0.1:" p }
    ' wgcf-profile.conf > wireproxy.conf
    pkill -f "wireproxy -c" 2>/dev/null
    wireproxy -c wireproxy.conf >/dev/null 2>&1 & echo $! >> "$PIDF"
    for _ in $(seq 1 25); do porta "$SOCKS_PORT" && break; sleep 1; done
    porta "$SOCKS_PORT" || { printf '%s wireproxy nao abriu\n' "$RD" >&2; return 1; }
    pkill -f "socat TCP-LISTEN:$HTTP_PORT" 2>/dev/null
    socat TCP-LISTEN:$HTTP_PORT,fork,reuseaddr TCP:127.0.0.1:$SOCKS_PORT >/dev/null 2>&1 & echo $! >> "$PIDF"
    sleep 1
    log "warp no ar · $SOCKS_PORT"
}

warp_girar() {
    rm -f "$STATE/warp/wgcf-account.toml" "$STATE/warp/wgcf-profile.conf"
    pkill -f "wireproxy -c" 2>/dev/null
    sleep 1
    warp_subir
}

subir() {
    matar
    case "$EGRESS" in
        tor) tor_subir ;;
        warp) warp_subir ;;
        proxy|none) : ;;
    esac
}

girar() {
    case "$EGRESS" in
        tor) tor_girar && log "tor: newnym" || { printf '  %sgiro falhou%s\n' "$RD" "$C0"; return 1; } ;;
        warp) warp_girar && log "warp: conta nova" ;;
        *) printf '  %ssem rotação para %s%s\n' "$D" "$EGRESS" "$C0"; return 1 ;;
    esac
    sleep 2
    printf '  ip: %s\n' "$(ip_atual)"
}

exportar() {
    case "$EGRESS" in
        tor|warp)
            export ALL_PROXY="socks5://127.0.0.1:$SOCKS_PORT" all_proxy="socks5://127.0.0.1:$SOCKS_PORT"
            export HTTP_PROXY="http://127.0.0.1:$HTTP_PORT" HTTPS_PROXY="http://127.0.0.1:$HTTP_PORT"
            export http_proxy="$HTTP_PROXY" https_proxy="$HTTPS_PROXY"
            ;;
        proxy)
            export ALL_PROXY="$PROXY_URL" all_proxy="$PROXY_URL"
            export HTTP_PROXY="$PROXY_URL" HTTPS_PROXY="$PROXY_URL"
            export http_proxy="$PROXY_URL" https_proxy="$PROXY_URL"
            ;;
        *) : ;;
    esac
}

PAT_GIRA='usage limit|out of usage|insufficient credits|payment required|ip (is )?blocked|blocked ip|403.*region|region.*403|quota.?exceeded|ssl handshake failed|net_error -[0-9]+'
PAT_NAO='compaction|context length exceeded|maximum context|model not found|invalid model|content policy'

# roda o opencode vigiando o log: limite -> gira -> segue
vigiar() {
    : > "$RUNLOG"
    ( exportar; exec "$@" ) 2>&1 | tee -a "$RUNLOG" &
    local tp=$! giros=0
    echo "$tp" >> "$PIDF"
    while kill -0 "$tp" 2>/dev/null; do
        sleep 3
        if grep -Eqi "$PAT_GIRA" "$RUNLOG" 2>/dev/null; then
            if grep -Eqi "$PAT_NAO" "$RUNLOG" 2>/dev/null; then
                : > "$RUNLOG"
            else
                giros=$((giros+1))
                printf '\n  %s↻ limite · girando %s · giro %s%s\n\n' "$YE" "$EGRESS" "$giros" "$C0"
                girar
                sleep 2
                : > "$RUNLOG"
            fi
        fi
    done
    wait "$tp" 2>/dev/null
}

estado_rota() {
    local t=parado w=parado p=parado
    vivo '^tor -f /etc/tor/torrc' && t=ativo
    vivo 'wireproxy -c' && w=ativo
    vivo privoxy && p=ativo
    printf '  %-8s %s%-6s%s  %-8s %s%-6s%s  %-8s %s%-6s%s\n' \
        "tor" "$( [ $t = ativo ] && printf '%s' "$GR" || printf '%s' "$D")" "$t" "$C0" \
        "warp" "$( [ $w = ativo ] && printf '%s' "$GR" || printf '%s' "$D")" "$w" "$C0" \
        "privoxy" "$( [ $p = ativo ] && printf '%s' "$GR" || printf '%s' "$D")" "$p" "$C0"
}

cabecalho() {
    printf '%s  turkia %s%s   opencode · tor · warp%s\n' "$CY$B" "$VER" "$D" "$C0"
    printf '  %segress%s %s%s%s    %sip%s %s\n' "$D" "$C0" "$WH" "$EGRESS" "$C0" "$D" "$C0" "$(ip_atual)"
    estado_rota
    printf '\n'
}

menu() {
    while true; do
        clear 2>/dev/null || true
        cabecalho
        printf '  %s1%s abrir opencode\n' "$GR" "$C0"
        printf '  %s2%s abrir opencode web (127.0.0.1:%s)\n' "$GR" "$C0" "$WEB_PORT"
        printf '  %s3%s conversar (opencode run)\n' "$GR" "$C0"
        printf '  %s4%s saída: tor\n' "$GR" "$C0"
        printf '  %s5%s saída: warp\n' "$GR" "$C0"
        printf '  %s6%s saída: proxy próprio\n' "$GR" "$C0"
        printf '  %s7%s saída: direto\n' "$GR" "$C0"
        printf '  %s8%s girar ip\n' "$GR" "$C0"
        printf '  %s9%s verificar ambiente\n' "$GR" "$C0"
        printf '  %s10%s atualizar\n' "$GR" "$C0"
        printf '  %s11%s ver log\n' "$GR" "$C0"
        printf '  %s0%s sair\n\n  ' "$GR" "$C0"
        read -r op
        case "$op" in
            1) subir; exportar; vigiar opencode ;;
            2) subir; exportar; opencode web --hostname 127.0.0.1 --port "$WEB_PORT" ;;
            3) printf '  mensagem: '; read -r m; subir; vigiar opencode run "$m" ;;
            4) EGRESS=tor; salvar; subir; printf '  %stor pronto%s\n' "$GR" "$C0"; sleep 1 ;;
            5) EGRESS=warp; salvar; subir; printf '  %swarp pronto%s\n' "$GR" "$C0"; sleep 1 ;;
            6) printf '  url (socks5:// ou http://): '; read -r u; PROXY_URL="$u"; EGRESS=proxy; salvar; printf '  %sproxy salvo%s\n' "$GR" "$C0"; sleep 1 ;;
            7) EGRESS=none; salvar; matar; printf '  %sdireto%s\n' "$GR" "$C0"; sleep 1 ;;
            8) girar; sleep 1 ;;
            9) verificar ;;
            10) atualizar ;;
            11) less "$LOG" 2>/dev/null || cat "$LOG" 2>/dev/null || echo '  sem log' ;;
            0) exit 0 ;;
        esac
        printf '\n  %senter para voltar%s' "$D" "$C0"; read -r _
    done
}

verificar() {
    local falhas=0
    printf '\n%s  verificacao%s\n\n' "$B" "$C0"
    for t in curl git python3 node npm pnpm opencode tor privoxy socat wgcf wireproxy jq; do
        if tem "$t"; then
            printf '  %s✓%s %-10s %s\n' "$GR" "$C0" "$t" "$("$t" --version 2>&1 | head -1 | cut -c1-52)"
        else
            printf '  %s✗%s %-10s %sausente%s\n' "$RD" "$C0" "$t" "$D" "$C0"; falhas=$((falhas+1))
        fi
    done
    printf '\n'
    printf '  %-12s %s\n' "egress" "$EGRESS"
    printf '  %-12s %s\n' "ip saída" "$(ip_atual)"
    printf '  %-12s %s\n' "porta local" "$SOCKS_PORT"
    printf '  %-12s %s\n' "presets" "$(ls "$HOME/.config/opencode/agent" 2>/dev/null | wc -l) arquivo(s)"
    printf '\n'
    if [ "$falhas" -eq 0 ]; then
        printf '  %studo no lugar%s\n' "$GR" "$C0"
    else
        printf '  %s%s ausente(s) — rode: turkia update%s\n' "$YE" "$falhas" "$C0"
    fi
    log "verify: $falhas falha(s)"
}

atualizar() {
    printf '  %satualizando%s\n' "$D" "$C0"
    apt-get update -qq && apt-get install -y -qq --no-install-recommends tor privoxy socat jq curl >/dev/null 2>&1
    tem pnpm && pnpm add -g pnpm@latest >/dev/null 2>&1
    if tem opencode; then
        printf '  opencode %s\n' "$(opencode --version 2>/dev/null | head -1)"
    else
        curl -fsSL https://opencode.ai/v2/install | bash >/dev/null 2>&1
        printf '  opencode %s\n' "$(opencode --version 2>/dev/null | head -1)"
    fi
    printf '  %spronto%s\n' "$GR" "$C0"
}

case "${1:-menu}" in
    menu|"") menu ;;
    run) shift; subir; exportar; vigiar opencode run "$@" ;;
    web) subir; exportar; exec opencode web --hostname 127.0.0.1 --port "$WEB_PORT" ;;
    serve) subir; exportar; exec opencode serve --hostname 127.0.0.1 --port "$WEB_PORT" ;;
    chat) shift; subir; exportar; vigiar opencode run "$@" ;;
    egress)
        case "${2:-}" in
            tor|warp|proxy|none) EGRESS="$2"; salvar; subir; printf 'egress: %s · ip: %s\n' "$EGRESS" "$(ip_atual)" ;;
            *) printf 'uso: turkia egress tor|warp|proxy|none\n' ;;
        esac ;;
    rotate) girar ;;
    status) cabecalho ;;
    verify|verificar) verificar ;;
    update|atualizar) atualizar ;;
    log) tail -n 40 "$LOG" 2>/dev/null || echo "sem log" ;;
    stop) matar; pkill -x tor 2>/dev/null; pkill -x privoxy 2>/dev/null; pkill -f 'wireproxy -c' 2>/dev/null; echo parado ;;
    ajuda|help|-h|--help)
        cat <<'TXT'
turkia — interface do agente no ubuntu (proot)

  turkia                    menu
  turkia run "mensagem"     opencode run, com vigia de limite
  turkia web                opencode web em 127.0.0.1:4096
  turkia serve              servidor headless
  turkia egress tor|warp|proxy|none
  turkia rotate             gira o ip
  turkia status             estado das rotas
  turkia verify             confere as ferramentas
  turkia update             atualiza opencode e pacotes
  turkia log                últimas linhas
  turkia stop               derruba tor, privoxy, wireproxy
TXT
        ;;
    *) printf 'comando desconhecido: %s (turkia ajuda)\n' "$1" ;;
esac
TURKIA_EOF
    chmod 755 /usr/local/bin/turkia
    if ! head -c 2 /usr/local/bin/turkia 2>/dev/null | grep -q '#!' || ! bash -n /usr/local/bin/turkia 2>/dev/null; then
        echo "arquivo saiu corrompido, reescrevendo pelo bloco base64"
        printf '%s' "$TURKIA_B64" | base64 -d > /usr/local/bin/turkia
        chmod 755 /usr/local/bin/turkia
    fi
    if head -c 2 /usr/local/bin/turkia 2>/dev/null | grep -q '#!' && bash -n /usr/local/bin/turkia 2>/dev/null; then
        echo "turkia ok · $(wc -l < /usr/local/bin/turkia) linhas"
    else
        echo "turkia nao ficou valido — rode de novo: bash install-ubuntu.sh --so-turkia"
        return 1
    fi
}

step_verificar() {
    export PATH="$HOME/.opencode/bin:/usr/local/bin:$PATH"
    local falta=0
    for t in curl git python3 node npm pnpm opencode tor privoxy socat wgcf wireproxy jq; do
        if command -v "$t" >/dev/null 2>&1; then
            echo "✓ $t $(versao "$t")"
        else
            echo "✗ $t ausente"
            falta=$((falta+1))
        fi
    done
    if head -c 2 /usr/local/bin/turkia 2>/dev/null | grep -q '#!'; then
        echo "✓ turkia legivel"
    else
        echo "✗ turkia corrompido"
        falta=$((falta+1))
    fi
    [ "$falta" -eq 0 ]
}

# ---------------------------------------------------------------- execucao
matar_filhos() {
    local p
    for p in $(jobs -p 2>/dev/null); do kill "$p" 2>/dev/null; done
    pkill -P $$ 2>/dev/null
}

if grep -q 'ionice -c 3 "\$@"' "$0" 2>/dev/null; then
    printf '\n%sesse arquivo é uma versão quebrada (ionice em funcao). baixe de novo.\n' "$RD"
    printf 'procure BUILD=%s no cabecalho da versao boa.%s\n\n' "20261126-b" "$C0"
    exit 9
fi

MODO="${1:-tudo}"
case "$MODO" in
    -h|--help|ajuda)
        printf 'uso: bash install-ubuntu.sh [--so-turkia]\n'
        printf '  sem argumento   instala tudo (10 etapas)\n'
        printf '  --so-turkia     so reescreve o comando turkia e confere\n'
        exit 0 ;;
    --so-turkia|tudo|"") : ;;
    *) printf 'argumento desconhecido: %s (use --help)\n' "$MODO"; exit 2 ;;
esac

trap 'printf "\n\n%s  cancelado.%s nada ficou pela metade que atrapalhe — rode de novo quando quiser.\n\n" "$YE" "$C0"; matar_filhos; exit 130' INT TERM

printf '%s\n' "$CY$B"
printf '  turkia %s · instalador dentro do ubuntu\n' "$VER"
printf '%s\n' "$C0"
printf '  %sbuild %s%s\n' "$D" "$BUILD" "$C0"
printf '  %sroot%s %s   %ssistema%s %s   %sarch%s %s\n' \
    "$D" "$C0" "$(id -u)" \
    "$D" "$C0" "$(. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")" \
    "$D" "$C0" "$(uname -m)"
printf '  %sctrl+c cancela sem sujar nada%s\n' "$D" "$C0"

if [ "$(id -u)" != 0 ]; then
    printf '\n%srode como root — no proot-distro login você já é root%s\n' "$RD" "$C0"
    exit 1
fi
if [ "${PREFIX:-}" = "/data/data/com.termux/files/usr" ]; then
    printf '\n%sisso é o termux, não o ubuntu. entre com: proot-distro login ubuntu%s\n' "$RD" "$C0"
    exit 1
fi
export DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none

if [ "$MODO" = "--so-turkia" ]; then
    TOTAL=1
    etapa "interface turkia" none 1 step_turkia
    printf '\n'
    if [ "$FALHAS" -eq 0 ]; then
        printf '%s  turkia reescrito e validado.%s\n\n' "$GR$B" "$C0"
        printf '  digite  %sturkia%s\n\n' "$WH" "$C0"
    else
        printf '%s  falhou — o arquivo nao ficou valido.%s\n\n' "$RD$B" "$C0"
        printf '  confira o espaco em disco: %sdf -h /%s\n\n' "$D" "$C0"
    fi
    exit "$FALHAS"
fi

etapa "listas do apt" none 6 apt-get update -qq

APT_TOTAL=$(apt_total $PKGS)
if [ "${APT_TOTAL:-0}" -gt 0 ]; then
    printf '  %s%s pacotes previstos nesta etapa%s\n' "$D" "$APT_TOTAL" "$C0"
fi
etapa "pacotes base" apt 24 step_base
etapa "node 22" curl 12 step_node
etapa "pnpm e gemini" none 7 step_pnpm
etapa "opencode" count:^:6 14 step_opencode
etapa "tor e privoxy" none 4 step_tor
etapa "warp" warp 12 step_warp
etapa "preset de agente" none 2 step_preset
etapa "interface turkia" none 2 step_turkia
etapa "verificacao" count:^✓:14 17 step_verificar

TOTAL_S=$(( SECONDS - INICIO_TUDO ))
printf '\n'
if [ "$FALHAS" -eq 0 ]; then
    printf '%s  pronto em %s%s\n' "$GR$B" "$(mmss "$TOTAL_S")" "$C0"
else
    printf '%s  %s etapa(s) com falha em %s%s\n' "$YE$B" "$FALHAS" "$(mmss "$TOTAL_S")" "$C0"
    printf '  %sos logs de cada etapa ficaram em %s%s\n' "$D" "$TMPD" "$C0"
fi
printf '\n  digite  %sturkia%s\n' "$WH" "$C0"
printf '  %sescolha a saída (tor, warp, proxy, direto) e depois "abrir opencode".%s\n' "$D" "$C0"
printf '  %so giro de ip acontece sozinho quando bate limite.%s\n\n' "$D" "$C0"
