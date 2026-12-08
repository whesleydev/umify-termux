#!/usr/bin/env bash
# oci · launcher do opencode com egress selecionavel (tor, warp, proxy) e retomada
set -uo pipefail

STATE="${OCI_STATE:-$HOME/.config/oci}"
CONF="$STATE/config.env"
LOG="$STATE/oci.log"
PIDF="$STATE/oci.pids"
mkdir -p "$STATE"
[ -f "$CONF" ] || printf 'EGRESS=tor\nTARGET=auto\n' > "$CONF"
# shellcheck disable=SC1090
. "$CONF"

C0=$'\033[0m'; B=$'\033[1m'; DIM=$'\033[2;37m'
CY=$'\033[1;36m'; GR=$'\033[1;32m'; YE=$'\033[1;33m'; RD=$'\033[1;31m'; WH=$'\033[1;37m'

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
salvar() { printf 'EGRESS=%s\nTARGET=%s\n' "$EGRESS" "${TARGET:-auto}" > "$CONF"; }

SOCKS_PORT=40000
HTTP_PORT=40001

porta_aberta() { (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && { exec 3<&- 3>&-; return 0; }; return 1; }

ip_atual() {
    local ip
    ip=$(curl -fsS -m 12 --socks5-hostname "127.0.0.1:$SOCKS_PORT" https://api.ipify.org 2>/dev/null) || \
    ip=$(curl -fsS -m 12 --proxy "http://127.0.0.1:$HTTP_PORT" https://api.ipify.org 2>/dev/null) || \
    ip=$(curl -fsS -m 10 https://api.ipify.org 2>/dev/null)
    printf '%s' "${ip:-?}"
}

matar_tudo() {
    [ -f "$PIDF" ] || return 0
    while read -r p; do [ -n "$p" ] && kill "$p" 2>/dev/null; done < "$PIDF"
    : > "$PIDF"
}

# ---------------------------------------------------------------- tor
tor_subir() {
    pgrep -x tor >/dev/null 2>&1 || { tor -f /etc/tor/torrc >/dev/null 2>&1 & echo $! >> "$PIDF"; }
    pgrep -x privoxy >/dev/null 2>&1 || { privoxy /etc/privoxy/config >/dev/null 2>&1 & echo $! >> "$PIDF"; }
    for _ in $(seq 1 45); do porta_aberta 9050 && break; sleep 1; done
    if ! porta_aberta 9050; then
        printf '%s tor nao abriu a 9050. veja /var/log/tor/notices.log\n' "$RD" >&2
        return 1
    fi
    # switchboard: porta fixa -> tor
    pkill -f "socat.*$SOCKS_PORT" 2>/dev/null
    socat TCP-LISTEN:$SOCKS_PORT,fork,reuseaddr TCP:127.0.0.1:9050 >/dev/null 2>&1 & echo $! >> "$PIDF"
    socat TCP-LISTEN:$HTTP_PORT,fork,reuseaddr TCP:127.0.0.1:8118 >/dev/null 2>&1 & echo $! >> "$PIDF"
    sleep 1
}

tor_girar() {
    local cookie=/var/lib/tor/control_auth_cookie
    [ -r "$cookie" ] || return 3
    python3 - "$cookie" <<'PY' 2>/dev/null || return 3
import socket, sys, binascii
c = open(sys.argv[1], 'rb').read()
s = socket.create_connection(("127.0.0.1", 9051), timeout=8)
s.sendall(b'AUTHENTICATE ' + binascii.hexlify(c) + b'\r\n')
if not s.recv(256).startswith(b'250'): sys.exit(3)
s.sendall(b'SIGNAL NEWNYM\r\n')
sys.exit(0 if s.recv(256).startswith(b'250') else 3)
PY
}

# ---------------------------------------------------------------- warp
warp_subir() {
    command -v wgcf >/dev/null 2>&1 || { printf '%s wgcf ausente (turki ubuntu provisiona)\n' "$RD" >&2; return 1; }
    command -v wireproxy >/dev/null 2>&1 || { printf '%s wireproxy ausente\n' "$RD" >&2; return 1; }
    local d="$STATE/warp"
    mkdir -p "$d"
    cd "$d" || return 1
    [ -f wgcf-account.toml ] || wgcf register --accept-tos >/dev/null 2>&1
    wgcf generate >/dev/null 2>&1
    [ -f wgcf-profile.conf ] || { printf '%s perfil do warp nao gerou\n' "$RD" >&2; return 1; }
    awk -v p="$SOCKS_PORT" '
        BEGIN{print "[Interface]"}
        /^PrivateKey/{print; next}
        /^Address/{print; next}
        /^DNS/{print; next}
        /^MTU/{print; next}
        /^PublicKey/{print; next}
        /^Endpoint/{ep=$0; print; next}
        END{print ""; print "[Socks5]"; print "BindAddress = 127.0.0.1:" p}
    ' wgcf-profile.conf > wireproxy.conf
    pkill -f "wireproxy -c" 2>/dev/null
    wireproxy -c wireproxy.conf >/dev/null 2>&1 & echo $! >> "$PIDF"
    for _ in $(seq 1 25); do porta_aberta "$SOCKS_PORT" && break; sleep 1; done
    porta_aberta "$SOCKS_PORT" || { printf '%s wireproxy nao abriu\n' "$RD" >&2; return 1; }
    pkill -f "socat.*$HTTP_PORT" 2>/dev/null
    socat TCP-LISTEN:$HTTP_PORT,fork,reuseaddr TCP:127.0.0.1:$SOCKS_PORT >/dev/null 2>&1 & echo $! >> "$PIDF"
    sleep 1
}

warp_girar() {
    local d="$STATE/warp"
    rm -f "$d/wgcf-account.toml" "$d/wgcf-profile.conf"
    pkill -f "wireproxy -c" 2>/dev/null
    sleep 1
    warp_subir
}

# ---------------------------------------------------------------- egress
subir_egress() {
    matar_tudo
    case "${EGRESS:-tor}" in
        tor)   tor_subir ;;
        warp)  warp_subir ;;
        proxy) : ;;
        none)  : ;;
    esac
}

girar() {
    case "${EGRESS:-tor}" in
        tor)  tor_girar && log "tor: newnym" ;;
        warp) warp_girar && log "warp: conta nova" ;;
        proxy) log "proxy: nada a girar" ;;
        none) log "none: nada a girar" ;;
    esac
    sleep 2
    printf '  ip agora: %s\n' "$(ip_atual)"
}

exportar_proxy() {
    case "${EGRESS:-tor}" in
        tor|warp)
            export ALL_PROXY="socks5://127.0.0.1:$SOCKS_PORT"
            export all_proxy="$ALL_PROXY"
            export HTTP_PROXY="http://127.0.0.1:$HTTP_PORT" HTTPS_PROXY="http://127.0.0.1:$HTTP_PORT"
            export http_proxy="$HTTP_PROXY" https_proxy="$HTTPS_PROXY"
            ;;
        proxy)
            export ALL_PROXY="${PROXY_URL:-}" all_proxy="${PROXY_URL:-}"
            export HTTP_PROXY="${PROXY_URL:-}" HTTPS_PROXY="${PROXY_URL:-}"
            export http_proxy="${PROXY_URL:-}" https_proxy="${PROXY_URL:-}"
            ;;
        *) : ;;
    esac
}

# ---------------------------------------------------------------- vigia
PAT_ROTATE_DEF='usage limit|out of usage|insufficient credits|payment required|ip (is )?blocked|blocked ip|403.*region|region.*403|quota.?exceeded'
PAT_NOOP_DEF='compaction|context length exceeded|maximum context|model not found|invalid model|content policy'
PAT_TLS_DEF='ssl handshake failed|net_error -[0-9]+|certificate verify failed|unexpected eof'

rodar_com_vigia() {
    local saida="$STATE/run.log"
    : > "$saida"
    ( exportar_proxy; exec "$@" ) 2>&1 | tee -a "$saida" &
    local tp=$!
    echo "$tp" >> "$PIDF"
    local giros=0
    while kill -0 "$tp" 2>/dev/null; do
        sleep 3
        if grep -Eqi "($PAT_ROTATE_DEF|$PAT_TLS_DEF)" "$saida"; then
            if grep -Eqi "($PAT_NOOP_DEF)" "$saida"; then
                : # erro que rotação nao resolve
            else
                giros=$((giros+1))
                printf '\n%s↻ limite detectado, girando (%s) — giro %s%s\n' "$YE" "${EGRESS}" "$giros" "$C0"
                girar
                sleep 3
                : > "$saida"
            fi
        fi
    done
    wait "$tp" 2>/dev/null
    return 0
}

# ---------------------------------------------------------------- menu
menu() {
    while true; do
        clear 2>/dev/null || true
        printf '%s  oci %s· opencode com egress%s\n\n' "$CY$B" "$DIM" "$C0"
        printf '  egress: %s%s%s\n' "$WH" "${EGRESS:-tor}" "$C0"
        printf '  ip:     %s\n\n' "$(ip_atual)"
        printf '  %s1%s  usar tor\n' "$GR" "$C0"
        printf '  %s2%s  usar warp (cloudflare)\n' "$GR" "$C0"
        printf '  %s3%s  usar proxy proprio\n' "$GR" "$C0"
        printf '  %s4%s  sem proxy\n' "$GR" "$C0"
        printf '  %s5%s  girar ip agora\n' "$GR" "$C0"
        printf '  %s6%s  abrir opencode (tui)\n' "$GR" "$C0"
        printf '  %s7%s  abrir opencode web\n' "$GR" "$C0"
        printf '  %s8%s  ver log\n' "$GR" "$C0"
        printf '  %s0%s  sair\n\n' "$GR" "$C0"
        printf '  escolha: '
        read -r op
        case "$op" in
            1) EGRESS=tor;  salvar; subir_egress; printf '  %stor pronto%s\n' "$GR" "$C0"; read -r -p '  enter ' _ ;;
            2) EGRESS=warp; salvar; subir_egress; printf '  %swarp pronto%s\n' "$GR" "$C0"; read -r -p '  enter ' _ ;;
            3) printf '  url do proxy (socks5:// ou http://): '; read -r u; PROXY_URL="$u"; printf 'PROXY_URL=%s\n' "$u" >> "$CONF"; EGRESS=proxy; salvar; printf '  %sproxy salvo%s\n' "$GR" "$C0"; read -r -p '  enter ' _ ;;
            4) EGRESS=none; salvar; matar_tudo; printf '  sem proxy\n'; read -r -p '  enter ' _ ;;
            5) girar; read -r -p '  enter ' _ ;;
            6) subir_egress; rodar_com_vigia opencode ;;
            7) subir_egress; exportar_proxy; opencode web --hostname 127.0.0.1 --port 4096 ;;
            8) less "$LOG" 2>/dev/null || cat "$LOG" 2>/dev/null ;;
            0) exit 0 ;;
        esac
    done
}

case "${1:-menu}" in
    menu|"") menu ;;
    egress)
        case "${2:-}" in
            tor|warp|proxy|none) EGRESS="$2"; salvar; subir_egress; printf 'egress: %s · ip: %s\n' "$EGRESS" "$(ip_atual)" ;;
            *) printf 'uso: oci egress tor|warp|proxy|none\n' ;;
        esac ;;
    rotate) girar ;;
    status)
        printf 'egress: %s\nip: %s\n' "${EGRESS:-tor}" "$(ip_atual)"
        printf 'tor: %s\nprivoxy: %s\nwireproxy: %s\n' \
            "$(pgrep -x tor >/dev/null && echo ativo || echo parado)" \
            "$(pgrep -x privoxy >/dev/null && echo ativo || echo parado)" \
            "$(pgrep -f 'wireproxy -c' >/dev/null && echo ativo || echo parado)" ;;
    run) shift; subir_egress; rodar_com_vigia opencode run "$@" ;;
    web) subir_egress; exportar_proxy; exec opencode web --hostname 127.0.0.1 --port 4096 ;;
    serve) subir_egress; exportar_proxy; exec opencode serve --hostname 127.0.0.1 --port 4096 ;;
    log) tail -n 40 "$LOG" 2>/dev/null || echo "sem log" ;;
    stop) matar_tudo; pkill -x tor 2>/dev/null; pkill -x privoxy 2>/dev/null; pkill -f 'wireproxy -c' 2>/dev/null; echo parado ;;
    ajuda|help|-h|--help)
        cat <<'TXT'
oci — opencode com egress selecionavel

  oci                      menu interativo
  oci egress tor|warp|proxy|none
  oci rotate               gira o ip agora
  oci status               estado das rotas
  oci run "mensagem"       opencode run com vigia de limite
  oci web                  opencode web em 127.0.0.1:4096
  oci serve                servidor headless
  oci log                  ultimas linhas do log
  oci stop                 derruba tudo
TXT
        ;;
    *) printf 'comando desconhecido: %s (oci ajuda)\n' "$1" ;;
esac
