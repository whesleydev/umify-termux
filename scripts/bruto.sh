#!/data/data/com.termux/files/usr/bin/bash
# roda o instalador universal baixado (terceiro, opaco) com o ambiente preparado
set -uo pipefail
ARQ="${HOME}/.cache/turki/instalar-termux"
if [ ! -x "$ARQ" ]; then
    echo "instalador ausente. rode: turki baixar-instalador"
    exit 1
fi
echo "instalador: $ARQ"
echo "sha256:     $(sha256sum "$ARQ" | cut -d' ' -f1)"
echo "tipo:       $(head -c 20 "$ARQ" | tr -d '\0' | head -1)"
echo
echo "isto executa um binario de terceiro que extrai e roda um payload proprio."
echo "siga as instrucoes dele na tela. ctrl+c sai."
read -r -p "enter para continuar " _
exec "$ARQ" "$@"
