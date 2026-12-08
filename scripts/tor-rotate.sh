#!/data/data/com.termux/files/usr/bin/bash
# pede um circuito novo ao tor pelo control port (cookie auth)
set -uo pipefail
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
COOKIE="$PREFIX/var/lib/tor/control_auth_cookie"
if [ ! -r "$COOKIE" ]; then
    echo "sem cookie de controle — tor esta rodando? (turki net on)"
    exit 1
fi
python - "$COOKIE" <<'PY'
import socket, sys, binascii
cookie = open(sys.argv[1], 'rb').read()
s = socket.create_connection(("127.0.0.1", 9051), timeout=8)
s.sendall(b'AUTHENTICATE ' + binascii.hexlify(cookie) + b'\r\n')
r = s.recv(256)
if not r.startswith(b'250'):
    print("auth falhou:", r.decode(errors='replace').strip()); sys.exit(1)
s.sendall(b'SIGNAL NEWNYM\r\n')
r = s.recv(256)
print("circuito novo" if r.startswith(b'250') else r.decode(errors='replace').strip())
s.close()
PY
