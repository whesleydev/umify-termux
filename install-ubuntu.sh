#!/usr/bin/env bash
# install-ubuntu.sh · roda DENTRO do ubuntu (proot) como root.
#   proot-distro login ubuntu
#   bash install-ubuntu.sh
# instala tudo, configura tor/warp e deixa o comando turkia.
set -uo pipefail

VER="1.0.0"
C0=$'\033[0m'; B=$'\033[1m'; D=$'\033[2;37m'
CY=$'\033[38;5;45m'; GR=$'\033[38;5;42m'; YE=$'\033[38;5;214m'; RD=$'\033[38;5;203m'
PASSO=0; TOTAL=9; FALHAS=0

titulo() { PASSO=$((PASSO+1)); printf '\n%s[%s/%s]%s %s\n' "$CY$B" "$PASSO" "$TOTAL" "$C0" "$*"; }
ok()     { printf '  %s✓%s %s\n' "$GR" "$C0" "$*"; }
aviso()  { printf '  %s!%s %s\n' "$YE" "$C0" "$*"; }
falhou() { printf '  %s✗%s %s\n' "$RD" "$C0" "$*"; FALHAS=$((FALHAS+1)); }
tem()    { command -v "$1" >/dev/null 2>&1; }
versao() { "$1" --version 2>&1 | head -1 | cut -c1-60; }

printf '%s\n' "$CY$B"
printf '  turkia %s · instalador dentro do ubuntu\n' "$VER"
printf '%s\n' "$C0"
printf '  %sroot: %s\n' "$D" "$(id -u)"
printf '  %ssistema: %s\n' "$D" "$(. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")"
printf '  %sarch: %s%s\n' "$D" "$(uname -m)" "$C0"

if [ "$(id -u)" != 0 ]; then
    printf '\n%srode como root (no proot-distro login você já é root)%s\n' "$RD" "$C0"
    exit 1
fi
if [ "${PREFIX:-}" = "/data/data/com.termux/files/usr" ]; then
    printf '\n%sisso aqui é o termux, não o ubuntu. entre com: proot-distro login ubuntu%s\n' "$RD" "$C0"
    exit 1
fi
export DEBIAN_FRONTEND=noninteractive
export APT_LISTCHANGES_FRONTEND=none

titulo "pacotes base"
apt-get update -qq 2>/dev/null
apt-get install -y -qq --no-install-recommends \
    curl wget ca-certificates git gnupg unzip zip tar xz-utils zstd \
    less nano vim tmux zsh fzf ripgrep fd-find jq bc procps net-tools dnsutils iproute2 \
    python3 python3-pip python3-venv build-essential pkg-config \
    tor privoxy socat file tree iputils-ping >/dev/null 2>&1
if tem curl && tem jq && tem socat && tem tor; then
    ok "base ok · $(. /etc/os-release && echo "$VERSION_ID")"
else
    falhou "algum pacote base nao instalou"
fi

titulo "node 22"
if tem node && [ "$(node -v | cut -c2-3)" -ge 20 ] 2>/dev/null; then
    ok "node $(node -v) ja presente"
else
    if curl -fsSL https://deb.nodesource.com/setup_22.x 2>/dev/null | bash - >/dev/null 2>&1 && \
       apt-get install -y -qq nodejs >/dev/null 2>&1; then
        ok "node $(node -v) · npm $(npm -v)"
    else
        A=$(uname -m); case "$A" in aarch64|arm64) A=arm64;; x86_64) A=x64;; esac
        V=$(curl -fsSL https://nodejs.org/dist/index.json 2>/dev/null | jq -r '[.[]|select(.lts!=false)][0].version' 2>/dev/null)
        if [ -n "${V:-}" ] && curl -fsSL -o /tmp/node.tar.xz "https://nodejs.org/dist/$V/node-$V-linux-$A.tar.xz"; then
            tar xJf /tmp/node.tar.xz -C /usr/local --strip-components=1 && rm -f /tmp/node.tar.xz
            ok "node $(node -v) (tarball oficial)"
        else
            falhou "node nao instalou"
        fi
    fi
fi

titulo "pnpm e gemini cli"
npm install -g pnpm >/dev/null 2>&1 && ok "pnpm $(pnpm -v)" || falhou "pnpm"
npm install -g @google/gemini-cli >/dev/null 2>&1 && ok "gemini $(gemini --version 2>/dev/null | head -1)" || aviso "gemini cli falhou (opcional)"

titulo "opencode"
if tem opencode; then
    ok "opencode $(versao opencode) ja presente"
else
    if curl -fsSL -o /tmp/oc.sh https://opencode.ai/v2/install 2>/dev/null && bash /tmp/oc.sh >/dev/null 2>&1; then
        rm -f /tmp/oc.sh
        export PATH="$HOME/.opencode/bin:/usr/local/bin:$PATH"
        grep -q '.opencode/bin' "$HOME/.bashrc" 2>/dev/null || echo 'export PATH="$HOME/.opencode/bin:$PATH"' >> "$HOME/.bashrc"
        tem opencode && ok "opencode $(versao opencode)" || falhou "opencode nao entrou no PATH"
    else
        falhou "opencode nao instalou"
    fi
fi
export PATH="$HOME/.opencode/bin:/usr/local/bin:$PATH"

titulo "tor e privoxy"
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
ok "torrc e privoxy escritos (9050 socks, 9051 controle, 8118 http)"

titulo "warp (wgcf + wireproxy)"
A=$(uname -m); case "$A" in aarch64|arm64) A=arm64;; x86_64) A=amd64;; esac
mkdir -p /opt/warp
if [ ! -x /opt/warp/wgcf ]; then
    V=$(curl -fsSL https://api.github.com/repos/ViRb3/wgcf/releases/latest 2>/dev/null | jq -r .tag_name 2>/dev/null | tr -d v)
    if [ -n "${V:-}" ] && curl -fsSL -o /opt/warp/wgcf "https://github.com/ViRb3/wgcf/releases/download/v$V/wgcf_${V}_linux_${A}" 2>/dev/null; then
        chmod +x /opt/warp/wgcf
        ok "wgcf $V"
    else
        falhou "wgcf nao baixou"
    fi
else
    ok "wgcf ja presente"
fi
if [ ! -x /opt/warp/wireproxy ]; then
    V=$(curl -fsSL https://api.github.com/repos/windtf/wireproxy/releases/latest 2>/dev/null | jq -r .tag_name 2>/dev/null | tr -d v)
    if [ -n "${V:-}" ] && curl -fsSL -o /tmp/wp.tgz "https://github.com/windtf/wireproxy/releases/download/v$V/wireproxy_linux_${A}.tar.gz" 2>/dev/null; then
        tar xzf /tmp/wp.tgz -C /opt/warp 2>/dev/null; rm -f /tmp/wp.tgz
        chmod +x /opt/warp/wireproxy 2>/dev/null
        ok "wireproxy $V"
    else
        falhou "wireproxy nao baixou"
    fi
else
    ok "wireproxy ja presente"
fi
ln -sf /opt/warp/wgcf /usr/local/bin/wgcf 2>/dev/null
ln -sf /opt/warp/wireproxy /usr/local/bin/wireproxy 2>/dev/null

titulo "presets de agente"
mkdir -p "$HOME/.config/opencode/agent"
if curl -fsSL -o "$HOME/.config/opencode/agent/Jailbreak.md" \
    https://raw.githubusercontent.com/whesleydev/umify-termux/main/vendor/agent-Jailbreak.md 2>/dev/null; then
    ok "Jailbreak.md instalado"
else
    aviso "preset nao baixou (sem rede ou repo privado) — o resto segue"
fi

titulo "interface turkia"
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
if [ -x /usr/local/bin/turkia ]; then
    ok "turkia em /usr/local/bin/turkia"
else
    falhou "turkia nao foi escrito"
fi

titulo "verificacao final"
export PATH="$HOME/.opencode/bin:/usr/local/bin:$PATH"
for t in curl git python3 node npm pnpm opencode tor privoxy socat wgcf wireproxy jq; do
    if tem "$t"; then
        printf '  %s✓%s %-10s %s\n' "$GR" "$C0" "$t" "$(versao "$t")"
    else
        printf '  %s✗%s %-10s ausente\n' "$RD" "$C0" "$t"
    fi
done

printf '\n'
if [ "$FALHAS" -eq 0 ]; then
    printf '%s  pronto.%s\n\n' "$GR$B" "$C0"
else
    printf '%s  %s etapa(s) com falha — o que faltou esta marcado acima.%s\n\n' "$YE$B" "$FALHAS" "$C0"
fi
printf '  digite:  %sturkia%s\n\n' "$WH" "$C0"
printf '  %sprimeiro abre o menu. escolha a saída (tor, warp, proxy, direto),\n' "$D"
printf '  depois "abrir opencode". o giro de ip é automático quando bate limite.%s\n\n' "$C0"
