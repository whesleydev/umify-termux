#!/usr/bin/env bash
# install-ubuntu.sh · roda DENTRO do ubuntu (proot) como root.
#   proot-distro login ubuntu
#   bash install-ubuntu.sh
# instala tudo, configura tor/warp e deixa o comando turkia.
set -uo pipefail

VER="3.0.0"
BUILD="20261127-c"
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
tor privoxy socat ncurses-term file tree iputils-ping"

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
TURKIA_B64="IyEvdXNyL2Jpbi9lbnYgYmFzaAojIHR1cmtpYSAzLjAgwrcgYWJyZSBvIG9wZW5jb2RlIGRpcmV0byAoc2VtIHRtdXgpLCB3YXJwIG5vIGZ1bmRvLCByZXRvbWFkYSBwZWxvIGxvZwpzZXQgLXVvIHBpcGVmYWlsCgpWRVI9IjMuMC4wIgpTVEFURT0iJHtUVVJLSUFfU1RBVEU6LSRIT01FLy5jb25maWcvdHVya2lhfSIKQ09ORj0iJFNUQVRFL2NvbmZpZy5lbnYiCkxPRz0iJFNUQVRFL3R1cmtpYS5sb2ciClBJREY9IiRTVEFURS9waWRzIgpFTlZGPSIkU1RBVEUvZW52IgpPQ0xPRz0iJEhPTUUvLmxvY2FsL3NoYXJlL29wZW5jb2RlL2xvZy9vcGVuY29kZS5sb2ciClNPQ0tTPTQwMDAwCkhUVFA9NDAwMDEKRVNQRVJBPSIke1RVUktJQV9FU1BFUkE6LTEyfSIKRUdSRVNTPSJ3YXJwIgpQUk9YWV9VUkw9IiIKbWtkaXIgLXAgIiRTVEFURSIKIyBzaGVsbGNoZWNrIGRpc2FibGU9U0MxMDkwClsgLWYgIiRDT05GIiBdICYmIC4gIiRDT05GIgoKQzA9JCdcMDMzWzBtJzsgQj0kJ1wwMzNbMW0nOyBEPSQnXDAzM1syOzM3bScKQ1k9JCdcMDMzWzM4OzU7NDVtJzsgR1I9JCdcMDMzWzM4OzU7NDJtJzsgWUU9JCdcMDMzWzM4OzU7MjE0bSc7IFJEPSQnXDAzM1szODs1OzIwM20nCgojIGxpbWl0ZSBkbyBwbGFubyBncmF0dWl0bzogZ2lyYSBvIElQIGUgcmV0b21hClBBVF9HSVJBPSd1c2FnZSBsaW1pdHxvdXQgb2YgdXNhZ2V8aW5zdWZmaWNpZW50IGNyZWRpdHN8cGF5bWVudCByZXF1aXJlZHxxdW90YS4/ZXhjZWVkZWR8ZnJlZSB1c2FnZXx1c2VkIHRvZGF5fGZyZWUgbWVzc2FnZXN8c3Vic2NyaWJlIHRvIG9wZW5jb2RlfGlwIChpcyApP2Jsb2NrZWR8YmxvY2tlZCBpcHw0MDMuKnJlZ2lvbnxyZWdpb24uKjQwM3xyYXRlIGxpbWl0fHJhdGVfbGltaXR8dG9vIG1hbnkgcmVxdWVzdHN8NDI5JwoKbG9nKCkgeyBwcmludGYgJyVzICVzXG4nICIkKGRhdGUgJyslRiAlVCcpIiAiJCoiID4+ICIkTE9HIjsgfQpzYWx2YXIoKSB7IHByaW50ZiAnRUdSRVNTPSVzXG5QUk9YWV9VUkw9JXNcbkVTUEVSQT0lc1xuJyAiJEVHUkVTUyIgIiRQUk9YWV9VUkwiICIkRVNQRVJBIiA+ICIkQ09ORiI7IH0KdGVtKCkgeyBjb21tYW5kIC12ICIkMSIgPi9kZXYvbnVsbCAyPiYxOyB9CnBvcnRhKCkgeyAoZXhlYyAzPD4vZGV2L3RjcC8xMjcuMC4wLjEvIiQxIikgMj4vZGV2L251bGwgJiYgeyBleGVjIDM8Ji0gMz4mLTsgcmV0dXJuIDA7IH07IHJldHVybiAxOyB9CnZpdm8oKSB7IHBncmVwIC1mICIkMSIgPi9kZXYvbnVsbCAyPiYxOyB9CgptYXRhcigpIHsKICAgIFsgLWYgIiRQSURGIiBdIHx8IHJldHVybiAwCiAgICB3aGlsZSByZWFkIC1yIHA7IGRvIFsgLW4gIiR7cDotfSIgXSAmJiBraWxsICIkcCIgMj4vZGV2L251bGw7IGRvbmUgPCAiJFBJREYiCiAgICA6ID4gIiRQSURGIgp9Cgp0b3Jfc3ViaXIoKSB7CiAgICB0ZW0gdG9yIHx8IHsgbG9nICJ0b3IgYXVzZW50ZSI7IHJldHVybiAxOyB9CiAgICB2aXZvICdedG9yIC1mIC9ldGMvdG9yL3RvcnJjJyB8fCB7IHRvciAtZiAvZXRjL3Rvci90b3JyYyA+L2Rldi9udWxsIDI+JjEgJiBlY2hvICQhID4+ICIkUElERiI7IH0KICAgIGZvciBfIGluICQoc2VxIDEgMjUpOyBkbyBwb3J0YSA5MDUwICYmIGJyZWFrOyBzbGVlcCAxOyBkb25lCiAgICBwb3J0YSA5MDUwIHx8IHsgbG9nICJ0b3IgbmFvIGFicml1IDkwNTAiOyByZXR1cm4gMTsgfQogICAgdGVtIHByaXZveHkgJiYgeyB2aXZvIHByaXZveHkgfHwgeyBwcml2b3h5IC9ldGMvcHJpdm94eS9jb25maWcgPi9kZXYvbnVsbCAyPiYxICYgZWNobyAkISA+PiAiJFBJREYiOyB9OyB9CiAgICBwa2lsbCAtZiAic29jYXQgVENQLUxJU1RFTjokU09DS1MiIDI+L2Rldi9udWxsCiAgICBzb2NhdCBUQ1AtTElTVEVOOiRTT0NLUyxmb3JrLHJldXNlYWRkciBUQ1A6MTI3LjAuMC4xOjkwNTAgPi9kZXYvbnVsbCAyPiYxICYgZWNobyAkISA+PiAiJFBJREYiCiAgICBzb2NhdCBUQ1AtTElTVEVOOiRIVFRQLGZvcmsscmV1c2VhZGRyIFRDUDoxMjcuMC4wLjE6ODExOCA+L2Rldi9udWxsIDI+JjEgJiBlY2hvICQhID4+ICIkUElERiIKICAgIHNsZWVwIDEKICAgIGxvZyAidG9yIHByb250byIKfQoKdG9yX2dpcmFyKCkgewogICAgbG9jYWwgY2s9L3Zhci9saWIvdG9yL2NvbnRyb2xfYXV0aF9jb29raWUKICAgIFsgLXIgIiRjayIgXSB8fCB7IGxvZyAic2VtIGNvb2tpZSBkbyB0b3IiOyByZXR1cm4gMzsgfQogICAgcHl0aG9uMyAtICIkY2siIDw8J1BZJyAyPi9kZXYvbnVsbCB8fCByZXR1cm4gMwppbXBvcnQgc29ja2V0LCBzeXMsIGJpbmFzY2lpCmMgPSBvcGVuKHN5cy5hcmd2WzFdLCAncmInKS5yZWFkKCkKcyA9IHNvY2tldC5jcmVhdGVfY29ubmVjdGlvbigoIjEyNy4wLjAuMSIsIDkwNTEpLCB0aW1lb3V0PTgpCnMuc2VuZGFsbChiJ0FVVEhFTlRJQ0FURSAnICsgYmluYXNjaWkuaGV4bGlmeShjKSArIGInXHJcbicpCmlmIG5vdCBzLnJlY3YoMjU2KS5zdGFydHN3aXRoKGInMjUwJyk6IHN5cy5leGl0KDMpCnMuc2VuZGFsbChiJ1NJR05BTCBORVdOWU1cclxuJykKc3lzLmV4aXQoMCBpZiBzLnJlY3YoMjU2KS5zdGFydHN3aXRoKGInMjUwJykgZWxzZSAzKQpQWQp9Cgp3YXJwX3N1YmlyKCkgewogICAgdGVtIHdnY2YgJiYgdGVtIHdpcmVwcm94eSB8fCB7IGxvZyAid2FycCBpbmNvbXBsZXRvIjsgcmV0dXJuIDE7IH0KICAgIGxvY2FsIGQ9IiRTVEFURS93YXJwIgogICAgbWtkaXIgLXAgIiRkIgogICAgKCBjZCAiJGQiIHx8IGV4aXQgMQogICAgICBbIC1mIHdnY2YtYWNjb3VudC50b21sIF0gfHwgdGltZW91dCAyMCB3Z2NmIHJlZ2lzdGVyIC0tYWNjZXB0LXRvcyA+L2Rldi9udWxsIDI+JjEKICAgICAgWyAtZiB3Z2NmLWFjY291bnQudG9tbCBdIHx8IGV4aXQgMQogICAgICB3Z2NmIGdlbmVyYXRlID4vZGV2L251bGwgMj4mMQogICAgICBbIC1mIHdnY2YtcHJvZmlsZS5jb25mIF0gfHwgZXhpdCAxCiAgICAgIGF3ayAtdiBwPSIkU09DS1MiICcKICAgICAgICAgIEJFR0lOIHsgcHJpbnQgIltJbnRlcmZhY2VdIiB9CiAgICAgICAgICAvXihQcml2YXRlS2V5fEFkZHJlc3N8RE5TfE1UVXxQdWJsaWNLZXl8RW5kcG9pbnQpLyB7IHByaW50OyBuZXh0IH0KICAgICAgICAgIEVORCB7IHByaW50ICIiOyBwcmludCAiW1NvY2tzNV0iOyBwcmludCAiQmluZEFkZHJlc3MgPSAxMjcuMC4wLjE6IiBwIH0KICAgICAgJyB3Z2NmLXByb2ZpbGUuY29uZiA+IHdpcmVwcm94eS5jb25mICkgfHwgeyBsb2cgIndhcnA6IHBlcmZpbCBmYWxob3UiOyByZXR1cm4gMTsgfQogICAgcGtpbGwgLWYgIndpcmVwcm94eSAtYyIgMj4vZGV2L251bGwKICAgIHdpcmVwcm94eSAtYyAiJGQvd2lyZXByb3h5LmNvbmYiID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIgogICAgZm9yIF8gaW4gJChzZXEgMSAxMik7IGRvIHBvcnRhICIkU09DS1MiICYmIGJyZWFrOyBzbGVlcCAxOyBkb25lCiAgICBwb3J0YSAiJFNPQ0tTIiB8fCB7IGxvZyAid2lyZXByb3h5IG5hbyBhYnJpdSI7IHJldHVybiAxOyB9CiAgICBwa2lsbCAtZiAic29jYXQgVENQLUxJU1RFTjokSFRUUCIgMj4vZGV2L251bGwKICAgIHNvY2F0IFRDUC1MSVNURU46JEhUVFAsZm9yayxyZXVzZWFkZHIgVENQOjEyNy4wLjAuMTokU09DS1MgPi9kZXYvbnVsbCAyPiYxICYgZWNobyAkISA+PiAiJFBJREYiCiAgICBzbGVlcCAxCiAgICBsb2cgIndhcnAgcHJvbnRvIgp9Cgp3YXJwX2dpcmFyKCkgewogICAgcm0gLWYgIiRTVEFURS93YXJwL3dnY2YtYWNjb3VudC50b21sIiAiJFNUQVRFL3dhcnAvd2djZi1wcm9maWxlLmNvbmYiCiAgICBwa2lsbCAtZiAid2lyZXByb3h5IC1jIiAyPi9kZXYvbnVsbAogICAgc2xlZXAgMgogICAgd2FycF9zdWJpcgp9CgpzdWJpcigpIHsKICAgIG1hdGFyCiAgICBjYXNlICIkRUdSRVNTIiBpbgogICAgICAgIHRvcikgIHRvcl9zdWJpciA7OwogICAgICAgIHdhcnApIHdhcnBfc3ViaXIgfHwgeyBsb2cgIndhcnAgZmFsaG91LCBjYWluZG8gcGFyYSB0b3IiOyBFR1JFU1M9dG9yOyBzYWx2YXI7IHRvcl9zdWJpcjsgfSA7OwogICAgICAgICopIDogOzsKICAgIGVzYWMKICAgIGV4cG9ydGFyCn0KCmdpcmFyKCkgewogICAgY2FzZSAiJEVHUkVTUyIgaW4KICAgICAgICB3YXJwKSB3YXJwX2dpcmFyIHx8IHsgbG9nICJ3YXJwIGZhbGhvdSBubyBnaXJvLCBjYWluZG8gcGFyYSB0b3IiOyBFR1JFU1M9dG9yOyBzYWx2YXI7IHRvcl9zdWJpcjsgfSA7OwogICAgICAgIHRvcikgIHRvcl9naXJhciA7OwogICAgICAgICopICAgIGxvZyAic2VtIHJvdGFjYW8gZW0gJEVHUkVTUyIgOzsKICAgIGVzYWMKICAgIGV4cG9ydGFyCn0KCmV4cG9ydGFyKCkgewogICAgY2FzZSAiJEVHUkVTUyIgaW4KICAgICAgICB3YXJwfHRvcikKICAgICAgICAgICAgY2F0ID4gIiRFTlZGIiA8PEVPRgpleHBvcnQgQUxMX1BST1hZPSJzb2NrczU6Ly8xMjcuMC4wLjE6JFNPQ0tTIgpleHBvcnQgYWxsX3Byb3h5PSJzb2NrczU6Ly8xMjcuMC4wLjE6JFNPQ0tTIgpleHBvcnQgSFRUUF9QUk9YWT0iaHR0cDovLzEyNy4wLjAuMTokSFRUUCIKZXhwb3J0IEhUVFBTX1BST1hZPSJodHRwOi8vMTI3LjAuMC4xOiRIVFRQIgpleHBvcnQgTk9fUFJPWFk9IjEyNy4wLjAuMSxsb2NhbGhvc3QiCkVPRgogICAgICAgICAgICA7OwogICAgICAgIHByb3h5KQogICAgICAgICAgICBjYXQgPiAiJEVOVkYiIDw8RU9GCmV4cG9ydCBBTExfUFJPWFk9IiRQUk9YWV9VUkwiCmV4cG9ydCBhbGxfcHJveHk9IiRQUk9YWV9VUkwiCmV4cG9ydCBIVFRQX1BST1hZPSIkUFJPWFlfVVJMIgpleHBvcnQgSFRUUFNfUFJPWFk9IiRQUk9YWV9VUkwiCkVPRgogICAgICAgICAgICA7OwogICAgICAgICopIDogPiAiJEVOVkYiIDs7CiAgICBlc2FjCiAgICAjIHNoZWxsY2hlY2sgZGlzYWJsZT1TQzEwOTAKICAgIC4gIiRFTlZGIgp9CgojIHZpZ2lhIG8gbG9nIGRvIG9wZW5jb2RlLCBuYW8gYSB0ZWxhOiBzZSBiYXRlciBsaW1pdGUsIG1hcmNhIHJldG9tYWRhIGUgZGVycnViYSBhIFRVSQp2aWdpYV9sb2coKSB7CiAgICBsb2NhbCB1bHRpbW8gbiBub3ZhcwogICAgdWx0aW1vPSQod2MgLWwgPCAiJE9DTE9HIiAyPi9kZXYvbnVsbCB8fCBlY2hvIDApCiAgICB3aGlsZSBzbGVlcCAyOyBkbwogICAgICAgIFsgLWYgIiRTVEFURS9wYXJhciIgXSAmJiByZXR1cm4gMAogICAgICAgIG49JCh3YyAtbCA8ICIkT0NMT0ciIDI+L2Rldi9udWxsIHx8IGVjaG8gMCkKICAgICAgICBbICIkbiIgLWxlICIkdWx0aW1vIiBdICYmIGNvbnRpbnVlCiAgICAgICAgbm92YXM9JCh0YWlsIC1uICQoKG4gLSB1bHRpbW8pKSAiJE9DTE9HIiAyPi9kZXYvbnVsbCkKICAgICAgICB1bHRpbW89JG4KICAgICAgICBpZiBwcmludGYgJyVzJyAiJG5vdmFzIiB8IGdyZXAgLXFpRSAiJFBBVF9HSVJBIjsgdGhlbgogICAgICAgICAgICBsb2cgImxpbWl0ZTogJChwcmludGYgJyVzJyAiJG5vdmFzIiB8IGdyZXAgLW9pRSAiJFBBVF9HSVJBIiB8IGhlYWQgLTEpIgogICAgICAgICAgICB0b3VjaCAiJFNUQVRFL3JldG9tYXIiCiAgICAgICAgICAgIGtpbGwgIiQoY2F0ICIkU1RBVEUvb2MucGlkIiAyPi9kZXYvbnVsbCkiIDI+L2Rldi9udWxsCiAgICAgICAgICAgIHJldHVybiAwCiAgICAgICAgZmkKICAgIGRvbmUKfQoKYWJyaXIoKSB7CiAgICBsb2NhbCBtb2RvPSIkezE6LWNvbnRpbnVhcn0iCiAgICBzdWJpcgogICAgaWYgISBjdXJsIC1mc1MgLW0gMTIgLS1zb2NrczUtaG9zdG5hbWUgIjEyNy4wLjAuMTokU09DS1MiIGh0dHBzOi8vYXBpLmlwaWZ5Lm9yZyA+L2Rldi9udWxsIDI+JjE7IHRoZW4KICAgICAgICBsb2cgInNhaWRhICRFR1JFU1Mgc2VtIHJlc3Bvc3RhIgogICAgICAgIGlmIFsgIiRFR1JFU1MiICE9IHRvciBdOyB0aGVuCiAgICAgICAgICAgIEVHUkVTUz10b3I7IHNhbHZhcjsgc3ViaXIKICAgICAgICAgICAgY3VybCAtZnNTIC1tIDEyIC0tc29ja3M1LWhvc3RuYW1lICIxMjcuMC4wLjE6JFNPQ0tTIiBodHRwczovL2FwaS5pcGlmeS5vcmcgPi9kZXYvbnVsbCAyPiYxIFwKICAgICAgICAgICAgICAgIHx8IHsgbG9nICJ0b3IgdGFtYmVtIHNlbSByZXNwb3N0YSDigJQgYWJyaW5kbyBkaXJldG8iOyBFR1JFU1M9b2ZmOyBzYWx2YXI7IGV4cG9ydGFyOyB9CiAgICAgICAgZmkKICAgIGZpCiAgICBybSAtZiAiJFNUQVRFL3BhcmFyIgogICAgbG9jYWwgYXJncz0oKQogICAgWyAiJG1vZG8iID0gbm92byBdIHx8IGFyZ3M9KC1jKQogICAgd2hpbGUgdHJ1ZTsgZG8KICAgICAgICBybSAtZiAiJFNUQVRFL3JldG9tYXIiCiAgICAgICAgb3BlbmNvZGUgIiR7YXJnc1tAXX0iICYKICAgICAgICBlY2hvICQhID4gIiRTVEFURS9vYy5waWQiCiAgICAgICAgdmlnaWFfbG9nICYKICAgICAgICBsb2NhbCB2Zz0kIQogICAgICAgIHdhaXQgIiQoY2F0ICIkU1RBVEUvb2MucGlkIikiCiAgICAgICAga2lsbCAiJHZnIiAyPi9kZXYvbnVsbAogICAgICAgIGlmIFsgLWYgIiRTVEFURS9yZXRvbWFyIiBdOyB0aGVuCiAgICAgICAgICAgIGdpcmFyCiAgICAgICAgICAgIGxvZyAiZ2lyb3UgwrcgZXNwZXJhbmRvICR7RVNQRVJBfXMiCiAgICAgICAgICAgIHNsZWVwICIkRVNQRVJBIgogICAgICAgICAgICBhcmdzPSgtYyAtcCAiY29udGludWUiKQogICAgICAgICAgICBjb250aW51ZQogICAgICAgIGZpCiAgICAgICAgYnJlYWsKICAgIGRvbmUKICAgIHRvdWNoICIkU1RBVEUvcGFyYXIiCn0KCmVzdGFkbygpIHsKICAgIGxvY2FsIHQ9cGFyYWRvIHc9cGFyYWRvIHA9cGFyYWRvIGlwCiAgICB2aXZvICdedG9yIC1mIC9ldGMvdG9yL3RvcnJjJyAmJiB0PWF0aXZvCiAgICB2aXZvICd3aXJlcHJveHkgLWMnICYmIHc9YXRpdm8KICAgIHZpdm8gcHJpdm94eSAmJiBwPWF0aXZvCiAgICBpcD0kKGN1cmwgLWZzUyAtbSA4IC0tc29ja3M1LWhvc3RuYW1lICIxMjcuMC4wLjE6JFNPQ0tTIiBodHRwczovL2FwaS5pcGlmeS5vcmcgMj4vZGV2L251bGwpIFwKICAgICAgICB8fCBpcD0kKGN1cmwgLWZzUyAtbSA4IGh0dHBzOi8vYXBpLmlwaWZ5Lm9yZyAyPi9kZXYvbnVsbCkgfHwgaXA9Jz8nCiAgICBwcmludGYgJyAgZWdyZXNzICVzJXMlcyAgIHRvciAlcyAgIHdhcnAgJXMgICBwcml2b3h5ICVzXG4nICIkQ1kkQiIgIiRFR1JFU1MiICIkQzAiICIkdCIgIiR3IiAiJHAiCiAgICBwcmludGYgJyAgaXAgICAgICVzXG4nICIkaXAiCn0KCnZlcmlmaWNhcigpIHsKICAgIGxvY2FsIGZhbHRhPTAKICAgIHByaW50ZiAnXG4nCiAgICBmb3IgdCBpbiBvcGVuY29kZSBjdXJsIGpxIHNvY2F0IHRvciBwcml2b3h5IHdnY2Ygd2lyZXByb3h5IHB5dGhvbjM7IGRvCiAgICAgICAgaWYgdGVtICIkdCI7IHRoZW4KICAgICAgICAgICAgcHJpbnRmICcgICVz4pyTJXMgJS0xMHMgJXNcbicgIiRHUiIgIiRDMCIgIiR0IiAiJCgiJHQiIC0tdmVyc2lvbiAyPiYxIHwgaGVhZCAtMSB8IGN1dCAtYzEtNDYpIgogICAgICAgIGVsc2UKICAgICAgICAgICAgcHJpbnRmICcgICVz4pyXJXMgJS0xMHMgYXVzZW50ZVxuJyAiJFJEIiAiJEMwIiAiJHQiCiAgICAgICAgICAgIGZhbHRhPSQoKGZhbHRhKzEpKQogICAgICAgIGZpCiAgICBkb25lCiAgICBwcmludGYgJ1xuICBsb2cgZG8gb3BlbmNvZGU6ICVzXG4nICIkKFsgLWYgIiRPQ0xPRyIgXSAmJiBlY2hvIG9rIHx8IGVjaG8gJ2FpbmRhIG5hbyBleGlzdGUnKSIKICAgIHByaW50ZiAnXG4nCiAgICBpZiBbICIkZmFsdGEiIC1lcSAwIF07IHRoZW4gcHJpbnRmICcgICVzdHVkbyBubyBsdWdhciVzXG5cbicgIiRHUiIgIiRDMCI7IGVsc2UgcHJpbnRmICcgICVzJXMgYXVzZW50ZShzKSVzXG5cbicgIiRZRSIgIiRmYWx0YSIgIiRDMCI7IGZpCn0KCmNhc2UgIiR7MTotYWJyaXJ9IiBpbgogICAgYWJyaXJ8IiIpIGFicmlyIGNvbnRpbnVhciA7OwogICAgbm92bykgYWJyaXIgbm92byA7OwogICAgX192aWdpYSkgdmlnaWFfbG9nIDs7CiAgICBuZXQpCiAgICAgICAgY2FzZSAiJHsyOi19IiBpbgogICAgICAgICAgICB3YXJwfHRvcnxvZmZ8cHJveHkpCiAgICAgICAgICAgICAgICBFR1JFU1M9IiQyIgogICAgICAgICAgICAgICAgaWYgWyAiJDIiID0gcHJveHkgXSAmJiBbIC1uICIkezM6LX0iIF07IHRoZW4gUFJPWFlfVVJMPSIkMyI7IGZpCiAgICAgICAgICAgICAgICBzYWx2YXI7IHN1YmlyCiAgICAgICAgICAgICAgICBwcmludGYgJ2VncmVzczogJXNcbicgIiRFR1JFU1MiOyBlc3RhZG8gOzsKICAgICAgICAgICAgKikgcHJpbnRmICd1c286IHR1cmtpYSBuZXQgd2FycHx0b3J8cHJveHkgPHVybD58b2ZmXG4nIDs7CiAgICAgICAgZXNhYyA7OwogICAgcm90YXRlKSBnaXJhcjsgcHJpbnRmICdnaXJvdSDCtyBlZ3Jlc3MgJXNcbicgIiRFR1JFU1MiIDs7CiAgICBzdGF0dXMpIGVzdGFkbyA7OwogICAgdmVyaWZ5fHZlcmlmaWNhcikgdmVyaWZpY2FyIDs7CiAgICBsb2cpIHRhaWwgLW4gNDAgIiRMT0ciIDI+L2Rldi9udWxsIHx8IGVjaG8gInNlbSBsb2ciIDs7CiAgICBzdG9wKQogICAgICAgIHRvdWNoICIkU1RBVEUvcGFyYXIiCiAgICAgICAgWyAtZiAiJFNUQVRFL29jLnBpZCIgXSAmJiBraWxsICIkKGNhdCAiJFNUQVRFL29jLnBpZCIpIiAyPi9kZXYvbnVsbAogICAgICAgIG1hdGFyOyBwa2lsbCAtZiAnd2lyZXByb3h5IC1jJyAyPi9kZXYvbnVsbAogICAgICAgIGVjaG8gcGFyYWRvIDs7CiAgICBlc3BlcmEpCiAgICAgICAgY2FzZSAiJHsyOi19IiBpbgogICAgICAgICAgICAnJ3wqWyEwLTldKikgcHJpbnRmICd1c286IHR1cmtpYSBlc3BlcmEgPHNlZ3VuZG9zPlxuJyA7OwogICAgICAgICAgICAqKSBFU1BFUkE9IiQyIjsgc2FsdmFyOyBwcmludGYgJ2VzcGVyYTogJXNzXG4nICIkRVNQRVJBIiA7OwogICAgICAgIGVzYWMgOzsKICAgIGFqdWRhfGhlbHB8LWh8LS1oZWxwKQogICAgICAgIGNhdCA8PCdUWFQnCnR1cmtpYSDigJQgb3BlbmNvZGUgaW5maW5pdG8KCiAgdHVya2lhICAgICAgICAgICAgICAgICBhYnJlIG8gb3BlbmNvZGUgKHJldG9tYSBhIHVsdGltYSBjb252ZXJzYSkKICB0dXJraWEgbm92byAgICAgICAgICAgIGNvbWVjYSBjb252ZXJzYSBub3ZhCiAgdHVya2lhIG5ldCB3YXJwfHRvcnxvZmZ8cHJveHkgPHVybD4KICB0dXJraWEgcm90YXRlICAgICAgICAgIGdpcmEgbyBJUCBhZ29yYQogIHR1cmtpYSBlc3BlcmEgMTIgICAgICAgc2VndW5kb3MgZGUgZXNwZXJhIGFudGVzIGRlIHJldG9tYXIKICB0dXJraWEgc3RhdHVzICAgICAgICAgIHJvdGFzIGUgSVAgYXR1YWwKICB0dXJraWEgdmVyaWZ5ICAgICAgICAgIGNvbmZlcmUgYXMgZmVycmFtZW50YXMKICB0dXJraWEgbG9nICAgICAgICAgICAgIG8gcXVlIG8gdmlnaWEgdml1CiAgdHVya2lhIHN0b3AgICAgICAgICAgICBmZWNoYSB0dWRvCgpzZW0gdG11eDogbyBvcGVuY29kZSByb2RhIGRpcmV0byBubyBzZXUgdGVybWluYWwuCm8gdmlnaWEgbGUgfi8ubG9jYWwvc2hhcmUvb3BlbmNvZGUvbG9nL29wZW5jb2RlLmxvZzsgcXVhbmRvIG8gcGxhbm8gYmF0ZQpvIGxpbWl0ZSwgZWxlIGdpcmEgbyBJUCBlIHJlYWJyZSBjb206IG9wZW5jb2RlIC1jIC1wIGNvbnRpbnVlClRYVAogICAgICAgIDs7CiAgICAqKSBwcmludGYgJ2NvbWFuZG8gZGVzY29uaGVjaWRvOiAlcyAodHVya2lhIGFqdWRhKVxuJyAiJDEiIDs7CmVzYWMK"

step_turkia() {
    cat > /usr/local/bin/turkia <<'TURKIA_EOF'
#!/usr/bin/env bash
# turkia 3.0 · abre o opencode direto (sem tmux), warp no fundo, retomada pelo log
set -uo pipefail

VER="3.0.0"
STATE="${TURKIA_STATE:-$HOME/.config/turkia}"
CONF="$STATE/config.env"
LOG="$STATE/turkia.log"
PIDF="$STATE/pids"
ENVF="$STATE/env"
OCLOG="$HOME/.local/share/opencode/log/opencode.log"
SOCKS=40000
HTTP=40001
ESPERA="${TURKIA_ESPERA:-12}"
EGRESS="warp"
PROXY_URL=""
mkdir -p "$STATE"
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF"

C0=$'\033[0m'; B=$'\033[1m'; D=$'\033[2;37m'
CY=$'\033[38;5;45m'; GR=$'\033[38;5;42m'; YE=$'\033[38;5;214m'; RD=$'\033[38;5;203m'

# limite do plano gratuito: gira o IP e retoma
PAT_GIRA='usage limit|out of usage|insufficient credits|payment required|quota.?exceeded|free usage|used today|free messages|subscribe to opencode|ip (is )?blocked|blocked ip|403.*region|region.*403|rate limit|rate_limit|too many requests|429'

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
salvar() { printf 'EGRESS=%s\nPROXY_URL=%s\nESPERA=%s\n' "$EGRESS" "$PROXY_URL" "$ESPERA" > "$CONF"; }
tem() { command -v "$1" >/dev/null 2>&1; }
porta() { (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && { exec 3<&- 3>&-; return 0; }; return 1; }
vivo() { pgrep -f "$1" >/dev/null 2>&1; }

matar() {
    [ -f "$PIDF" ] || return 0
    while read -r p; do [ -n "${p:-}" ] && kill "$p" 2>/dev/null; done < "$PIDF"
    : > "$PIDF"
}

tor_subir() {
    tem tor || { log "tor ausente"; return 1; }
    vivo '^tor -f /etc/tor/torrc' || { tor -f /etc/tor/torrc >/dev/null 2>&1 & echo $! >> "$PIDF"; }
    for _ in $(seq 1 25); do porta 9050 && break; sleep 1; done
    porta 9050 || { log "tor nao abriu 9050"; return 1; }
    tem privoxy && { vivo privoxy || { privoxy /etc/privoxy/config >/dev/null 2>&1 & echo $! >> "$PIDF"; }; }
    pkill -f "socat TCP-LISTEN:$SOCKS" 2>/dev/null
    socat TCP-LISTEN:$SOCKS,fork,reuseaddr TCP:127.0.0.1:9050 >/dev/null 2>&1 & echo $! >> "$PIDF"
    socat TCP-LISTEN:$HTTP,fork,reuseaddr TCP:127.0.0.1:8118 >/dev/null 2>&1 & echo $! >> "$PIDF"
    sleep 1
    log "tor pronto"
}

tor_girar() {
    local ck=/var/lib/tor/control_auth_cookie
    [ -r "$ck" ] || { log "sem cookie do tor"; return 3; }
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
    tem wgcf && tem wireproxy || { log "warp incompleto"; return 1; }
    local d="$STATE/warp"
    mkdir -p "$d"
    ( cd "$d" || exit 1
      [ -f wgcf-account.toml ] || timeout 20 wgcf register --accept-tos >/dev/null 2>&1
      [ -f wgcf-account.toml ] || exit 1
      wgcf generate >/dev/null 2>&1
      [ -f wgcf-profile.conf ] || exit 1
      awk -v p="$SOCKS" '
          BEGIN { print "[Interface]" }
          /^(PrivateKey|Address|DNS|MTU|PublicKey|Endpoint)/ { print; next }
          END { print ""; print "[Socks5]"; print "BindAddress = 127.0.0.1:" p }
      ' wgcf-profile.conf > wireproxy.conf ) || { log "warp: perfil falhou"; return 1; }
    pkill -f "wireproxy -c" 2>/dev/null
    wireproxy -c "$d/wireproxy.conf" >/dev/null 2>&1 & echo $! >> "$PIDF"
    for _ in $(seq 1 12); do porta "$SOCKS" && break; sleep 1; done
    porta "$SOCKS" || { log "wireproxy nao abriu"; return 1; }
    pkill -f "socat TCP-LISTEN:$HTTP" 2>/dev/null
    socat TCP-LISTEN:$HTTP,fork,reuseaddr TCP:127.0.0.1:$SOCKS >/dev/null 2>&1 & echo $! >> "$PIDF"
    sleep 1
    log "warp pronto"
}

warp_girar() {
    rm -f "$STATE/warp/wgcf-account.toml" "$STATE/warp/wgcf-profile.conf"
    pkill -f "wireproxy -c" 2>/dev/null
    sleep 2
    warp_subir
}

subir() {
    matar
    case "$EGRESS" in
        tor)  tor_subir ;;
        warp) warp_subir || { log "warp falhou, caindo para tor"; EGRESS=tor; salvar; tor_subir; } ;;
        *) : ;;
    esac
    exportar
}

girar() {
    case "$EGRESS" in
        warp) warp_girar || { log "warp falhou no giro, caindo para tor"; EGRESS=tor; salvar; tor_subir; } ;;
        tor)  tor_girar ;;
        *)    log "sem rotacao em $EGRESS" ;;
    esac
    exportar
}

exportar() {
    case "$EGRESS" in
        warp|tor)
            cat > "$ENVF" <<EOF
export ALL_PROXY="socks5://127.0.0.1:$SOCKS"
export all_proxy="socks5://127.0.0.1:$SOCKS"
export HTTP_PROXY="http://127.0.0.1:$HTTP"
export HTTPS_PROXY="http://127.0.0.1:$HTTP"
export NO_PROXY="127.0.0.1,localhost"
EOF
            ;;
        proxy)
            cat > "$ENVF" <<EOF
export ALL_PROXY="$PROXY_URL"
export all_proxy="$PROXY_URL"
export HTTP_PROXY="$PROXY_URL"
export HTTPS_PROXY="$PROXY_URL"
EOF
            ;;
        *) : > "$ENVF" ;;
    esac
    # shellcheck disable=SC1090
    . "$ENVF"
}

# vigia o log do opencode, nao a tela: se bater limite, marca retomada e derruba a TUI
vigia_log() {
    local ultimo n novas
    ultimo=$(wc -l < "$OCLOG" 2>/dev/null || echo 0)
    while sleep 2; do
        [ -f "$STATE/parar" ] && return 0
        n=$(wc -l < "$OCLOG" 2>/dev/null || echo 0)
        [ "$n" -le "$ultimo" ] && continue
        novas=$(tail -n $((n - ultimo)) "$OCLOG" 2>/dev/null)
        ultimo=$n
        if printf '%s' "$novas" | grep -qiE "$PAT_GIRA"; then
            log "limite: $(printf '%s' "$novas" | grep -oiE "$PAT_GIRA" | head -1)"
            touch "$STATE/retomar"
            kill "$(cat "$STATE/oc.pid" 2>/dev/null)" 2>/dev/null
            return 0
        fi
    done
}

abrir() {
    local modo="${1:-continuar}"
    subir
    if ! curl -fsS -m 12 --socks5-hostname "127.0.0.1:$SOCKS" https://api.ipify.org >/dev/null 2>&1; then
        log "saida $EGRESS sem resposta"
        if [ "$EGRESS" != tor ]; then
            EGRESS=tor; salvar; subir
            curl -fsS -m 12 --socks5-hostname "127.0.0.1:$SOCKS" https://api.ipify.org >/dev/null 2>&1 \
                || { log "tor tambem sem resposta — abrindo direto"; EGRESS=off; salvar; exportar; }
        fi
    fi
    rm -f "$STATE/parar"
    local args=()
    [ "$modo" = novo ] || args=(-c)
    while true; do
        rm -f "$STATE/retomar"
        opencode "${args[@]}" &
        echo $! > "$STATE/oc.pid"
        vigia_log &
        local vg=$!
        wait "$(cat "$STATE/oc.pid")"
        kill "$vg" 2>/dev/null
        if [ -f "$STATE/retomar" ]; then
            girar
            log "girou · esperando ${ESPERA}s"
            sleep "$ESPERA"
            args=(-c -p "continue")
            continue
        fi
        break
    done
    touch "$STATE/parar"
}

estado() {
    local t=parado w=parado p=parado ip
    vivo '^tor -f /etc/tor/torrc' && t=ativo
    vivo 'wireproxy -c' && w=ativo
    vivo privoxy && p=ativo
    ip=$(curl -fsS -m 8 --socks5-hostname "127.0.0.1:$SOCKS" https://api.ipify.org 2>/dev/null) \
        || ip=$(curl -fsS -m 8 https://api.ipify.org 2>/dev/null) || ip='?'
    printf '  egress %s%s%s   tor %s   warp %s   privoxy %s\n' "$CY$B" "$EGRESS" "$C0" "$t" "$w" "$p"
    printf '  ip     %s\n' "$ip"
}

verificar() {
    local falta=0
    printf '\n'
    for t in opencode curl jq socat tor privoxy wgcf wireproxy python3; do
        if tem "$t"; then
            printf '  %s✓%s %-10s %s\n' "$GR" "$C0" "$t" "$("$t" --version 2>&1 | head -1 | cut -c1-46)"
        else
            printf '  %s✗%s %-10s ausente\n' "$RD" "$C0" "$t"
            falta=$((falta+1))
        fi
    done
    printf '\n  log do opencode: %s\n' "$([ -f "$OCLOG" ] && echo ok || echo 'ainda nao existe')"
    printf '\n'
    if [ "$falta" -eq 0 ]; then printf '  %studo no lugar%s\n\n' "$GR" "$C0"; else printf '  %s%s ausente(s)%s\n\n' "$YE" "$falta" "$C0"; fi
}

case "${1:-abrir}" in
    abrir|"") abrir continuar ;;
    novo) abrir novo ;;
    __vigia) vigia_log ;;
    net)
        case "${2:-}" in
            warp|tor|off|proxy)
                EGRESS="$2"
                if [ "$2" = proxy ] && [ -n "${3:-}" ]; then PROXY_URL="$3"; fi
                salvar; subir
                printf 'egress: %s\n' "$EGRESS"; estado ;;
            *) printf 'uso: turkia net warp|tor|proxy <url>|off\n' ;;
        esac ;;
    rotate) girar; printf 'girou · egress %s\n' "$EGRESS" ;;
    status) estado ;;
    verify|verificar) verificar ;;
    log) tail -n 40 "$LOG" 2>/dev/null || echo "sem log" ;;
    stop)
        touch "$STATE/parar"
        [ -f "$STATE/oc.pid" ] && kill "$(cat "$STATE/oc.pid")" 2>/dev/null
        matar; pkill -f 'wireproxy -c' 2>/dev/null
        echo parado ;;
    espera)
        case "${2:-}" in
            ''|*[!0-9]*) printf 'uso: turkia espera <segundos>\n' ;;
            *) ESPERA="$2"; salvar; printf 'espera: %ss\n' "$ESPERA" ;;
        esac ;;
    ajuda|help|-h|--help)
        cat <<'TXT'
turkia — opencode infinito

  turkia                 abre o opencode (retoma a ultima conversa)
  turkia novo            comeca conversa nova
  turkia net warp|tor|off|proxy <url>
  turkia rotate          gira o IP agora
  turkia espera 12       segundos de espera antes de retomar
  turkia status          rotas e IP atual
  turkia verify          confere as ferramentas
  turkia log             o que o vigia viu
  turkia stop            fecha tudo

sem tmux: o opencode roda direto no seu terminal.
o vigia le ~/.local/share/opencode/log/opencode.log; quando o plano bate
o limite, ele gira o IP e reabre com: opencode -c -p continue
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
    for t in opencode tmux curl jq socat tor privoxy wgcf wireproxy node python3; do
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
etapa "pnpm" none 8 step_pnpm
etapa "opencode" count:^:6 16 step_opencode
etapa "tor e privoxy" none 4 step_tor
etapa "warp" warp 12 step_warp
etapa "preset de agente" none 2 step_preset
etapa "interface turkia" none 2 step_turkia
etapa "verificacao" count:^✓:12 14 step_verificar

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
