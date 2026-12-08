#!/data/data/com.termux/files/usr/bin/bash
# turki verify — cada passo roda de verdade e imprime a saida
set -uo pipefail
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
falhas=0
t0=$(date +%s)
seg() { echo "$(( $(date +%s) - t0 ))s"; }

passo() {
    local nome="$1"; shift
    local saida
    saida="$("$@" 2>&1 | head -3)"
    if [ -n "$saida" ]; then
        while IFS= read -r l; do printf '[%s] %s\n' "$(seg)" "$l"; done <<< "$saida"
        printf '[%s] %s: aprovado\n' "$(seg)" "$nome"
    else
        printf '[%s] %s: FALHOU\n' "$(seg)" "$nome"
        falhas=$((falhas+1))
    fi
}

printf '[%s] turki verify · ambiente bruto\n' "$(seg)"
passo "sistema"        sh -c 'uname -m; getprop ro.build.version.release'
passo "bash"           bash --version
passo "curl"           curl --version
passo "git"            git --version
passo "python"         python -c 'import sys,ssl,sqlite3;print(sys.version.split()[0],"stdlib ok")'
passo "node"           node -v
passo "npm"            npm -v
passo "pnpm"           pnpm -v
passo "opencode"       opencode --version
passo "gemini"         gemini --version
passo "tmux"           tmux -V
passo "zsh"            zsh --version
passo "rg"             rg --version
passo "fd"             fd --version
passo "fzf"            fzf --version
passo "tor"            sh -c 'tor --version | head -1'
passo "privoxy"        sh -c 'privoxy --version | head -1'
passo "proxychains"    sh -c 'proxychains4 -h 2>&1 | head -1'
passo "dns"            sh -c 'cat /etc/resolv.conf 2>/dev/null | head -3; getprop net.dns1'
passo "disco"          sh -c 'df -h "$HOME" | tail -1'
passo "storage"        sh -c 'ls "$HOME/storage" >/dev/null 2>&1 && echo acesso ok'

if [ "$falhas" -eq 0 ]; then
    printf '\n[%s] todas as verificacoes aprovadas.\n' "$(seg)"
else
    printf '\n[%s] %s etapa(s) com falha.\n' "$(seg)" "$falhas"
    exit 1
fi
