#!/data/data/com.termux/files/usr/bin/bash
# umify-termux · instalador do sistema bruto no Termux
# sem proot, sem rootfs, sem sandbox: tudo roda nativo no bionic
set -uo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME_DIR="${HOME:-/data/data/com.termux/files/home}"
RAIZ="$(cd "$(dirname "$0")" && pwd)"
ETC="$PREFIX/etc"
CFG="$HOME_DIR/.config/turki"

azul() { printf '\033[38;5;39m%s\033[0m\n' "$*"; }
ok()   { printf '\033[38;5;42m  ok  \033[0m%s\n' "$*"; }
erro() { printf '\033[38;5;203m  !!  \033[0m%s\n' "$*"; }

if [ ! -d "$PREFIX" ]; then
    erro "isto roda dentro do Termux (F-Droid ou GitHub). PREFIX nao encontrado."
    exit 1
fi

azul "umify-termux · ambiente bruto"
azul "prefix: $PREFIX"

azul "› pacotes base"
export DEBIAN_FRONTEND=noninteractive
pkg update -y >/dev/null 2>&1 || erro "pkg update falhou (troque o espelho com termux-change-repo)"

BASE="bash coreutils findutils grep sed gawk curl wget git openssh gnupg make cmake clang pkg-config
unzip zip tar xz-utils zstd less nano vim htop procps net-tools dnsutils iproute2 socat
netcat-openbsd jq bc tmux zsh fzf ripgrep fd python nodejs-lts which file tree openssl ca-certificates"

for p in $BASE; do
    if ! dpkg -s "$p" >/dev/null 2>&1; then
        pkg install -y "$p" >/dev/null 2>&1 && ok "$p" || erro "$p"
    fi
done

azul "› rede de anonimato: tor, privoxy, proxychains"
for p in tor privoxy proxychains-ng; do
    dpkg -s "$p" >/dev/null 2>&1 || pkg install -y "$p" >/dev/null 2>&1
    dpkg -s "$p" >/dev/null 2>&1 && ok "$p" || erro "$p (opcional)"
done

azul "› node e npm"
NODE_V="$(node -v 2>/dev/null || echo nenhum)"
ok "node $NODE_V"
if ! command -v npm >/dev/null 2>&1; then
    pkg install -y nodejs >/dev/null 2>&1 && ok "nodejs" || erro "nodejs"
fi

azul "› pnpm"
if ! command -v pnpm >/dev/null 2>&1; then
    npm install -g pnpm >/dev/null 2>&1 && ok "pnpm $(pnpm -v 2>/dev/null)" || erro "pnpm"
else
    ok "pnpm $(pnpm -v)"
fi

azul "› opencode (binario estatico musl, roda direto no android)"
if ! command -v opencode >/dev/null 2>&1; then
    VER="$(curl -fsSL https://registry.npmjs.org/opencode-linux-arm64-musl/latest | jq -r .version 2>/dev/null)"
    if [ -n "${VER:-}" ] && [ "$VER" != "null" ]; then
        TMP="$(mktemp -d)"
        if curl -fsSL "https://registry.npmjs.org/opencode-linux-arm64-musl/-/opencode-linux-arm64-musl-$VER.tgz" \
            | tar xz -C "$TMP" 2>/dev/null && [ -f "$TMP/package/bin/opencode" ]; then
            install -m755 "$TMP/package/bin/opencode" "$PREFIX/bin/opencode"
            ok "opencode $VER"
        else
            erro "download do opencode falhou"
        fi
        rm -rf "$TMP"
    else
        erro "nao achei a versao do opencode no npm"
    fi
else
    ok "opencode $(opencode --version 2>/dev/null | head -1)"
fi

azul "› gemini cli"
if ! command -v gemini >/dev/null 2>&1; then
    npm install -g @google/gemini-cli >/dev/null 2>&1 && ok "gemini $(gemini --version 2>/dev/null | head -1)" || erro "gemini (npm)"
else
    ok "gemini presente"
fi

azul "› configuracao do tor"
mkdir -p "$PREFIX/var/lib/tor" "$PREFIX/var/log/tor"
chmod 700 "$PREFIX/var/lib/tor"
cat > "$ETC/tor/torrc" <<'TORRC'
SocksPort 127.0.0.1:9050
ControlPort 127.0.0.1:9051
CookieAuthentication 1
CookieAuthFile /data/data/com.termux/files/usr/var/lib/tor/control_auth_cookie
CookieAuthFileGroupReadable 1
DataDirectory /data/data/com.termux/files/usr/var/lib/tor
Log notice file /data/data/com.termux/files/usr/var/log/tor/notices.log
RunAsDaemon 0
TORRC
ok "torrc"

azul "› configuracao do privoxy"
mkdir -p "$ETC/privoxy"
cat > "$ETC/privoxy/config" <<'PRIV'
listen-address 127.0.0.1:8118
forward-socks5t / 127.0.0.1:9050 .
confdir /data/data/com.termux/files/usr/etc/privoxy
logdir /data/data/com.termux/files/usr/var/log/privoxy
PRIV
mkdir -p "$PREFIX/var/log/privoxy"
ok "privoxy"

azul "› proxychains"
cat > "$ETC/proxychains.conf" <<'PXC'
strict_chain
proxy_dns
tcp_read_time_out 15000
tcp_connect_time_out 8000
[ProxyList]
socks5 127.0.0.1 9050
PXC
ok "proxychains"

azul "› comandos do turki"
mkdir -p "$CFG" "$HOME_DIR/.local/bin" "$HOME_DIR/work"
for f in turki start-agent agent-net; do
    install -m755 "$RAIZ/bin/$f" "$PREFIX/bin/$f"
    ok "$f"
done
install -m644 "$RAIZ/scripts/deepseek-chat.mjs" "$PREFIX/lib/turki-deepseek.mjs" 2>/dev/null || {
    mkdir -p "$PREFIX/lib"; install -m644 "$RAIZ/scripts/deepseek-chat.mjs" "$PREFIX/lib/turki-deepseek.mjs"; }
mkdir -p "$PREFIX/share/turki"
install -m755 "$RAIZ/install-ubuntu.sh" "$PREFIX/share/turki/install-ubuntu.sh" 2>/dev/null || true
for f in ubuntu-proot.sh debian-proot.sh baixar-instalador.sh bruto.sh infinite.sh oci.sh; do
    install -m755 "$RAIZ/scripts/$f" "$PREFIX/share/turki/$f"
done
install -m755 "$RAIZ/scripts/verify.sh" "$PREFIX/bin/turki-verify"
install -m755 "$RAIZ/scripts/tor-rotate.sh" "$PREFIX/bin/turki-rotate"
ok "turki, start-agent, agent-net, turki-verify, turki-rotate"

azul "› zsh como shell padrao"
if [ -f "$HOME_DIR/.zshrc" ] && ! grep -q 'umify-termux' "$HOME_DIR/.zshrc" 2>/dev/null; then
    cp "$HOME_DIR/.zshrc" "$HOME_DIR/.zshrc.antes-umify"
fi
cat > "$HOME_DIR/.zshrc" <<'ZSHRC'
# umify-termux
export PATH="$PREFIX/bin:$HOME/.local/bin:$PATH"
export EDITOR=nano
HISTFILE="$HOME/.zsh_history"
HISTSIZE=5000
SAVEHIST=5000
setopt inc_append_history share_history
alias ll='ls -lah'
alias gs='git status -sb'
alias oc='opencode'
alias tk='turki'
autoload -U colors && colors
PROMPT='%F{39}%n%f %F{240}%~%f %F{42}❯%f '
if command -v fzf >/dev/null 2>&1; then
  source <(fzf --zsh) 2>/dev/null
fi
ZSHRC
ok ".zshrc"

azul "› acesso ao armazenamento compartilhado"
if [ ! -d "$HOME_DIR/storage" ]; then
    echo "  (o Termux vai pedir permissao de arquivos)"
    termux-setup-storage >/dev/null 2>&1 || true
fi

azul "› verificacao final"
"$PREFIX/bin/turki-verify" || true

azul ""
azul "pronto. proximos passos:"
echo "  turki verify                 confere tudo de novo"
echo "  turki net on                 sobe tor + privoxy"
echo "  turki agent                  abre o agente (opencode) em tmux"
echo "  turki chat                   conversa no terminal"
echo "  turki deepseek login         guarda o token da conta do chat"
echo "  turki ubuntu-setup           instala o ubuntu em proot com opencode, tor, warp"
echo "  turki oci                    menu do agente (tor / warp / proxy)"
echo "  turki debian                 entra no debian"
