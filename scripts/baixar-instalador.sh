#!/data/data/com.termux/files/usr/bin/bash
# baixa o instalador universal (mediafire) e confere o sha256 conhecido
set -uo pipefail
CACHE="${HOME}/.cache/turki"
ARQ="$CACHE/instalar-termux"
SHA_ESPERADO="6fdd58aa1a868f8ff574d1ac5d6b081582d25625715dbe913002b7f3961978e2"
URL_PAGINA="https://www.mediafire.com/file/w7i400bno0nauvq/instalar-termux/file?dkey=xn76yqf4cld&r=1024"
mkdir -p "$CACHE"

if [ -f "$ARQ" ]; then
    ATUAL="$(sha256sum "$ARQ" | cut -d' ' -f1)"
    if [ "$ATUAL" = "$SHA_ESPERADO" ]; then
        echo "ja tenho: $ARQ (sha256 confere)"
        exit 0
    fi
    echo "sha256 diferente do conhecido, baixando de novo"
fi

echo "› abrindo a pagina do mediafire"
DIRETO="$(curl -sL -A 'Mozilla/5.0 (Linux; Android 14)' "$URL_PAGINA" \
    | grep -oE 'https://download[^"]*mediafire[^"]*' | head -1)"
if [ -z "$DIRETO" ]; then
    echo "nao achei o link direto — o mediafire mudou a pagina ou pediu captcha"
    echo "baixe na mao e salve em: $ARQ"
    exit 1
fi

echo "› baixando"
curl -L -A 'Mozilla/5.0 (Linux; Android 14)' "$DIRETO" -o "$ARQ.part" --progress-bar || exit 1
mv "$ARQ.part" "$ARQ"
chmod 700 "$ARQ"

ATUAL="$(sha256sum "$ARQ" | cut -d' ' -f1)"
if [ "$ATUAL" = "$SHA_ESPERADO" ]; then
    echo "sha256 confere: $ATUAL"
else
    echo "ATENCAO: sha256 diferente"
    echo "  esperado: $SHA_ESPERADO"
    echo "  obtido:   $ATUAL"
    echo "o arquivo mudou no servidor ou veio corrompido. nao vou executar nada."
    exit 2
fi
echo "pronto: $ARQ"
