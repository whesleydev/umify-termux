#!/data/data/com.termux/files/usr/bin/bash
# prepara o ubuntu no proot-distro e roda o instalador de dentro dele
set -uo pipefail
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
DISTRO="${TURKI_DISTRO:-ubuntu}"
AQUI="$(cd "$(dirname "$0")" && pwd)"
azul() { printf '\033[38;5;39m%s\033[0m\n' "$*"; }
ok()   { printf '\033[38;5;42m  ok  \033[0m%s\n' "$*"; }
erro() { printf '\033[38;5;203m  !!  \033[0m%s\n' "$*"; }

command -v proot-distro >/dev/null 2>&1 || pkg install -y proot-distro >/dev/null 2>&1
command -v proot-distro >/dev/null 2>&1 || { erro "proot-distro ausente"; exit 1; }

if ! proot-distro list --installed 2>/dev/null | grep -qi "$DISTRO"; then
    azul "› instalando $DISTRO"
    proot-distro install "$DISTRO" || { erro "falhou"; exit 1; }
    ok "$DISTRO instalado"
else
    ok "$DISTRO ja instalado"
fi

INSTALADOR="$AQUI/../install-ubuntu.sh"
if [ ! -f "$INSTALADOR" ]; then
    erro "install-ubuntu.sh nao encontrado em $AQUI/.."
    exit 1
fi
cp "$INSTALADOR" "$PREFIX/tmp/install-ubuntu.sh"

azul "› rodando o instalador dentro do $DISTRO"
proot-distro login "$DISTRO" --shared-tmp -- bash /tmp/install-ubuntu.sh
RC=$?
[ $RC -ne 0 ] && { erro "instalador saiu com $RC"; exit $RC; }

azul "› atalho"
cat > "$PREFIX/bin/turki-ubuntu" <<'WRAP'
#!/data/data/com.termux/files/usr/bin/bash
exec proot-distro login "${TURKI_DISTRO:-ubuntu}" --shared-tmp -- /bin/bash -l
WRAP
chmod +x "$PREFIX/bin/turki-ubuntu"
ok "turki-ubuntu instalado"
azul ""
echo "  turki ubuntu       entra no ubuntu"
echo "  turkia             (dentro do ubuntu) abre a interface"
