#!/data/data/com.termux/files/usr/bin/bash
# instala o opencode infinite dentro do debian (proot), com sha256 conferido
set -uo pipefail
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
DISTRO="${TURKI_DISTRO:-debian}"
RAW="https://gitlab.com/jekooo/opencode-infinite/-/raw/main"
azul() { printf '\033[38;5;39m%s\033[0m\n' "$*"; }
ok()   { printf '\033[38;5;42m  ok  \033[0m%s\n' "$*"; }
erro() { printf '\033[38;5;203m  !!  \033[0m%s\n' "$*"; }

command -v proot-distro >/dev/null 2>&1 || pkg install -y proot-distro >/dev/null 2>&1
if ! proot-distro list --installed 2>/dev/null | grep -qi "$DISTRO"; then
    azul "› debian ausente, provisionando primeiro"
    bash "$PREFIX/share/turki/debian-proot.sh" || exit 1
fi

azul "› instalando opencode v2 + launcher infinite"
proot-distro login "$DISTRO" --shared-tmp -- /bin/bash -lc '
set -u
export DEBIAN_FRONTEND=noninteractive
apt-get install -y -qq curl ca-certificates jq >/dev/null

# node 22 oficial (o de repositorio do debian e antigo demais para o opencode)
if ! command -v node >/dev/null 2>&1 || [ "$(node -v | cut -c2-3)" -lt 20 ]; then
    ARCH=$(uname -m); case "$ARCH" in aarch64|arm64) NP=arm64;; x86_64) NP=x64;; esac
    VER=$(curl -fsSL https://nodejs.org/dist/index.json | jq -r "[.[]|select(.lts!=false)][0].version")
    curl -fsSL -o /tmp/node.tar.xz "https://nodejs.org/dist/$VER/node-$VER-linux-$NP.tar.xz"
    tar xJf /tmp/node.tar.xz -C /usr/local --strip-components=1
    rm -f /tmp/node.tar.xz
    echo "  node $(node -v)"
fi

if [ ! -x "$HOME/.opencode/bin/opencode" ]; then
    curl -fsSL -o /tmp/oc-install.sh https://opencode.ai/v2/install
    bash /tmp/oc-install.sh
    rm -f /tmp/oc-install.sh
fi
export PATH="$HOME/.opencode/bin:$PATH"
opencode --version >/dev/null 2>&1 && echo "  opencode $(opencode --version | head -1)"

cd "$HOME"
curl -fsSL -o opencode-infinite.sh "'"$RAW"'/opencode-infinite.sh"
curl -fsSL -o SHA256SUMS "'"$RAW"'/SHA256SUMS"
if grep -F "opencode-infinite.sh" SHA256SUMS > /tmp/sums.txt 2>/dev/null && [ -s /tmp/sums.txt ]; then
    if sha256sum -c /tmp/sums.txt >/dev/null 2>&1; then
        echo "  sha256 do launcher confere"
    else
        echo "  sha256 NAO confere — abortando" >&2; exit 3
    fi
else
    echo "  SHA256SUMS sem entrada do launcher — abortando" >&2; exit 4
fi
chmod +x opencode-infinite.sh
install -m755 opencode-infinite.sh /usr/local/bin/opencode-infinite
mkdir -p "$HOME/.config/opencode/agent" "$HOME/.local/bin"
echo "  launcher em /usr/local/bin/opencode-infinite"
echo "  versao: $(opencode-infinite --version 2>/dev/null | head -1)"
'
RC=$?
if [ $RC -ne 0 ]; then erro "instalacao falhou (codigo $RC)"; exit $RC; fi
ok "opencode infinite pronto dentro do $DISTRO"

azul ""
azul "uso:"
echo "  turki infinite              abre o launcher (menu de egress, rotação, retomada)"
echo "  turki infinite --help       opções"
echo "  turki debian                shell normal dentro do debian"
