#!/data/data/com.termux/files/usr/bin/bash
# ubuntu em proot com o toolchain do agente: opencode, tor, warp, node 22
set -uo pipefail
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
DISTRO="${TURKI_DISTRO:-ubuntu}"
azul() { printf '\033[38;5;39m%s\033[0m\n' "$*"; }
ok()   { printf '\033[38;5;42m  ok  \033[0m%s\n' "$*"; }
erro() { printf '\033[38;5;203m  !!  \033[0m%s\n' "$*"; }

command -v proot-distro >/dev/null 2>&1 || pkg install -y proot-distro >/dev/null 2>&1
command -v proot-distro >/dev/null 2>&1 || { erro "proot-distro ausente"; exit 1; }

if ! proot-distro list --installed 2>/dev/null | grep -qi "$DISTRO"; then
    azul "› instalando $DISTRO (rootfs oficial)"
    proot-distro install "$DISTRO" || { erro "falhou"; exit 1; }
    ok "$DISTRO instalado"
else
    ok "$DISTRO ja instalado"
fi

azul "› provisionando"
proot-distro login "$DISTRO" --shared-tmp -- /bin/bash -lc '
set -u
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
  curl wget ca-certificates git openssh-client gnupg unzip zip tar xz-utils zstd \
  less nano vim tmux zsh fzf ripgrep fd-find jq bc procps net-tools dnsutils iproute2 \
  python3 python3-pip python3-venv build-essential pkg-config \
  tor privoxy proxychains4 socat file tree iputils-ping >/dev/null 2>&1
echo "  apt ok ($(lsb_release -ds 2>/dev/null || echo ubuntu))"

ARCH=$(uname -m); case "$ARCH" in aarch64|arm64) A=arm64;; x86_64) A=amd64;; esac

# node 22 oficial
if ! command -v node >/dev/null 2>&1 || [ "$(node -v | cut -c2-3)" -lt 20 ]; then
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash - >/dev/null 2>&1
    apt-get install -y -qq nodejs >/dev/null 2>&1
    echo "  node $(node -v) · npm $(npm -v)"
fi
npm install -g pnpm >/dev/null 2>&1 && echo "  pnpm $(pnpm -v)"

# opencode v2
if [ ! -x "$HOME/.opencode/bin/opencode" ] && ! command -v opencode >/dev/null 2>&1; then
    curl -fsSL -o /tmp/oc-install.sh https://opencode.ai/v2/install
    bash /tmp/oc-install.sh >/dev/null 2>&1
    rm -f /tmp/oc-install.sh
fi
export PATH="$HOME/.opencode/bin:/usr/local/bin:$PATH"
command -v opencode >/dev/null 2>&1 && echo "  opencode $(opencode --version 2>/dev/null | head -1)"

# warp: wgcf gera o perfil, wireproxy expoe socks
mkdir -p /opt/warp
if [ ! -x /opt/warp/wgcf ]; then
    V=$(curl -fsSL https://api.github.com/repos/ViRb3/wgcf/releases/latest | jq -r .tag_name | tr -d v)
    curl -fsSL -o /opt/warp/wgcf "https://github.com/ViRb3/wgcf/releases/download/v$V/wgcf_${V}_linux_${A}"
    chmod +x /opt/warp/wgcf
    echo "  wgcf $V"
fi
if [ ! -x /opt/warp/wireproxy ]; then
    V=$(curl -fsSL https://api.github.com/repos/windtf/wireproxy/releases/latest | jq -r .tag_name | tr -d v)
    curl -fsSL -o /tmp/wp.tgz "https://github.com/windtf/wireproxy/releases/download/v$V/wireproxy_linux_${A}.tar.gz"
    tar xzf /tmp/wp.tgz -C /opt/warp wireproxy 2>/dev/null || tar xzf /tmp/wp.tgz -C /opt/warp
    chmod +x /opt/warp/wireproxy
    rm -f /tmp/wp.tgz
    echo "  wireproxy $V"
fi
ln -sf /opt/warp/wgcf /usr/local/bin/wgcf
ln -sf /opt/warp/wireproxy /usr/local/bin/wireproxy

# tor e privoxy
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

mkdir -p /root/.config/opencode/agent
grep -q umify /root/.bashrc 2>/dev/null || printf "\nexport PATH=/usr/local/bin:\$HOME/.opencode/bin:\$PATH\nalias oci=\"oci\"\n" >> /root/.bashrc
echo "  presets de agente em /root/.config/opencode/agent"
echo "  pronto"
'

RC=$?
[ $RC -ne 0 ] && { erro "provisionamento falhou ($RC)"; exit $RC; }

azul "› atalhos"
cat > "$PREFIX/bin/turki-ubuntu" <<'WRAP'
#!/data/data/com.termux/files/usr/bin/bash
exec proot-distro login "${TURKI_DISTRO:-ubuntu}" --shared-tmp -- /bin/bash -l
WRAP
chmod +x "$PREFIX/bin/turki-ubuntu"
install -m755 "$(dirname "$0")/oci.sh" "$PREFIX/share/turki/oci.sh" 2>/dev/null || true
cp "$(dirname "$0")/oci.sh" "$PREFIX/tmp/oci.sh" 2>/dev/null || cp "$(dirname "$0")/oci.sh" "${TMPDIR:-/tmp}/oci.sh"
proot-distro login "$DISTRO" --shared-tmp -- install -m755 /tmp/oci.sh /usr/local/bin/oci >/dev/null 2>&1
ok "oci instalado dentro do $DISTRO"

# preset de agente (jailbreak) que vem no instalador original
JB="$(dirname "$0")/../vendor/agent-Jailbreak.md"
if [ -f "$JB" ]; then
    cp "$JB" "$PREFIX/tmp/Jailbreak.md"
    proot-distro login "$DISTRO" --shared-tmp -- bash -c 'mkdir -p /root/.config/opencode/agent && install -m644 /tmp/Jailbreak.md /root/.config/opencode/agent/Jailbreak.md' >/dev/null 2>&1
    ok "preset Jailbreak.md no agente"
fi
ok "turki-ubuntu instalado"
azul ""
echo "  turki ubuntu           entra no ubuntu"
echo "  turki oci              menu do agente (tor / warp / proxy)"
