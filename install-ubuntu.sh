#!/usr/bin/env bash
# install-ubuntu.sh · roda DENTRO do ubuntu (proot) como root.
#   proot-distro login ubuntu
#   bash install-ubuntu.sh
# instala tudo, configura tor/warp e deixa o comando turkia.
set -uo pipefail

VER="2.0.0"
BUILD="20261127-b"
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
TURKIA_B64="IyEvdXNyL2Jpbi9lbnYgYmFzaAojIHR1cmtpYSAyLjAgwrcgYWJyZSBvIG9wZW5jb2RlIGRpcmV0bywgd2FycCBubyBmdW5kbywgcmV0b21hZGEgYXV0b23DoXRpY2Egbm8gbGltaXRlCnNldCAtdW8gcGlwZWZhaWwKClZFUj0iMi4wLjAiClNUQVRFPSIke1RVUktJQV9TVEFURTotJEhPTUUvLmNvbmZpZy90dXJraWF9IgpDT05GPSIkU1RBVEUvY29uZmlnLmVudiIKTE9HPSIkU1RBVEUvdHVya2lhLmxvZyIKUElERj0iJFNUQVRFL3BpZHMiCkVOVkY9IiRTVEFURS9lbnYiClNFU1NBTz0idHVya2lhIgpTT0NLUz00MDAwMApIVFRQPTQwMDAxCkVTUEVSQT0iJHtUVVJLSUFfRVNQRVJBOi0xMn0iCkVHUkVTUz0id2FycCIKUFJPWFlfVVJMPSIiCm1rZGlyIC1wICIkU1RBVEUiCiMgc2hlbGxjaGVjayBkaXNhYmxlPVNDMTA5MApbIC1mICIkQ09ORiIgXSAmJiAuICIkQ09ORiIKCkMwPSQnXDAzM1swbSc7IEI9JCdcMDMzWzFtJzsgRD0kJ1wwMzNbMjszN20nCkNZPSQnXDAzM1szODs1OzQ1bSc7IEdSPSQnXDAzM1szODs1OzQybSc7IFlFPSQnXDAzM1szODs1OzIxNG0nOyBSRD0kJ1wwMzNbMzg7NTsyMDNtJwoKIyBsaW1pdGUgZG8gcGxhbm8gZ3JhdHVpdG86IGdpcmEgbyBJUCBlIG1hbmRhIGNvbnRpbnVlClBBVF9HSVJBPSd1c2FnZSBsaW1pdHxvdXQgb2YgdXNhZ2V8aW5zdWZmaWNpZW50IGNyZWRpdHN8cGF5bWVudCByZXF1aXJlZHxxdW90YS4/ZXhjZWVkZWR8ZnJlZSB1c2FnZXx1c2VkIHRvZGF5fGZyZWUgbWVzc2FnZXN8c3Vic2NyaWJlIHRvIG9wZW5jb2RlfGlwIChpcyApP2Jsb2NrZWR8YmxvY2tlZCBpcHw0MDMuKnJlZ2lvbnxyZWdpb24uKjQwM3xyYXRlIGxpbWl0fHJhdGVfbGltaXR8dG9vIG1hbnkgcmVxdWVzdHN8c3RhdHVzKENvZGUpP1s9OiBdKjQyOXxIVFRQIDQyOScKUEFUX1JFREU9J3NzbCBoYW5kc2hha2UgZmFpbGVkfG5ldF9lcnJvciAtWzAtOV0rfEVDT05OUkVGVVNFRHxFVElNRURPVVR8RU5PVEZPVU5EfHByb3h5IGNvbm5lY3R8Y29ubmVjdGlvbiByZWZ1c2VkJwpQQVRfTkFPPSdjb21wYWN0aW9ufGNvbnRleHQgbGVuZ3RoIGV4Y2VlZGVkfG1heGltdW0gY29udGV4dHxtb2RlbCBub3QgZm91bmR8aW52YWxpZCBtb2RlbHxjb250ZW50IHBvbGljeXxjb250ZW50X3BvbGljeScKCmxvZygpIHsgcHJpbnRmICclcyAlc1xuJyAiJChkYXRlICcrJUYgJVQnKSIgIiQqIiA+PiAiJExPRyI7IH0Kc2FsdmFyKCkgeyBwcmludGYgJ0VHUkVTUz0lc1xuUFJPWFlfVVJMPSVzXG5FU1BFUkE9JXNcbicgIiRFR1JFU1MiICIkUFJPWFlfVVJMIiAiJEVTUEVSQSIgPiAiJENPTkYiOyB9CnRlbSgpIHsgY29tbWFuZCAtdiAiJDEiID4vZGV2L251bGwgMj4mMTsgfQpwb3J0YSgpIHsgKGV4ZWMgMzw+L2Rldi90Y3AvMTI3LjAuMC4xLyIkMSIpIDI+L2Rldi9udWxsICYmIHsgZXhlYyAzPCYtIDM+Ji07IHJldHVybiAwOyB9OyByZXR1cm4gMTsgfQp2aXZvKCkgeyBwZ3JlcCAtZiAiJDEiID4vZGV2L251bGwgMj4mMTsgfQoKbWF0YXIoKSB7CiAgICBbIC1mICIkUElERiIgXSB8fCByZXR1cm4gMAogICAgd2hpbGUgcmVhZCAtciBwOyBkbyBbIC1uICIke3A6LX0iIF0gJiYga2lsbCAiJHAiIDI+L2Rldi9udWxsOyBkb25lIDwgIiRQSURGIgogICAgOiA+ICIkUElERiIKfQoKdG9yX3N1YmlyKCkgewogICAgdGVtIHRvciB8fCB7IGxvZyAidG9yIGF1c2VudGUiOyByZXR1cm4gMTsgfQogICAgdml2byAnXnRvciAtZiAvZXRjL3Rvci90b3JyYycgfHwgeyB0b3IgLWYgL2V0Yy90b3IvdG9ycmMgPi9kZXYvbnVsbCAyPiYxICYgZWNobyAkISA+PiAiJFBJREYiOyB9CiAgICBmb3IgXyBpbiAkKHNlcSAxIDI1KTsgZG8gcG9ydGEgOTA1MCAmJiBicmVhazsgc2xlZXAgMTsgZG9uZQogICAgcG9ydGEgOTA1MCB8fCB7IGxvZyAidG9yIG5hbyBhYnJpdSA5MDUwIjsgcmV0dXJuIDE7IH0KICAgIHRlbSBwcml2b3h5ICYmIHsgdml2byBwcml2b3h5IHx8IHsgcHJpdm94eSAvZXRjL3ByaXZveHkvY29uZmlnID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIjsgfTsgfQogICAgcGtpbGwgLWYgInNvY2F0IFRDUC1MSVNURU46JFNPQ0tTIiAyPi9kZXYvbnVsbAogICAgc29jYXQgVENQLUxJU1RFTjokU09DS1MsZm9yayxyZXVzZWFkZHIgVENQOjEyNy4wLjAuMTo5MDUwID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIgogICAgc29jYXQgVENQLUxJU1RFTjokSFRUUCxmb3JrLHJldXNlYWRkciBUQ1A6MTI3LjAuMC4xOjgxMTggPi9kZXYvbnVsbCAyPiYxICYgZWNobyAkISA+PiAiJFBJREYiCiAgICBzbGVlcCAxCiAgICBsb2cgInRvciBwcm9udG8iCn0KCnRvcl9naXJhcigpIHsKICAgIGxvY2FsIGNrPS92YXIvbGliL3Rvci9jb250cm9sX2F1dGhfY29va2llCiAgICBbIC1yICIkY2siIF0gfHwgeyBsb2cgInNlbSBjb29raWUgZG8gdG9yIjsgcmV0dXJuIDM7IH0KICAgIHB5dGhvbjMgLSAiJGNrIiA8PCdQWScgMj4vZGV2L251bGwgfHwgcmV0dXJuIDMKaW1wb3J0IHNvY2tldCwgc3lzLCBiaW5hc2NpaQpjID0gb3BlbihzeXMuYXJndlsxXSwgJ3JiJykucmVhZCgpCnMgPSBzb2NrZXQuY3JlYXRlX2Nvbm5lY3Rpb24oKCIxMjcuMC4wLjEiLCA5MDUxKSwgdGltZW91dD04KQpzLnNlbmRhbGwoYidBVVRIRU5USUNBVEUgJyArIGJpbmFzY2lpLmhleGxpZnkoYykgKyBiJ1xyXG4nKQppZiBub3Qgcy5yZWN2KDI1Nikuc3RhcnRzd2l0aChiJzI1MCcpOiBzeXMuZXhpdCgzKQpzLnNlbmRhbGwoYidTSUdOQUwgTkVXTllNXHJcbicpCnN5cy5leGl0KDAgaWYgcy5yZWN2KDI1Nikuc3RhcnRzd2l0aChiJzI1MCcpIGVsc2UgMykKUFkKfQoKd2FycF9zdWJpcigpIHsKICAgIHRlbSB3Z2NmICYmIHRlbSB3aXJlcHJveHkgfHwgeyBsb2cgIndhcnAgaW5jb21wbGV0byI7IHJldHVybiAxOyB9CiAgICBsb2NhbCBkPSIkU1RBVEUvd2FycCIKICAgIG1rZGlyIC1wICIkZCIKICAgICggY2QgIiRkIiB8fCBleGl0IDEKICAgICAgWyAtZiB3Z2NmLWFjY291bnQudG9tbCBdIHx8IHRpbWVvdXQgMjAgd2djZiByZWdpc3RlciAtLWFjY2VwdC10b3MgPi9kZXYvbnVsbCAyPiYxCiAgICAgIFsgLWYgd2djZi1hY2NvdW50LnRvbWwgXSB8fCBleGl0IDEKICAgICAgd2djZiBnZW5lcmF0ZSA+L2Rldi9udWxsIDI+JjEKICAgICAgWyAtZiB3Z2NmLXByb2ZpbGUuY29uZiBdIHx8IGV4aXQgMQogICAgICBhd2sgLXYgcD0iJFNPQ0tTIiAnCiAgICAgICAgICBCRUdJTiB7IHByaW50ICJbSW50ZXJmYWNlXSIgfQogICAgICAgICAgL14oUHJpdmF0ZUtleXxBZGRyZXNzfEROU3xNVFV8UHVibGljS2V5fEVuZHBvaW50KS8geyBwcmludDsgbmV4dCB9CiAgICAgICAgICBFTkQgeyBwcmludCAiIjsgcHJpbnQgIltTb2NrczVdIjsgcHJpbnQgIkJpbmRBZGRyZXNzID0gMTI3LjAuMC4xOiIgcCB9CiAgICAgICcgd2djZi1wcm9maWxlLmNvbmYgPiB3aXJlcHJveHkuY29uZiApIHx8IHsgbG9nICJ3YXJwOiBwZXJmaWwgZmFsaG91IjsgcmV0dXJuIDE7IH0KICAgIHBraWxsIC1mICJ3aXJlcHJveHkgLWMiIDI+L2Rldi9udWxsCiAgICB3aXJlcHJveHkgLWMgIiRkL3dpcmVwcm94eS5jb25mIiA+L2Rldi9udWxsIDI+JjEgJiBlY2hvICQhID4+ICIkUElERiIKICAgIGZvciBfIGluICQoc2VxIDEgMTIpOyBkbyBwb3J0YSAiJFNPQ0tTIiAmJiBicmVhazsgc2xlZXAgMTsgZG9uZQogICAgcG9ydGEgIiRTT0NLUyIgfHwgeyBsb2cgIndpcmVwcm94eSBuYW8gYWJyaXUiOyByZXR1cm4gMTsgfQogICAgcGtpbGwgLWYgInNvY2F0IFRDUC1MSVNURU46JEhUVFAiIDI+L2Rldi9udWxsCiAgICBzb2NhdCBUQ1AtTElTVEVOOiRIVFRQLGZvcmsscmV1c2VhZGRyIFRDUDoxMjcuMC4wLjE6JFNPQ0tTID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIgogICAgc2xlZXAgMQogICAgbG9nICJ3YXJwIHByb250byIKfQoKd2FycF9naXJhcigpIHsKICAgIHJtIC1mICIkU1RBVEUvd2FycC93Z2NmLWFjY291bnQudG9tbCIgIiRTVEFURS93YXJwL3dnY2YtcHJvZmlsZS5jb25mIgogICAgcGtpbGwgLWYgIndpcmVwcm94eSAtYyIgMj4vZGV2L251bGwKICAgIHNsZWVwIDIKICAgIHdhcnBfc3ViaXIKfQoKc3ViaXIoKSB7CiAgICBtYXRhcgogICAgY2FzZSAiJEVHUkVTUyIgaW4KICAgICAgICB0b3IpICB0b3Jfc3ViaXIgOzsKICAgICAgICB3YXJwKSB3YXJwX3N1YmlyIHx8IHsgbG9nICJ3YXJwIGZhbGhvdSwgY2FpbmRvIHBhcmEgdG9yIjsgRUdSRVNTPXRvcjsgc2FsdmFyOyB0b3Jfc3ViaXI7IH0gOzsKICAgICAgICAqKSA6IDs7CiAgICBlc2FjCiAgICBleHBvcnRhcgp9CgpnaXJhcigpIHsKICAgIGNhc2UgIiRFR1JFU1MiIGluCiAgICAgICAgd2FycCkgd2FycF9naXJhciB8fCB7IGxvZyAid2FycCBmYWxob3Ugbm8gZ2lybywgY2FpbmRvIHBhcmEgdG9yIjsgRUdSRVNTPXRvcjsgc2FsdmFyOyB0b3Jfc3ViaXI7IH0gOzsKICAgICAgICB0b3IpICB0b3JfZ2lyYXIgOzsKICAgICAgICAqKSAgICBsb2cgInNlbSByb3RhY2FvIGVtICRFR1JFU1MiIDs7CiAgICBlc2FjCiAgICBleHBvcnRhcgp9CgpleHBvcnRhcigpIHsKICAgIGNhc2UgIiRFR1JFU1MiIGluCiAgICAgICAgd2FycHx0b3IpCiAgICAgICAgICAgIGNhdCA+ICIkRU5WRiIgPDxFT0YKZXhwb3J0IEFMTF9QUk9YWT0ic29ja3M1Oi8vMTI3LjAuMC4xOiRTT0NLUyIKZXhwb3J0IGFsbF9wcm94eT0ic29ja3M1Oi8vMTI3LjAuMC4xOiRTT0NLUyIKZXhwb3J0IEhUVFBfUFJPWFk9Imh0dHA6Ly8xMjcuMC4wLjE6JEhUVFAiCmV4cG9ydCBIVFRQU19QUk9YWT0iaHR0cDovLzEyNy4wLjAuMTokSFRUUCIKZXhwb3J0IE5PX1BST1hZPSIxMjcuMC4wLjEsbG9jYWxob3N0IgpleHBvcnQgVEVSTT0ic2NyZWVuLTI1NmNvbG9yIgpleHBvcnQgVFVSS0lBX0VHUkVTUz0iJEVHUkVTUyIKRU9GCiAgICAgICAgICAgIDs7CiAgICAgICAgcHJveHkpCiAgICAgICAgICAgIGNhdCA+ICIkRU5WRiIgPDxFT0YKZXhwb3J0IEFMTF9QUk9YWT0iJFBST1hZX1VSTCIKZXhwb3J0IGFsbF9wcm94eT0iJFBST1hZX1VSTCIKZXhwb3J0IEhUVFBfUFJPWFk9IiRQUk9YWV9VUkwiCmV4cG9ydCBIVFRQU19QUk9YWT0iJFBST1hZX1VSTCIKZXhwb3J0IFRVUktJQV9FR1JFU1M9InByb3h5IgpFT0YKICAgICAgICAgICAgOzsKICAgICAgICAqKSBwcmludGYgJ2V4cG9ydCBUVVJLSUFfRUdSRVNTPSJvZmYiXG4nID4gIiRFTlZGIiA7OwogICAgZXNhYwp9CgphYnJpcigpIHsKICAgIGxvY2FsIGRpcj0iJHsxOi0kUFdEfSIKICAgIGlmIHRtdXggaGFzLXNlc3Npb24gLXQgIiRTRVNTQU8iIDI+L2Rldi9udWxsOyB0aGVuCiAgICAgICAgaWYgWyAiJChwYW5lX2NtZCkiID0gImJhc2giIF07IHRoZW4KICAgICAgICAgICAgdG11eCBzZW5kLWtleXMgLXQgIiRTRVNTQU8iOjAuMCAnb3BlbmNvZGUgLWMnIEVudGVyIDI+L2Rldi9udWxsCiAgICAgICAgICAgIGxvZyAib3BlbmNvZGUgbmFvIGVzdGF2YSBubyBwYW5lIOKAlCByZWFicmkgY29tIC1jIgogICAgICAgIGZpCiAgICAgICAgaW5pY2lhcl92aWdpYQogICAgICAgIGV4ZWMgdG11eCBhdHRhY2ggLXQgIiRTRVNTQU8iCiAgICBmaQogICAgc3ViaXIKICAgIGlmICEgY3VybCAtZnNTIC1tIDEyIC0tc29ja3M1LWhvc3RuYW1lICIxMjcuMC4wLjE6JFNPQ0tTIiBodHRwczovL2FwaS5pcGlmeS5vcmcgPi9kZXYvbnVsbCAyPiYxOyB0aGVuCiAgICAgICAgbG9nICJzYWlkYSAkRUdSRVNTIHNlbSByZXNwb3N0YSDigJQgdGVudGFuZG8gdG9yIgogICAgICAgIGlmIFsgIiRFR1JFU1MiICE9IHRvciBdOyB0aGVuIEVHUkVTUz10b3I7IHNhbHZhcjsgc3ViaXI7IGZpCiAgICBmaQogICAgdG11eCBzZXQtb3B0aW9uIC1nIGRlZmF1bHQtdGVybWluYWwgInNjcmVlbi0yNTZjb2xvciIgMj4vZGV2L251bGwKICAgIHRtdXggc2V0LW9wdGlvbiAtZyBlc2NhcGUtdGltZSAwIDI+L2Rldi9udWxsCiAgICB0bXV4IG5ldy1zZXNzaW9uIC1kIC1zICIkU0VTU0FPIiAtYyAiJGRpciIgXAogICAgICAgICJiYXNoIC1sYyAnLiAkRU5WRiAyPi9kZXYvbnVsbDsgVEVSTT1zY3JlZW4tMjU2Y29sb3Igb3BlbmNvZGU7IGV4ZWMgYmFzaCAtbCciCiAgICB0bXV4IHNldC1vcHRpb24gLXQgIiRTRVNTQU8iIHN0YXR1cyBvZmYgMj4vZGV2L251bGwKICAgIHRtdXggc2V0LW9wdGlvbiAtdCAiJFNFU1NBTyIgaGlzdG9yeS1saW1pdCAyMDAwMCAyPi9kZXYvbnVsbAogICAgaW5pY2lhcl92aWdpYQogICAgZXhlYyB0bXV4IGF0dGFjaCAtdCAiJFNFU1NBTyIKfQoKcGFuZV9jbWQoKSB7IHRtdXggZGlzcGxheSAtcCAtdCAiJFNFU1NBTyI6MC4wICcje3BhbmVfY3VycmVudF9jb21tYW5kfScgMj4vZGV2L251bGw7IH0KcGFuZV9waWQoKSB7IHRtdXggZGlzcGxheSAtcCAtdCAiJFNFU1NBTyI6MC4wICcje3BhbmVfcGlkfScgMj4vZGV2L251bGw7IH0Kb2NfcGlkKCkgewogICAgbG9jYWwgcHAKICAgIHBwPSQocGFuZV9waWQpCiAgICBbIC16ICIke3BwOi19IiBdICYmIHJldHVybiAxCiAgICBwZ3JlcCAtUCAiJHBwIiAtZiBvcGVuY29kZSAyPi9kZXYvbnVsbCB8IGhlYWQgLTEKfQoKaW5pY2lhcl92aWdpYSgpIHsKICAgIGxvY2FsIHBpZGY9IiRTVEFURS92aWdpYS5waWQiCiAgICBpZiBbIC1mICIkcGlkZiIgXSAmJiBraWxsIC0wICIkKGNhdCAiJHBpZGYiKSIgMj4vZGV2L251bGw7IHRoZW4gcmV0dXJuIDA7IGZpCiAgICBub2h1cCBiYXNoICIkMCIgX192aWdpYSA+PiAiJExPRyIgMj4mMSAmCiAgICBlY2hvICQhID4gIiRwaWRmIgp9CgpsaW1pdGUoKSB7CiAgICBsb2NhbCB0cmVjaG89IiQxIiBvcAogICAgb3A9JChvY19waWQpCiAgICBpZiBbIC16ICIke29wOi19IiBdOyB0aGVuCiAgICAgICAgbG9nICJsaW1pdGUgbmEgdGVsYSwgbWFzIG9wZW5jb2RlIG5hbyBlc3RhIG5vIHBhbmUg4oCUIG5hbyBtZXhvIgogICAgICAgIHJldHVybiAwCiAgICBmaQogICAgbG9nICJsaW1pdGU6ICQocHJpbnRmICclcycgIiR0cmVjaG8iIHwgZ3JlcCAtb2lFICIkUEFUX0dJUkEiIHwgaGVhZCAtMSkgwrcgcGlkICRvcCIKICAgIHRtdXggc2VuZC1rZXlzIC10ICIkU0VTU0FPIjowLjAgQy1jIDI+L2Rldi9udWxsCiAgICBzbGVlcCAzCiAgICBvcD0kKG9jX3BpZCkKICAgIFsgLW4gIiR7b3A6LX0iIF0gJiYga2lsbCAiJG9wIiAyPi9kZXYvbnVsbAogICAgc2xlZXAgMgogICAgZ2lyYXIKICAgIGxvZyAiZ2lyb3UgwrcgZXNwZXJhbmRvICR7RVNQRVJBfXMiCiAgICBzbGVlcCAiJEVTUEVSQSIKICAgIHRtdXggc2VuZC1rZXlzIC10ICIkU0VTU0FPIjowLjAgJ29wZW5jb2RlIC1jJyBFbnRlciAyPi9kZXYvbnVsbAogICAgc2xlZXAgMTAKICAgIGlmIFsgLW4gIiQob2NfcGlkKSIgXTsgdGhlbgogICAgICAgIHRtdXggc2VuZC1rZXlzIC10ICIkU0VTU0FPIjowLjAgJ2NvbnRpbnVlJyBFbnRlciAyPi9kZXYvbnVsbAogICAgICAgIGxvZyAiY29udGludWUgZW52aWFkbyIKICAgIGVsc2UKICAgICAgICBsb2cgIm9wZW5jb2RlIG5hbyBzdWJpdSDigJQgc2VtIGNvbnRpbnVlIgogICAgZmkKICAgIHNsZWVwIDIwCn0KCiMgcmVkZSBxdWVicmFkYSBuYW8gZScgbGltaXRlOiBjb25zZXJ0YSBhIHNhaWRhLCBuYW8gbWV4ZSBubyBvcGVuY29kZQpyZWRlX3J1aW0oKSB7CiAgICBsb2cgImVycm8gZGUgcmVkZSBuYSB0ZWxhIOKAlCByZWVyZ3VlbmRvICRFR1JFU1MiCiAgICBzdWJpcgp9Cgp2aWdpYSgpIHsKICAgIGxvZyAidmlnaWE6IGVncmVzcz0kRUdSRVNTIGVzcGVyYT0ke0VTUEVSQX1zIgogICAgbG9jYWwgdWx0aW1vPSIiIHR4dCBoCiAgICB3aGlsZSB0bXV4IGhhcy1zZXNzaW9uIC10ICIkU0VTU0FPIiAyPi9kZXYvbnVsbDsgZG8KICAgICAgICBzbGVlcCAzCiAgICAgICAgdHh0PSQodG11eCBjYXB0dXJlLXBhbmUgLXAgLXQgIiRTRVNTQU8iOjAuMCAyPi9kZXYvbnVsbCB8IHRhaWwgLW4gMzApCiAgICAgICAgWyAteiAiJHt0eHQ6LX0iIF0gJiYgY29udGludWUKICAgICAgICBoPSQocHJpbnRmICclcycgIiR0eHQiIHwgbWQ1c3VtIHwgY3V0IC1jMS0xMikKICAgICAgICBbICIkaCIgPSAiJHVsdGltbyIgXSAmJiBjb250aW51ZQogICAgICAgIHVsdGltbz0iJGgiCiAgICAgICAgcHJpbnRmICclcycgIiR0eHQiIHwgZ3JlcCAtcWlFICIkUEFUX05BTyIgJiYgY29udGludWUKICAgICAgICBpZiBwcmludGYgJyVzJyAiJHR4dCIgfCBncmVwIC1xaUUgIiRQQVRfR0lSQSI7IHRoZW4KICAgICAgICAgICAgbGltaXRlICIkdHh0IgogICAgICAgIGVsaWYgcHJpbnRmICclcycgIiR0eHQiIHwgZ3JlcCAtcWlFICIkUEFUX1JFREUiOyB0aGVuCiAgICAgICAgICAgIHJlZGVfcnVpbQogICAgICAgIGZpCiAgICBkb25lCiAgICBsb2cgInZpZ2lhOiBzZXNzYW8gZmVjaGFkYSIKfQoKZXN0YWRvKCkgewogICAgbG9jYWwgdD1wYXJhZG8gdz1wYXJhZG8gcD1wYXJhZG8gbz1wYXJhZG8gcz1wYXJhZG8gaXAKICAgIHZpdm8gJ150b3IgLWYgL2V0Yy90b3IvdG9ycmMnICYmIHQ9YXRpdm8KICAgIHZpdm8gJ3dpcmVwcm94eSAtYycgJiYgdz1hdGl2bwogICAgdml2byBwcml2b3h5ICYmIHA9YXRpdm8KICAgIHRtdXggaGFzLXNlc3Npb24gLXQgIiRTRVNTQU8iIDI+L2Rldi9udWxsICYmIG89YWJlcnRvCiAgICBbIC1mICIkU1RBVEUvdmlnaWEucGlkIiBdICYmIGtpbGwgLTAgIiQoY2F0ICIkU1RBVEUvdmlnaWEucGlkIikiIDI+L2Rldi9udWxsICYmIHM9YXRpdm8KICAgIGlwPSQoY3VybCAtZnNTIC1tIDggLS1zb2NrczUtaG9zdG5hbWUgIjEyNy4wLjAuMTokU09DS1MiIGh0dHBzOi8vYXBpLmlwaWZ5Lm9yZyAyPi9kZXYvbnVsbCkgXAogICAgICAgIHx8IGlwPSQoY3VybCAtZnNTIC1tIDggaHR0cHM6Ly9hcGkuaXBpZnkub3JnIDI+L2Rldi9udWxsKSB8fCBpcD0nPycKICAgIHByaW50ZiAnICBlZ3Jlc3MgJXMlcyVzICAgdG9yICVzICAgd2FycCAlcyAgIHByaXZveHkgJXMgICBzZXNzYW8gJXMgICB2aWdpYSAlc1xuJyBcCiAgICAgICAgIiRDWSRCIiAiJEVHUkVTUyIgIiRDMCIgIiR0IiAiJHciICIkcCIgIiRvIiAiJHMiCiAgICBwcmludGYgJyAgaXAgICAgICVzXG4nICIkaXAiCn0KCnZlcmlmaWNhcigpIHsKICAgIGxvY2FsIGZhbHRhPTAKICAgIHByaW50ZiAnXG4nCiAgICBmb3IgdCBpbiBvcGVuY29kZSB0bXV4IGN1cmwganEgc29jYXQgdG9yIHByaXZveHkgd2djZiB3aXJlcHJveHkgcHl0aG9uMzsgZG8KICAgICAgICBpZiB0ZW0gIiR0IjsgdGhlbgogICAgICAgICAgICBwcmludGYgJyAgJXPinJMlcyAlLTEwcyAlc1xuJyAiJEdSIiAiJEMwIiAiJHQiICIkKCIkdCIgLS12ZXJzaW9uIDI+JjEgfCBoZWFkIC0xIHwgY3V0IC1jMS00NikiCiAgICAgICAgZWxzZQogICAgICAgICAgICBwcmludGYgJyAgJXPinJclcyAlLTEwcyBhdXNlbnRlXG4nICIkUkQiICIkQzAiICIkdCIKICAgICAgICAgICAgZmFsdGE9JCgoZmFsdGErMSkpCiAgICAgICAgZmkKICAgIGRvbmUKICAgIHByaW50ZiAnXG4nCiAgICBpZiBbICIkZmFsdGEiIC1lcSAwIF07IHRoZW4gcHJpbnRmICcgICVzdHVkbyBubyBsdWdhciVzXG5cbicgIiRHUiIgIiRDMCI7IGVsc2UgcHJpbnRmICcgICVzJXMgYXVzZW50ZShzKSVzXG5cbicgIiRZRSIgIiRmYWx0YSIgIiRDMCI7IGZpCn0KCmNhc2UgIiR7MTotYWJyaXJ9IiBpbgogICAgYWJyaXJ8IiIpCiAgICAgICAgaWYgWyAiJHsyOi19IiAhPSAiIiBdOyB0aGVuIGFicmlyICIkMiI7IGVsc2UgYWJyaXIgIiRQV0QiOyBmaSA7OwogICAgX192aWdpYSkgdmlnaWEgOzsKICAgIG5ldCkKICAgICAgICBjYXNlICIkezI6LX0iIGluCiAgICAgICAgICAgIHdhcnB8dG9yfG9mZnxwcm94eSkKICAgICAgICAgICAgICAgIEVHUkVTUz0iJDIiCiAgICAgICAgICAgICAgICBpZiBbICIkMiIgPSBwcm94eSBdICYmIFsgLW4gIiR7MzotfSIgXTsgdGhlbiBQUk9YWV9VUkw9IiQzIjsgZmkKICAgICAgICAgICAgICAgIHNhbHZhcjsgc3ViaXIKICAgICAgICAgICAgICAgIHByaW50ZiAnZWdyZXNzOiAlc1xuJyAiJEVHUkVTUyI7IGVzdGFkbyA7OwogICAgICAgICAgICAqKSBwcmludGYgJ3VzbzogdHVya2lhIG5ldCB3YXJwfHRvcnxwcm94eSA8dXJsPnxvZmZcbicgOzsKICAgICAgICBlc2FjIDs7CiAgICByb3RhdGUpIGdpcmFyOyBwcmludGYgJ2dpcm91IMK3IGVncmVzcyAlc1xuJyAiJEVHUkVTUyIgOzsKICAgIHN0YXR1cykgZXN0YWRvIDs7CiAgICB2ZXJpZnl8dmVyaWZpY2FyKSB2ZXJpZmljYXIgOzsKICAgIGxvZykgdGFpbCAtbiA0MCAiJExPRyIgMj4vZGV2L251bGwgfHwgZWNobyAic2VtIGxvZyIgOzsKICAgIHN0b3ApCiAgICAgICAgWyAtZiAiJFNUQVRFL3ZpZ2lhLnBpZCIgXSAmJiBraWxsICIkKGNhdCAiJFNUQVRFL3ZpZ2lhLnBpZCIpIiAyPi9kZXYvbnVsbAogICAgICAgIHRtdXgga2lsbC1zZXNzaW9uIC10ICIkU0VTU0FPIiAyPi9kZXYvbnVsbAogICAgICAgIG1hdGFyOyBwa2lsbCAtZiAnd2lyZXByb3h5IC1jJyAyPi9kZXYvbnVsbAogICAgICAgIGVjaG8gcGFyYWRvIDs7CiAgICBlc3BlcmEpCiAgICAgICAgY2FzZSAiJHsyOi19IiBpbgogICAgICAgICAgICAnJ3wqWyEwLTldKikgcHJpbnRmICd1c286IHR1cmtpYSBlc3BlcmEgPHNlZ3VuZG9zPlxuJyA7OwogICAgICAgICAgICAqKSBFU1BFUkE9IiQyIjsgc2FsdmFyOyBwcmludGYgJ2VzcGVyYTogJXNzXG4nICIkRVNQRVJBIiA7OwogICAgICAgIGVzYWMgOzsKICAgIGFqdWRhfGhlbHB8LWh8LS1oZWxwKQogICAgICAgIGNhdCA8PCdUWFQnCnR1cmtpYSDigJQgb3BlbmNvZGUgaW5maW5pdG8KCiAgdHVya2lhICAgICAgICAgICAgICAgICBhYnJlIG8gb3BlbmNvZGUgKHdhcnAgbm8gZnVuZG8sIHJldG9tYWRhIGF1dG9tw6F0aWNhKQogIHR1cmtpYSBuZXQgd2FycHx0b3J8b2ZmfHByb3h5IDx1cmw+CiAgdHVya2lhIHJvdGF0ZSAgICAgICAgICBnaXJhIG8gSVAgYWdvcmEKICB0dXJraWEgZXNwZXJhIDEyICAgICAgIHNlZ3VuZG9zIGRlIGVzcGVyYSBhbnRlcyBkZSBtYW5kYXIgY29udGludWUKICB0dXJraWEgc3RhdHVzICAgICAgICAgIGVzdGFkbyBkYXMgcm90YXMgZSBkYSBzZXNzw6NvCiAgdHVya2lhIHZlcmlmeSAgICAgICAgICBjb25mZXJlIGFzIGZlcnJhbWVudGFzCiAgdHVya2lhIGxvZyAgICAgICAgICAgICDDumx0aW1hcyBsaW5oYXMgZG8gbG9nCiAgdHVya2lhIHN0b3AgICAgICAgICAgICBmZWNoYSBzZXNzw6NvLCB0b3IsIHdhcnAKCnF1YW5kbyBvIHBsYW5vIGdyYXR1aXRvIGJhdGUgbyBsaW1pdGUsIG8gdHVya2lhOgogIDEuIGludGVycm9tcGUgbyBvcGVuY29kZQogIDIuIGdpcmEgbyBJUCAod2FycCByZS1yZWdpc3RyYSwgdG9yIGZheiBuZXdueW0pCiAgMy4gZXNwZXJhIDEycwogIDQuIHJlYWJyZSBhIGNvbnZlcnNhIGNvbSBvcGVuY29kZSAtYwogIDUuIG1hbmRhICJjb250aW51ZSIKVFhUCiAgICAgICAgOzsKICAgICopIHByaW50ZiAnY29tYW5kbyBkZXNjb25oZWNpZG86ICVzICh0dXJraWEgYWp1ZGEpXG4nICIkMSIgOzsKZXNhYwo="

step_turkia() {
    cat > /usr/local/bin/turkia <<'TURKIA_EOF'
#!/usr/bin/env bash
# turkia 2.0 · abre o opencode direto, warp no fundo, retomada automática no limite
set -uo pipefail

VER="2.0.0"
STATE="${TURKIA_STATE:-$HOME/.config/turkia}"
CONF="$STATE/config.env"
LOG="$STATE/turkia.log"
PIDF="$STATE/pids"
ENVF="$STATE/env"
SESSAO="turkia"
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

# limite do plano gratuito: gira o IP e manda continue
PAT_GIRA='usage limit|out of usage|insufficient credits|payment required|quota.?exceeded|free usage|used today|free messages|subscribe to opencode|ip (is )?blocked|blocked ip|403.*region|region.*403|rate limit|rate_limit|too many requests|status(Code)?[=: ]*429|HTTP 429'
PAT_REDE='ssl handshake failed|net_error -[0-9]+|ECONNREFUSED|ETIMEDOUT|ENOTFOUND|proxy connect|connection refused'
PAT_NAO='compaction|context length exceeded|maximum context|model not found|invalid model|content policy|content_policy'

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
export TERM="screen-256color"
export TURKIA_EGRESS="$EGRESS"
EOF
            ;;
        proxy)
            cat > "$ENVF" <<EOF
export ALL_PROXY="$PROXY_URL"
export all_proxy="$PROXY_URL"
export HTTP_PROXY="$PROXY_URL"
export HTTPS_PROXY="$PROXY_URL"
export TURKIA_EGRESS="proxy"
EOF
            ;;
        *) printf 'export TURKIA_EGRESS="off"\n' > "$ENVF" ;;
    esac
}

abrir() {
    local dir="${1:-$PWD}"
    if tmux has-session -t "$SESSAO" 2>/dev/null; then
        if [ "$(pane_cmd)" = "bash" ]; then
            tmux send-keys -t "$SESSAO":0.0 'opencode -c' Enter 2>/dev/null
            log "opencode nao estava no pane — reabri com -c"
        fi
        iniciar_vigia
        exec tmux attach -t "$SESSAO"
    fi
    subir
    if ! curl -fsS -m 12 --socks5-hostname "127.0.0.1:$SOCKS" https://api.ipify.org >/dev/null 2>&1; then
        log "saida $EGRESS sem resposta — tentando tor"
        if [ "$EGRESS" != tor ]; then EGRESS=tor; salvar; subir; fi
    fi
    tmux set-option -g default-terminal "screen-256color" 2>/dev/null
    tmux set-option -g escape-time 0 2>/dev/null
    tmux new-session -d -s "$SESSAO" -c "$dir" \
        "bash -lc '. $ENVF 2>/dev/null; TERM=screen-256color opencode; exec bash -l'"
    tmux set-option -t "$SESSAO" status off 2>/dev/null
    tmux set-option -t "$SESSAO" history-limit 20000 2>/dev/null
    iniciar_vigia
    exec tmux attach -t "$SESSAO"
}

pane_cmd() { tmux display -p -t "$SESSAO":0.0 '#{pane_current_command}' 2>/dev/null; }
pane_pid() { tmux display -p -t "$SESSAO":0.0 '#{pane_pid}' 2>/dev/null; }
oc_pid() {
    local pp
    pp=$(pane_pid)
    [ -z "${pp:-}" ] && return 1
    pgrep -P "$pp" -f opencode 2>/dev/null | head -1
}

iniciar_vigia() {
    local pidf="$STATE/vigia.pid"
    if [ -f "$pidf" ] && kill -0 "$(cat "$pidf")" 2>/dev/null; then return 0; fi
    nohup bash "$0" __vigia >> "$LOG" 2>&1 &
    echo $! > "$pidf"
}

limite() {
    local trecho="$1" op
    op=$(oc_pid)
    if [ -z "${op:-}" ]; then
        log "limite na tela, mas opencode nao esta no pane — nao mexo"
        return 0
    fi
    log "limite: $(printf '%s' "$trecho" | grep -oiE "$PAT_GIRA" | head -1) · pid $op"
    tmux send-keys -t "$SESSAO":0.0 C-c 2>/dev/null
    sleep 3
    op=$(oc_pid)
    [ -n "${op:-}" ] && kill "$op" 2>/dev/null
    sleep 2
    girar
    log "girou · esperando ${ESPERA}s"
    sleep "$ESPERA"
    tmux send-keys -t "$SESSAO":0.0 'opencode -c' Enter 2>/dev/null
    sleep 10
    if [ -n "$(oc_pid)" ]; then
        tmux send-keys -t "$SESSAO":0.0 'continue' Enter 2>/dev/null
        log "continue enviado"
    else
        log "opencode nao subiu — sem continue"
    fi
    sleep 20
}

# rede quebrada nao e' limite: conserta a saida, nao mexe no opencode
rede_ruim() {
    log "erro de rede na tela — reerguendo $EGRESS"
    subir
}

vigia() {
    log "vigia: egress=$EGRESS espera=${ESPERA}s"
    local ultimo="" txt h
    while tmux has-session -t "$SESSAO" 2>/dev/null; do
        sleep 3
        txt=$(tmux capture-pane -p -t "$SESSAO":0.0 2>/dev/null | tail -n 30)
        [ -z "${txt:-}" ] && continue
        h=$(printf '%s' "$txt" | md5sum | cut -c1-12)
        [ "$h" = "$ultimo" ] && continue
        ultimo="$h"
        printf '%s' "$txt" | grep -qiE "$PAT_NAO" && continue
        if printf '%s' "$txt" | grep -qiE "$PAT_GIRA"; then
            limite "$txt"
        elif printf '%s' "$txt" | grep -qiE "$PAT_REDE"; then
            rede_ruim
        fi
    done
    log "vigia: sessao fechada"
}

estado() {
    local t=parado w=parado p=parado o=parado s=parado ip
    vivo '^tor -f /etc/tor/torrc' && t=ativo
    vivo 'wireproxy -c' && w=ativo
    vivo privoxy && p=ativo
    tmux has-session -t "$SESSAO" 2>/dev/null && o=aberto
    [ -f "$STATE/vigia.pid" ] && kill -0 "$(cat "$STATE/vigia.pid")" 2>/dev/null && s=ativo
    ip=$(curl -fsS -m 8 --socks5-hostname "127.0.0.1:$SOCKS" https://api.ipify.org 2>/dev/null) \
        || ip=$(curl -fsS -m 8 https://api.ipify.org 2>/dev/null) || ip='?'
    printf '  egress %s%s%s   tor %s   warp %s   privoxy %s   sessao %s   vigia %s\n' \
        "$CY$B" "$EGRESS" "$C0" "$t" "$w" "$p" "$o" "$s"
    printf '  ip     %s\n' "$ip"
}

verificar() {
    local falta=0
    printf '\n'
    for t in opencode tmux curl jq socat tor privoxy wgcf wireproxy python3; do
        if tem "$t"; then
            printf '  %s✓%s %-10s %s\n' "$GR" "$C0" "$t" "$("$t" --version 2>&1 | head -1 | cut -c1-46)"
        else
            printf '  %s✗%s %-10s ausente\n' "$RD" "$C0" "$t"
            falta=$((falta+1))
        fi
    done
    printf '\n'
    if [ "$falta" -eq 0 ]; then printf '  %studo no lugar%s\n\n' "$GR" "$C0"; else printf '  %s%s ausente(s)%s\n\n' "$YE" "$falta" "$C0"; fi
}

case "${1:-abrir}" in
    abrir|"")
        if [ "${2:-}" != "" ]; then abrir "$2"; else abrir "$PWD"; fi ;;
    __vigia) vigia ;;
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
        [ -f "$STATE/vigia.pid" ] && kill "$(cat "$STATE/vigia.pid")" 2>/dev/null
        tmux kill-session -t "$SESSAO" 2>/dev/null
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

  turkia                 abre o opencode (warp no fundo, retomada automática)
  turkia net warp|tor|off|proxy <url>
  turkia rotate          gira o IP agora
  turkia espera 12       segundos de espera antes de mandar continue
  turkia status          estado das rotas e da sessão
  turkia verify          confere as ferramentas
  turkia log             últimas linhas do log
  turkia stop            fecha sessão, tor, warp

quando o plano gratuito bate o limite, o turkia:
  1. interrompe o opencode
  2. gira o IP (warp re-registra, tor faz newnym)
  3. espera 12s
  4. reabre a conversa com opencode -c
  5. manda "continue"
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
