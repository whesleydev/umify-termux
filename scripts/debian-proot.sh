#!/data/data/com.termux/files/usr/bin/bash
# debian proot: instala o debian via proot-distro e monta o toolchain dentro
set -uo pipefail
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
DISTRO="${TURKI_DISTRO:-debian}"
azul() { printf '\033[38;5;39m%s\033[0m\n' "$*"; }
ok()   { printf '\033[38;5;42m  ok  \033[0m%s\n' "$*"; }
erro() { printf '\033[38;5;203m  !!  \033[0m%s\n' "$*"; }

command -v proot-distro >/dev/null 2>&1 || pkg install -y proot-distro >/dev/null 2>&1
if ! command -v proot-distro >/dev/null 2>&1; then
    erro "proot-distro nao instalou"
    exit 1
fi

if ! proot-distro list --installed 2>/dev/null | grep -qi "$DISTRO"; then
    azul "› baixando e instalando $DISTRO (rootfs oficial, checksum do projeto)"
    proot-distro install "$DISTRO" || { erro "falhou"; exit 1; }
    ok "$DISTRO instalado"
else
    ok "$DISTRO ja instalado"
fi

azul "› provisionando o toolchain dentro do $DISTRO"
proot-distro login "$DISTRO" --shared-tmp -- /bin/bash -lc '
set -u
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
    ca-certificates curl wget git openssh-client gnupg unzip zip tar xz-utils zstd \
    less nano vim tmux zsh fzf ripgrep fd-find jq bc procps net-tools dnsutils \
    python3 python3-pip python3-venv build-essential pkg-config \
    nodejs npm tor privoxy proxychains4 socat file tree >/dev/null

echo "  apt ok"

if ! command -v opencode >/dev/null 2>&1; then
    VER=$(curl -fsSL https://registry.npmjs.org/opencode-linux-arm64-musl/latest | python3 -c "import sys,json;print(json.load(sys.stdin)[\"version\"])" 2>/dev/null)
    if [ -n "$VER" ]; then
        TMP=$(mktemp -d)
        curl -fsSL "https://registry.npmjs.org/opencode-linux-arm64-musl/-/opencode-linux-arm64-musl-$VER.tgz" | tar xz -C "$TMP"
        install -m755 "$TMP/package/bin/opencode" /usr/local/bin/opencode
        rm -rf "$TMP"
        echo "  opencode $VER"
    fi
fi

npm install -g pnpm @google/gemini-cli >/dev/null 2>&1 && echo "  pnpm $(pnpm -v) · gemini instalado"

mkdir -p /var/lib/tor /var/log/tor /var/log/privoxy /root/work
cat > /etc/tor/torrc <<TORRC
SocksPort 127.0.0.1:9050
ControlPort 127.0.0.1:9051
CookieAuthentication 1
CookieAuthFile /var/lib/tor/control_auth_cookie
CookieAuthFileGroupReadable 1
DataDirectory /var/lib/tor
Log notice file /var/log/tor/notices.log
TORRC

cat > /etc/privoxy/config <<PRIV
listen-address 127.0.0.1:8118
forward-socks5t / 127.0.0.1:9050 .
confdir /etc/privoxy
logdir /var/log/privoxy
PRIV

cat > /etc/proxychains4.conf <<PXC
strict_chain
proxy_dns
tcp_read_time_out 15000
tcp_connect_time_out 8000
[ProxyList]
socks5 127.0.0.1 9050
PXC

grep -q "umify" /root/.bashrc 2>/dev/null || cat >> /root/.bashrc <<RC
export PATH=/usr/local/bin:\$PATH
export EDITOR=nano
alias ll="ls -lah"
alias tk="turki"
RC

cat > /usr/local/bin/agent-net <<"AN"
#!/bin/bash
case "${1:-on}" in
  on)  export http_proxy=http://127.0.0.1:8118 https_proxy=http://127.0.0.1:8118 all_proxy=socks5://127.0.0.1:9050
       export HTTP_PROXY=$http_proxy HTTPS_PROXY=$https_proxy ALL_PROXY=$all_proxy
       echo "proxy exportado (http 8118, socks 9050)";;
  off) unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY; echo "proxy removido";;
  run) shift; exec proxychains4 "$@";;
  *) echo "uso: agent-net on|off|run <cmd>";;
esac
AN
chmod +x /usr/local/bin/agent-net

cat > /usr/local/bin/agent-net-up <<"UP"
#!/bin/bash
pgrep -x tor >/dev/null || tor -f /etc/tor/torrc >/dev/null 2>&1 &
pgrep -x privoxy >/dev/null || privoxy /etc/privoxy/config >/dev/null 2>&1 &
for i in $(seq 1 40); do (exec 3<>/dev/tcp/127.0.0.1/9050) 2>/dev/null && { exec 3<&- 3>&-; echo "tor pronto"; exit 0; }; sleep 1; done
echo "tor nao abriu a 9050"; exit 1
UP
chmod +x /usr/local/bin/agent-net-up

echo "  rede: tor, privoxy, proxychains configurados"
echo "  pronto dentro do debian"
'

azul "› atalho"
cat > "$PREFIX/bin/turki-debian" <<'WRAP'
#!/data/data/com.termux/files/usr/bin/bash
# entra no debian (proot) com o workspace compartilhado
DISTRO="${TURKI_DISTRO:-debian}"
exec proot-distro login "$DISTRO" --shared-tmp -- /bin/bash -l
WRAP
chmod +x "$PREFIX/bin/turki-debian"
ok "turki-debian instalado"

azul ""
azul "debian pronto. use:"
echo "  turki debian                 entra no debian"
echo "  turki debian \"apt install x\"  roda um comando e volta"
echo "  dentro dele: agent-net-up    sobe tor + privoxy"
echo "               opencode .       abre o agente"
echo "               gemini           agente do google"
