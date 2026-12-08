#!/usr/bin/env bash
# install-ubuntu.sh · roda DENTRO do ubuntu (proot) como root.
#   proot-distro login ubuntu
#   bash install-ubuntu.sh
# instala tudo, configura tor/warp e deixa o comando turkia.
set -uo pipefail

VER="3.2.0"
BUILD="20261127-e"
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
TURKIA_B64="IyEvdXNyL2Jpbi9lbnYgYmFzaAojIHR1cmtpYSAzLjAgwrcgYWJyZSBvIG9wZW5jb2RlIGRpcmV0byAoc2VtIHRtdXgpLCB3YXJwIG5vIGZ1bmRvLCByZXRvbWFkYSBwZWxvIGxvZwpzZXQgLXVvIHBpcGVmYWlsCgpWRVI9IjMuMC4wIgpTVEFURT0iJHtUVVJLSUFfU1RBVEU6LSRIT01FLy5jb25maWcvdHVya2lhfSIKQ09ORj0iJFNUQVRFL2NvbmZpZy5lbnYiCkxPRz0iJFNUQVRFL3R1cmtpYS5sb2ciClBJREY9IiRTVEFURS9waWRzIgpFTlZGPSIkU1RBVEUvZW52IgpPQ0xPRz0iJEhPTUUvLmxvY2FsL3NoYXJlL29wZW5jb2RlL2xvZy9vcGVuY29kZS5sb2ciClNPQ0tTPTQwMDAwCkhUVFA9NDAwMDEKRVNQRVJBPSIke1RVUktJQV9FU1BFUkE6LTEyfSIKRUdSRVNTPSJ3YXJwIgpQUk9YWV9VUkw9IiIKbWtkaXIgLXAgIiRTVEFURSIKIyBzaGVsbGNoZWNrIGRpc2FibGU9U0MxMDkwClsgLWYgIiRDT05GIiBdICYmIC4gIiRDT05GIgoKQzA9JCdcMDMzWzBtJzsgQj0kJ1wwMzNbMW0nOyBEPSQnXDAzM1syOzM3bScKQ1k9JCdcMDMzWzM4OzU7NDVtJzsgR1I9JCdcMDMzWzM4OzU7NDJtJzsgWUU9JCdcMDMzWzM4OzU7MjE0bSc7IFJEPSQnXDAzM1szODs1OzIwM20nCgojIGxpbWl0ZSBkbyBwbGFubyBncmF0dWl0bzogZ2lyYSBvIElQIGUgcmV0b21hClBBVF9SRURFPSdFQ09OTlJFU0VUfEVDT05OUkVGVVNFRHxFVElNRURPVVR8RU5PVEZPVU5EfHNvY2tldCBjb25uZWN0aW9uIHdhcyBjbG9zZWR8c29ja2V0IGhhbmcgdXB8ZmV0Y2ggZmFpbGVkfG5ldHdvcmsgZXJyb3J8Y29ubmVjdGlvbiByZXNldCcKUEFUX0dJUkE9J3VzYWdlIGxpbWl0fG91dCBvZiB1c2FnZXxpbnN1ZmZpY2llbnQgY3JlZGl0c3xwYXltZW50IHJlcXVpcmVkfHF1b3RhLj9leGNlZWRlZHxmcmVlIHVzYWdlfHVzZWQgdG9kYXl8ZnJlZSBtZXNzYWdlc3xzdWJzY3JpYmUgdG8gb3BlbmNvZGV8aXAgKGlzICk/YmxvY2tlZHxibG9ja2VkIGlwfDQwMy4qcmVnaW9ufHJlZ2lvbi4qNDAzfHJhdGUgbGltaXR8cmF0ZV9saW1pdHx0b28gbWFueSByZXF1ZXN0c3w0MjknCgpsb2coKSB7IHByaW50ZiAnJXMgJXNcbicgIiQoZGF0ZSAnKyVGICVUJykiICIkKiIgPj4gIiRMT0ciOyB9CnNhbHZhcigpIHsgcHJpbnRmICdFR1JFU1M9JXNcblBST1hZX1VSTD0lc1xuRVNQRVJBPSVzXG4nICIkRUdSRVNTIiAiJFBST1hZX1VSTCIgIiRFU1BFUkEiID4gIiRDT05GIjsgfQp0ZW0oKSB7IGNvbW1hbmQgLXYgIiQxIiA+L2Rldi9udWxsIDI+JjE7IH0KcG9ydGEoKSB7IChleGVjIDM8Pi9kZXYvdGNwLzEyNy4wLjAuMS8iJDEiKSAyPi9kZXYvbnVsbCAmJiB7IGV4ZWMgMzwmLSAzPiYtOyByZXR1cm4gMDsgfTsgcmV0dXJuIDE7IH0Kdml2bygpIHsgcGdyZXAgLWYgIiQxIiA+L2Rldi9udWxsIDI+JjE7IH0KCm1hdGFyKCkgewogICAgWyAtZiAiJFBJREYiIF0gfHwgcmV0dXJuIDAKICAgIHdoaWxlIHJlYWQgLXIgcDsgZG8gWyAtbiAiJHtwOi19IiBdICYmIGtpbGwgIiRwIiAyPi9kZXYvbnVsbDsgZG9uZSA8ICIkUElERiIKICAgIDogPiAiJFBJREYiCn0KCnRvcl9zdWJpcigpIHsKICAgIHRlbSB0b3IgfHwgeyBsb2cgInRvciBhdXNlbnRlIjsgcmV0dXJuIDE7IH0KICAgIHZpdm8gJ150b3IgLWYgL2V0Yy90b3IvdG9ycmMnIHx8IHsgdG9yIC1mIC9ldGMvdG9yL3RvcnJjID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIjsgfQogICAgZm9yIF8gaW4gJChzZXEgMSAyNSk7IGRvIHBvcnRhIDkwNTAgJiYgYnJlYWs7IHNsZWVwIDE7IGRvbmUKICAgIHBvcnRhIDkwNTAgfHwgeyBsb2cgInRvciBuYW8gYWJyaXUgOTA1MCI7IHJldHVybiAxOyB9CiAgICB0ZW0gcHJpdm94eSAmJiB7IHZpdm8gcHJpdm94eSB8fCB7IHByaXZveHkgL2V0Yy9wcml2b3h5L2NvbmZpZyA+L2Rldi9udWxsIDI+JjEgJiBlY2hvICQhID4+ICIkUElERiI7IH07IH0KICAgIHBraWxsIC1mICJzb2NhdCBUQ1AtTElTVEVOOiRTT0NLUyIgMj4vZGV2L251bGwKICAgIHNvY2F0IFRDUC1MSVNURU46JFNPQ0tTLGZvcmsscmV1c2VhZGRyIFRDUDoxMjcuMC4wLjE6OTA1MCA+L2Rldi9udWxsIDI+JjEgJiBlY2hvICQhID4+ICIkUElERiIKICAgIHNvY2F0IFRDUC1MSVNURU46JEhUVFAsZm9yayxyZXVzZWFkZHIgVENQOjEyNy4wLjAuMTo4MTE4ID4vZGV2L251bGwgMj4mMSAmIGVjaG8gJCEgPj4gIiRQSURGIgogICAgc2xlZXAgMQogICAgbG9nICJ0b3IgcHJvbnRvIgp9Cgp0b3JfZ2lyYXIoKSB7CiAgICBsb2NhbCBjaz0vdmFyL2xpYi90b3IvY29udHJvbF9hdXRoX2Nvb2tpZQogICAgWyAtciAiJGNrIiBdIHx8IHsgbG9nICJzZW0gY29va2llIGRvIHRvciI7IHJldHVybiAzOyB9CiAgICBweXRob24zIC0gIiRjayIgPDwnUFknIDI+L2Rldi9udWxsIHx8IHJldHVybiAzCmltcG9ydCBzb2NrZXQsIHN5cywgYmluYXNjaWkKYyA9IG9wZW4oc3lzLmFyZ3ZbMV0sICdyYicpLnJlYWQoKQpzID0gc29ja2V0LmNyZWF0ZV9jb25uZWN0aW9uKCgiMTI3LjAuMC4xIiwgOTA1MSksIHRpbWVvdXQ9OCkKcy5zZW5kYWxsKGInQVVUSEVOVElDQVRFICcgKyBiaW5hc2NpaS5oZXhsaWZ5KGMpICsgYidcclxuJykKaWYgbm90IHMucmVjdigyNTYpLnN0YXJ0c3dpdGgoYicyNTAnKTogc3lzLmV4aXQoMykKcy5zZW5kYWxsKGInU0lHTkFMIE5FV05ZTVxyXG4nKQpzeXMuZXhpdCgwIGlmIHMucmVjdigyNTYpLnN0YXJ0c3dpdGgoYicyNTAnKSBlbHNlIDMpClBZCn0KCndhcnBfc3ViaXIoKSB7CiAgICB0ZW0gd2djZiAmJiB0ZW0gd2lyZXByb3h5IHx8IHsgbG9nICJ3YXJwIGluY29tcGxldG8iOyByZXR1cm4gMTsgfQogICAgbG9jYWwgZD0iJFNUQVRFL3dhcnAiCiAgICBta2RpciAtcCAiJGQiCiAgICAoIGNkICIkZCIgfHwgZXhpdCAxCiAgICAgIFsgLWYgd2djZi1hY2NvdW50LnRvbWwgXSB8fCB0aW1lb3V0IDIwIHdnY2YgcmVnaXN0ZXIgLS1hY2NlcHQtdG9zID4vZGV2L251bGwgMj4mMQogICAgICBbIC1mIHdnY2YtYWNjb3VudC50b21sIF0gfHwgZXhpdCAxCiAgICAgIHdnY2YgZ2VuZXJhdGUgPi9kZXYvbnVsbCAyPiYxCiAgICAgIFsgLWYgd2djZi1wcm9maWxlLmNvbmYgXSB8fCBleGl0IDEKICAgICAgYXdrIC12IHA9IiRTT0NLUyIgJwogICAgICAgICAgQkVHSU4geyBwcmludCAiW0ludGVyZmFjZV0iIH0KICAgICAgICAgIC9eKFByaXZhdGVLZXl8QWRkcmVzc3xETlN8TVRVfFB1YmxpY0tleXxFbmRwb2ludCkvIHsgcHJpbnQ7IG5leHQgfQogICAgICAgICAgRU5EIHsgcHJpbnQgIiI7IHByaW50ICJbU29ja3M1XSI7IHByaW50ICJCaW5kQWRkcmVzcyA9IDEyNy4wLjAuMToiIHAgfQogICAgICAnIHdnY2YtcHJvZmlsZS5jb25mID4gd2lyZXByb3h5LmNvbmYgKSB8fCB7IGxvZyAid2FycDogcGVyZmlsIGZhbGhvdSI7IHJldHVybiAxOyB9CiAgICBwa2lsbCAtZiAid2lyZXByb3h5IC1jIiAyPi9kZXYvbnVsbAogICAgd2lyZXByb3h5IC1jICIkZC93aXJlcHJveHkuY29uZiIgPi9kZXYvbnVsbCAyPiYxICYgZWNobyAkISA+PiAiJFBJREYiCiAgICBmb3IgXyBpbiAkKHNlcSAxIDEyKTsgZG8gcG9ydGEgIiRTT0NLUyIgJiYgYnJlYWs7IHNsZWVwIDE7IGRvbmUKICAgIHBvcnRhICIkU09DS1MiIHx8IHsgbG9nICJ3aXJlcHJveHkgbmFvIGFicml1IjsgcmV0dXJuIDE7IH0KICAgIHBraWxsIC1mICJzb2NhdCBUQ1AtTElTVEVOOiRIVFRQIiAyPi9kZXYvbnVsbAogICAgc29jYXQgVENQLUxJU1RFTjokSFRUUCxmb3JrLHJldXNlYWRkciBUQ1A6MTI3LjAuMC4xOiRTT0NLUyA+L2Rldi9udWxsIDI+JjEgJiBlY2hvICQhID4+ICIkUElERiIKICAgIHNsZWVwIDEKICAgIGxvZyAid2FycCBwcm9udG8iCn0KCndhcnBfZ2lyYXIoKSB7CiAgICBybSAtZiAiJFNUQVRFL3dhcnAvd2djZi1hY2NvdW50LnRvbWwiICIkU1RBVEUvd2FycC93Z2NmLXByb2ZpbGUuY29uZiIKICAgIHBraWxsIC1mICJ3aXJlcHJveHkgLWMiIDI+L2Rldi9udWxsCiAgICBzbGVlcCAyCiAgICB3YXJwX3N1YmlyCn0KCnN1YmlyKCkgewogICAgbWF0YXIKICAgIGNhc2UgIiRFR1JFU1MiIGluCiAgICAgICAgdG9yKSAgdG9yX3N1YmlyIDs7CiAgICAgICAgd2FycCkgd2FycF9zdWJpciB8fCB7IGxvZyAid2FycCBmYWxob3UsIGNhaW5kbyBwYXJhIHRvciI7IEVHUkVTUz10b3I7IHNhbHZhcjsgdG9yX3N1YmlyOyB9IDs7CiAgICAgICAgKikgOiA7OwogICAgZXNhYwogICAgZXhwb3J0YXIKfQoKZ2lyYXIoKSB7CiAgICBjYXNlICIkRUdSRVNTIiBpbgogICAgICAgIHdhcnApIHdhcnBfZ2lyYXIgfHwgeyBsb2cgIndhcnAgZmFsaG91IG5vIGdpcm8sIGNhaW5kbyBwYXJhIHRvciI7IEVHUkVTUz10b3I7IHNhbHZhcjsgdG9yX3N1YmlyOyB9IDs7CiAgICAgICAgdG9yKSAgdG9yX2dpcmFyIDs7CiAgICAgICAgKikgICAgbG9nICJzZW0gcm90YWNhbyBlbSAkRUdSRVNTIiA7OwogICAgZXNhYwogICAgZXhwb3J0YXIKfQoKZXhwb3J0YXIoKSB7CiAgICBjYXNlICIkRUdSRVNTIiBpbgogICAgICAgIHdhcnB8dG9yKQogICAgICAgICAgICBjYXQgPiAiJEVOVkYiIDw8RU9GCmV4cG9ydCBBTExfUFJPWFk9InNvY2tzNTovLzEyNy4wLjAuMTokU09DS1MiCmV4cG9ydCBhbGxfcHJveHk9InNvY2tzNTovLzEyNy4wLjAuMTokU09DS1MiCmV4cG9ydCBIVFRQX1BST1hZPSJodHRwOi8vMTI3LjAuMC4xOiRIVFRQIgpleHBvcnQgSFRUUFNfUFJPWFk9Imh0dHA6Ly8xMjcuMC4wLjE6JEhUVFAiCmV4cG9ydCBOT19QUk9YWT0iMTI3LjAuMC4xLGxvY2FsaG9zdCIKRU9GCiAgICAgICAgICAgIDs7CiAgICAgICAgcHJveHkpCiAgICAgICAgICAgIGNhdCA+ICIkRU5WRiIgPDxFT0YKZXhwb3J0IEFMTF9QUk9YWT0iJFBST1hZX1VSTCIKZXhwb3J0IGFsbF9wcm94eT0iJFBST1hZX1VSTCIKZXhwb3J0IEhUVFBfUFJPWFk9IiRQUk9YWV9VUkwiCmV4cG9ydCBIVFRQU19QUk9YWT0iJFBST1hZX1VSTCIKRU9GCiAgICAgICAgICAgIDs7CiAgICAgICAgKikgOiA+ICIkRU5WRiIgOzsKICAgIGVzYWMKICAgICMgc2hlbGxjaGVjayBkaXNhYmxlPVNDMTA5MAogICAgLiAiJEVOVkYiCn0KCiMgdmlnaWEgbyBsb2cgZG8gb3BlbmNvZGUsIG5hbyBhIHRlbGE6IHNlIGJhdGVyIGxpbWl0ZSwgbWFyY2EgcmV0b21hZGEgZSBkZXJydWJhIGEgVFVJCnZpZ2lhX2xvZygpIHsKICAgIGxvY2FsIHVsdGltbyBuIG5vdmFzCiAgICB1bHRpbW89JCh3YyAtbCA8ICIkT0NMT0ciIDI+L2Rldi9udWxsIHx8IGVjaG8gMCkKICAgIHdoaWxlIHNsZWVwIDI7IGRvCiAgICAgICAgWyAtZiAiJFNUQVRFL3BhcmFyIiBdICYmIHJldHVybiAwCiAgICAgICAgbj0kKHdjIC1sIDwgIiRPQ0xPRyIgMj4vZGV2L251bGwgfHwgZWNobyAwKQogICAgICAgIFsgIiRuIiAtbGUgIiR1bHRpbW8iIF0gJiYgY29udGludWUKICAgICAgICBub3Zhcz0kKHRhaWwgLW4gJCgobiAtIHVsdGltbykpICIkT0NMT0ciIDI+L2Rldi9udWxsKQogICAgICAgIHVsdGltbz0kbgogICAgICAgIGlmIHByaW50ZiAnJXMnICIkbm92YXMiIHwgZ3JlcCAtcWlFICIkUEFUX0dJUkEiOyB0aGVuCiAgICAgICAgICAgIGxvZyAibGltaXRlOiAkKHByaW50ZiAnJXMnICIkbm92YXMiIHwgZ3JlcCAtb2lFICIkUEFUX0dJUkEiIHwgaGVhZCAtMSkiCiAgICAgICAgICAgIHRvdWNoICIkU1RBVEUvcmV0b21hciIKICAgICAgICAgICAga2lsbCAiJChjYXQgIiRTVEFURS9vYy5waWQiIDI+L2Rldi9udWxsKSIgMj4vZGV2L251bGwKICAgICAgICAgICAgcmV0dXJuIDAKICAgICAgICBmaQogICAgICAgIGlmIHByaW50ZiAnJXMnICIkbm92YXMiIHwgZ3JlcCAtcWlFICIkUEFUX1JFREUiOyB0aGVuCiAgICAgICAgICAgIHJlZGVfcnVpbQogICAgICAgIGZpCiAgICBkb25lCn0KCiMgc2Vydmlkb3IgZGUgZnVuZG8gZG8gb3BlbmNvZGUgZmljYSB2aXZvIHF1YW5kbyBhIFRVSSBtb3JyZTogbGltcGEgYW50ZXMgZGUgYWJyaXIKc2Vydmljb19saW1wbygpIHsKICAgIGxvY2FsIHN0IHBpZAogICAgc3Q9JChvcGVuY29kZSBzZXJ2aWNlIHN0YXR1cyAyPiYxIHwgaGVhZCAtMSkKICAgIGNhc2UgIiRzdCIgaW4KICAgICAgICAqcnVubmluZyopIDogOzsKICAgICAgICAqKSByZXR1cm4gMCA7OwogICAgZXNhYwogICAgbG9nICJzZXJ2aWRvciBkZSBmdW5kbyBhdGl2byDigJQgcmVpbmljaWFuZG8gbGltcG8iCiAgICBvcGVuY29kZSBzZXJ2aWNlIHN0b3AgPi9kZXYvbnVsbCAyPiYxCiAgICBmb3IgXyBpbiAkKHNlcSAxIDEwKTsgZG8KICAgICAgICBvcGVuY29kZSBzZXJ2aWNlIHN0YXR1cyAyPiYxIHwgZ3JlcCAtcWkgcnVubmluZyB8fCByZXR1cm4gMAogICAgICAgIHNsZWVwIDEKICAgIGRvbmUKICAgIHBpZD0kKHBncmVwIC1mICdvcGVuY29kZS4qKHNlcnZlfHNlcnZpY2UpJyB8IGhlYWQgLTEpCiAgICBbIC1uICIke3BpZDotfSIgXSAmJiBraWxsIC05ICIkcGlkIiAyPi9kZXYvbnVsbAogICAgc2xlZXAgMQogICAgcmV0dXJuIDAKfQoKcmVkZV9ydWltKCkgewogICAgbG9jYWwgYWdvcmEgdWx0CiAgICBhZ29yYT0kKGRhdGUgKyVzKQogICAgdWx0PSQoY2F0ICIkU1RBVEUvcmVkZS50cyIgMj4vZGV2L251bGwgfHwgZWNobyAwKQogICAgWyAkKChhZ29yYSAtIHVsdCkpIC1sdCAzMCBdICYmIHJldHVybiAwCiAgICBlY2hvICIkYWdvcmEiID4gIiRTVEFURS9yZWRlLnRzIgogICAgbG9nICJyZWRlIGNhaXUg4oCUIHJlZXJndWVuZG8gJEVHUkVTUyAoYSBUVUkgY29udGludWEsIGEgcG9ydGEgZScgYSBtZXNtYSkiCiAgICAoIGdpcmFyICkgPi9kZXYvbnVsbCAyPiYxICYKfQoKYWJyaXIoKSB7CiAgICBsb2NhbCBtb2RvPSIkezE6LW5vdm99IgogICAgc2Vydmljb19saW1wbwogICAgc3ViaXIKICAgIGlmICEgY3VybCAtZnNTIC1tIDEyIC0tc29ja3M1LWhvc3RuYW1lICIxMjcuMC4wLjE6JFNPQ0tTIiBodHRwczovL2FwaS5pcGlmeS5vcmcgPi9kZXYvbnVsbCAyPiYxOyB0aGVuCiAgICAgICAgbG9nICJzYWlkYSAkRUdSRVNTIHNlbSByZXNwb3N0YSIKICAgICAgICBpZiBbICIkRUdSRVNTIiAhPSB0b3IgXTsgdGhlbgogICAgICAgICAgICBFR1JFU1M9dG9yOyBzYWx2YXI7IHN1YmlyCiAgICAgICAgICAgIGN1cmwgLWZzUyAtbSAxMiAtLXNvY2tzNS1ob3N0bmFtZSAiMTI3LjAuMC4xOiRTT0NLUyIgaHR0cHM6Ly9hcGkuaXBpZnkub3JnID4vZGV2L251bGwgMj4mMSBcCiAgICAgICAgICAgICAgICB8fCB7IGxvZyAidG9yIHRhbWJlbSBzZW0gcmVzcG9zdGEg4oCUIGFicmluZG8gZGlyZXRvIjsgRUdSRVNTPW9mZjsgc2FsdmFyOyBleHBvcnRhcjsgfQogICAgICAgIGZpCiAgICBmaQogICAgcm0gLWYgIiRTVEFURS9wYXJhciIKICAgIGxvY2FsIGFyZ3M9KCkKICAgIFsgIiRtb2RvIiA9IGNvbnRpbnVhciBdICYmIGFyZ3M9KC1jKQogICAgd2hpbGUgdHJ1ZTsgZG8KICAgICAgICBybSAtZiAiJFNUQVRFL3JldG9tYXIiCiAgICAgICAgb3BlbmNvZGUgIiR7YXJnc1tAXX0iICYKICAgICAgICBlY2hvICQhID4gIiRTVEFURS9vYy5waWQiCiAgICAgICAgdmlnaWFfbG9nICYKICAgICAgICBsb2NhbCB2Zz0kIQogICAgICAgIHdhaXQgIiQoY2F0ICIkU1RBVEUvb2MucGlkIikiCiAgICAgICAga2lsbCAiJHZnIiAyPi9kZXYvbnVsbAogICAgICAgIGlmIFsgLWYgIiRTVEFURS9yZXRvbWFyIiBdOyB0aGVuCiAgICAgICAgICAgIGdpcmFyCiAgICAgICAgICAgIGxvZyAiZ2lyb3UgwrcgZXNwZXJhbmRvICR7RVNQRVJBfXMiCiAgICAgICAgICAgIHNsZWVwICIkRVNQRVJBIgogICAgICAgICAgICBhcmdzPSgtYyAtcCAiY29udGludWUiKQogICAgICAgICAgICBjb250aW51ZQogICAgICAgIGZpCiAgICAgICAgYnJlYWsKICAgIGRvbmUKICAgIHRvdWNoICIkU1RBVEUvcGFyYXIiCn0KCmVzdGFkbygpIHsKICAgIGxvY2FsIHQ9cGFyYWRvIHc9cGFyYWRvIHA9cGFyYWRvIGlwCiAgICB2aXZvICdedG9yIC1mIC9ldGMvdG9yL3RvcnJjJyAmJiB0PWF0aXZvCiAgICB2aXZvICd3aXJlcHJveHkgLWMnICYmIHc9YXRpdm8KICAgIHZpdm8gcHJpdm94eSAmJiBwPWF0aXZvCiAgICBpcD0kKGN1cmwgLWZzUyAtbSA4IC0tc29ja3M1LWhvc3RuYW1lICIxMjcuMC4wLjE6JFNPQ0tTIiBodHRwczovL2FwaS5pcGlmeS5vcmcgMj4vZGV2L251bGwpIFwKICAgICAgICB8fCBpcD0kKGN1cmwgLWZzUyAtbSA4IGh0dHBzOi8vYXBpLmlwaWZ5Lm9yZyAyPi9kZXYvbnVsbCkgfHwgaXA9Jz8nCiAgICBwcmludGYgJyAgZWdyZXNzICVzJXMlcyAgIHRvciAlcyAgIHdhcnAgJXMgICBwcml2b3h5ICVzXG4nICIkQ1kkQiIgIiRFR1JFU1MiICIkQzAiICIkdCIgIiR3IiAiJHAiCiAgICBwcmludGYgJyAgaXAgICAgICVzXG4nICIkaXAiCn0KCnZlcmlmaWNhcigpIHsKICAgIGxvY2FsIGZhbHRhPTAKICAgIHByaW50ZiAnXG4nCiAgICBmb3IgdCBpbiBvcGVuY29kZSBjdXJsIGpxIHNvY2F0IHRvciBwcml2b3h5IHdnY2Ygd2lyZXByb3h5IHB5dGhvbjM7IGRvCiAgICAgICAgaWYgdGVtICIkdCI7IHRoZW4KICAgICAgICAgICAgcHJpbnRmICcgICVz4pyTJXMgJS0xMHMgJXNcbicgIiRHUiIgIiRDMCIgIiR0IiAiJCgiJHQiIC0tdmVyc2lvbiAyPiYxIHwgaGVhZCAtMSB8IGN1dCAtYzEtNDYpIgogICAgICAgIGVsc2UKICAgICAgICAgICAgcHJpbnRmICcgICVz4pyXJXMgJS0xMHMgYXVzZW50ZVxuJyAiJFJEIiAiJEMwIiAiJHQiCiAgICAgICAgICAgIGZhbHRhPSQoKGZhbHRhKzEpKQogICAgICAgIGZpCiAgICBkb25lCiAgICBwcmludGYgJ1xuICBsb2cgZG8gb3BlbmNvZGU6ICVzXG4nICIkKFsgLWYgIiRPQ0xPRyIgXSAmJiBlY2hvIG9rIHx8IGVjaG8gJ2FpbmRhIG5hbyBleGlzdGUnKSIKICAgIHByaW50ZiAnXG4nCiAgICBpZiBbICIkZmFsdGEiIC1lcSAwIF07IHRoZW4gcHJpbnRmICcgICVzdHVkbyBubyBsdWdhciVzXG5cbicgIiRHUiIgIiRDMCI7IGVsc2UgcHJpbnRmICcgICVzJXMgYXVzZW50ZShzKSVzXG5cbicgIiRZRSIgIiRmYWx0YSIgIiRDMCI7IGZpCn0KCmNhc2UgIiR7MTotYWJyaXJ9IiBpbgogICAgYWJyaXJ8IiIpIGFicmlyIG5vdm8gOzsKICAgIG5vdm8pIGFicmlyIG5vdm8gOzsKICAgIGNvbnRpbnVhcnxjb250aW51YXItdWx0aW1hKSBhYnJpciBjb250aW51YXIgOzsKICAgIHNlc3NvZXN8c2Vzc2lvbnMpIG9wZW5jb2RlIHNlc3Npb24gbGlzdCAtbiAyMCAyPiYxIHwgaGVhZCAtMzAgOzsKICAgIGFwYWdhcnxkZWxldGUpCiAgICAgICAgWyAteiAiJHsyOi19IiBdICYmIHsgcHJpbnRmICd1c286IHR1cmtpYSBhcGFnYXIgPGlkPiAgICh2ZWphIGVtOiB0dXJraWEgc2Vzc29lcylcbic7IGV4aXQgMjsgfQogICAgICAgIG9wZW5jb2RlIHNlc3Npb24gZGVsZXRlICIkMiIgOzsKICAgIHNlcnZpY28pCiAgICAgICAgY2FzZSAiJHsyOi1zdGF0dXN9IiBpbgogICAgICAgICAgICBzdG9wfGxpbXBhcikgc2Vydmljb19saW1wbzsgb3BlbmNvZGUgc2VydmljZSBzdGF0dXMgMj4mMSB8IGhlYWQgLTIgOzsKICAgICAgICAgICAgKikgb3BlbmNvZGUgc2VydmljZSBzdGF0dXMgMj4mMSB8IGhlYWQgLTIgOzsKICAgICAgICBlc2FjIDs7CiAgICBfX3ZpZ2lhKSB2aWdpYV9sb2cgOzsKICAgIG5ldCkKICAgICAgICBjYXNlICIkezI6LX0iIGluCiAgICAgICAgICAgIHdhcnB8dG9yfG9mZnxwcm94eSkKICAgICAgICAgICAgICAgIEVHUkVTUz0iJDIiCiAgICAgICAgICAgICAgICBpZiBbICIkMiIgPSBwcm94eSBdICYmIFsgLW4gIiR7MzotfSIgXTsgdGhlbiBQUk9YWV9VUkw9IiQzIjsgZmkKICAgICAgICAgICAgICAgIHNhbHZhcjsgc3ViaXIKICAgICAgICAgICAgICAgIHByaW50ZiAnZWdyZXNzOiAlc1xuJyAiJEVHUkVTUyI7IGVzdGFkbyA7OwogICAgICAgICAgICAqKSBwcmludGYgJ3VzbzogdHVya2lhIG5ldCB3YXJwfHRvcnxwcm94eSA8dXJsPnxvZmZcbicgOzsKICAgICAgICBlc2FjIDs7CiAgICByb3RhdGUpIGdpcmFyOyBwcmludGYgJ2dpcm91IMK3IGVncmVzcyAlc1xuJyAiJEVHUkVTUyIgOzsKICAgIHN0YXR1cykgZXN0YWRvIDs7CiAgICB2ZXJpZnl8dmVyaWZpY2FyKSB2ZXJpZmljYXIgOzsKICAgIGxvZykgdGFpbCAtbiA0MCAiJExPRyIgMj4vZGV2L251bGwgfHwgZWNobyAic2VtIGxvZyIgOzsKICAgIHN0b3ApCiAgICAgICAgdG91Y2ggIiRTVEFURS9wYXJhciIKICAgICAgICBbIC1mICIkU1RBVEUvb2MucGlkIiBdICYmIGtpbGwgIiQoY2F0ICIkU1RBVEUvb2MucGlkIikiIDI+L2Rldi9udWxsCiAgICAgICAgbWF0YXI7IHBraWxsIC1mICd3aXJlcHJveHkgLWMnIDI+L2Rldi9udWxsCiAgICAgICAgZWNobyBwYXJhZG8gOzsKICAgIGVzcGVyYSkKICAgICAgICBjYXNlICIkezI6LX0iIGluCiAgICAgICAgICAgICcnfCpbITAtOV0qKSBwcmludGYgJ3VzbzogdHVya2lhIGVzcGVyYSA8c2VndW5kb3M+XG4nIDs7CiAgICAgICAgICAgICopIEVTUEVSQT0iJDIiOyBzYWx2YXI7IHByaW50ZiAnZXNwZXJhOiAlc3NcbicgIiRFU1BFUkEiIDs7CiAgICAgICAgZXNhYyA7OwogICAgYWp1ZGF8aGVscHwtaHwtLWhlbHApCiAgICAgICAgY2F0IDw8J1RYVCcKdHVya2lhIOKAlCBvcGVuY29kZSBpbmZpbml0bwoKICB0dXJraWEgICAgICAgICAgICAgICAgIGFicmUgbyBvcGVuY29kZSBlbSBjb252ZXJzYSBub3ZhCiAgdHVya2lhIGNvbnRpbnVhciAgICAgICByZXRvbWEgYSB1bHRpbWEgY29udmVyc2EKICB0dXJraWEgc2Vzc29lcyAgICAgICAgIGxpc3RhIGFzIGNvbnZlcnNhcyBzYWx2YXMKICB0dXJraWEgYXBhZ2FyIDxpZD4gICAgIGFwYWdhIHVtYSBjb252ZXJzYQogIHR1cmtpYSBzZXJ2aWNvICAgICAgICAgZXN0YWRvIGRvIHNlcnZpZG9yIGRlIGZ1bmRvCiAgdHVya2lhIG5ldCB3YXJwfHRvcnxvZmZ8cHJveHkgPHVybD4KICB0dXJraWEgcm90YXRlICAgICAgICAgIGdpcmEgbyBJUCBhZ29yYQogIHR1cmtpYSBlc3BlcmEgMTIgICAgICAgc2VndW5kb3MgZGUgZXNwZXJhIGFudGVzIGRlIHJldG9tYXIKICB0dXJraWEgc3RhdHVzICAgICAgICAgIHJvdGFzIGUgSVAgYXR1YWwKICB0dXJraWEgdmVyaWZ5ICAgICAgICAgIGNvbmZlcmUgYXMgZmVycmFtZW50YXMKICB0dXJraWEgbG9nICAgICAgICAgICAgIG8gcXVlIG8gdmlnaWEgdml1CiAgdHVya2lhIHN0b3AgICAgICAgICAgICBmZWNoYSB0dWRvCgpzZW0gdG11eDogbyBvcGVuY29kZSByb2RhIGRpcmV0byBubyBzZXUgdGVybWluYWwuCm8gdmlnaWEgbGUgfi8ubG9jYWwvc2hhcmUvb3BlbmNvZGUvbG9nL29wZW5jb2RlLmxvZzsgcXVhbmRvIG8gcGxhbm8gYmF0ZQpvIGxpbWl0ZSwgZWxlIGdpcmEgbyBJUCBlIHJlYWJyZSBjb206IG9wZW5jb2RlIC1jIC1wIGNvbnRpbnVlClRYVAogICAgICAgIDs7CiAgICAqKSBwcmludGYgJ2NvbWFuZG8gZGVzY29uaGVjaWRvOiAlcyAodHVya2lhIGFqdWRhKVxuJyAiJDEiIDs7CmVzYWMK"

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
PAT_REDE='ECONNRESET|ECONNREFUSED|ETIMEDOUT|ENOTFOUND|socket connection was closed|socket hang up|fetch failed|network error|connection reset'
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
        if printf '%s' "$novas" | grep -qiE "$PAT_REDE"; then
            rede_ruim
        fi
    done
}

# servidor de fundo do opencode fica vivo quando a TUI morre: limpa antes de abrir
servico_limpo() {
    local st pid
    st=$(opencode service status 2>&1 | head -1)
    case "$st" in
        *running*) : ;;
        *) return 0 ;;
    esac
    log "servidor de fundo ativo — reiniciando limpo"
    opencode service stop >/dev/null 2>&1
    for _ in $(seq 1 10); do
        opencode service status 2>&1 | grep -qi running || return 0
        sleep 1
    done
    pid=$(pgrep -f 'opencode.*(serve|service)' | head -1)
    [ -n "${pid:-}" ] && kill -9 "$pid" 2>/dev/null
    sleep 1
    return 0
}

rede_ruim() {
    local agora ult
    agora=$(date +%s)
    ult=$(cat "$STATE/rede.ts" 2>/dev/null || echo 0)
    [ $((agora - ult)) -lt 30 ] && return 0
    echo "$agora" > "$STATE/rede.ts"
    log "rede caiu — reerguendo $EGRESS (a TUI continua, a porta e' a mesma)"
    ( girar ) >/dev/null 2>&1 &
}

abrir() {
    local modo="${1:-novo}"
    servico_limpo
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
    [ "$modo" = continuar ] && args=(-c)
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
    abrir|"") abrir novo ;;
    novo) abrir novo ;;
    continuar|continuar-ultima) abrir continuar ;;
    sessoes|sessions) opencode session list -n 20 2>&1 | head -30 ;;
    apagar|delete)
        [ -z "${2:-}" ] && { printf 'uso: turkia apagar <id>   (veja em: turkia sessoes)\n'; exit 2; }
        opencode session delete "$2" ;;
    servico)
        case "${2:-status}" in
            stop|limpar) servico_limpo; opencode service status 2>&1 | head -2 ;;
            *) opencode service status 2>&1 | head -2 ;;
        esac ;;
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

  turkia                 abre o opencode em conversa nova
  turkia continuar       retoma a ultima conversa
  turkia sessoes         lista as conversas salvas
  turkia apagar <id>     apaga uma conversa
  turkia servico         estado do servidor de fundo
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
