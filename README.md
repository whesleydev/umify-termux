# umify-termux

Sistema bruto de agente dentro do Termux. Sem proot, sem rootfs, sem sandbox: os binários rodam nativos no bionic do Android, com acesso real ao sistema de arquivos, à rede e ao armazenamento compartilhado.

É o irmão de linha de comando do app Umify. O app empacota tudo em proot porque precisa ser um APK fechado. Aqui não existe essa necessidade — o Termux já é o ambiente. Então nada é emulado, nada é copiado, nada é bloqueado.

## O que vem

| ferramenta | versão | função |
|---|---|---|
| bash | 5.2 | shell principal |
| zsh | 5.9 | shell padrão com histórico compartilhado |
| node | 22+ | runtime js |
| npm / pnpm | — | gerenciadores de pacote |
| opencode | última | agente completo (tui, `web`, `run`) |
| gemini cli | última | agente do google por linha de comando |
| python | 3.12 | stdlib completa (ssl, sqlite3) |
| git | — | versionamento |
| tmux | 3.4 | sessões persistentes |
| fzf / rg / fd | — | busca |
| tor | 0.4.9 | socks 9050 |
| privoxy | — | http 8118 sobre o tor |
| proxychains-ng | — | túnel por comando |
| turki | — | comando único que junta tudo |

## Instalação

No Termux (F-Droid ou GitHub, nunca a versão da Play Store):

```bash
pkg install -y git
git clone https://github.com/whesleydev/umify-termux
cd umify-termux
bash install.sh
```

O instalador:

1. atualiza os pacotes e instala a base (compilador, curl, git, python, node, tmux, zsh, fzf, rg, fd)
2. instala tor, privoxy e proxychains
3. baixa o opencode como binário estático musl (roda direto no Android, sem glibc)
4. instala o gemini cli via npm
5. escreve as configurações de tor, privoxy e proxychains
6. instala `turki`, `start-agent`, `agent-net`, `turki-verify`, `turki-rotate`
7. configura o zsh e roda a verificação

Se `pkg update` travar no espelho, rode `termux-change-repo` e escolha outro.

## Ubuntu em proot

O padrão é Ubuntu. Um comando provisiona tudo:

```bash
turki ubuntu-setup     # proot-distro install ubuntu + toolchain completo
turki ubuntu           # entra
turki ubuntu "apt install x"   # um comando e volta
```

Dentro: node 22, pnpm, opencode v2, tor + privoxy, wgcf + wireproxy (WARP), socat, tmux, zsh, fzf,
rg, fd, jq, python3 com venv, build-essential, proxychains4.

### oci — a interface

O `oci` é o launcher: menu com cores, escolha de saída, vigia de limite e retomada.

```bash
turki oci              # menu
oci egress tor         # tor (9050 socks, 8118 http, newnym para girar)
oci egress warp        # cloudflare warp (wgcf + wireproxy)
oci egress proxy       # o seu proxy
oci egress none        # direto
oci rotate             # gira o ip agora
oci status             # estado de tor, privoxy, wireproxy e ip atual
oci run "refatora isso"  # opencode run com vigia
oci web                # opencode web em 127.0.0.1:4096
```

O opencode enxerga sempre a mesma porta local (`127.0.0.1:40000`), então girar o IP não derruba a
sessão. Quando o log casa com `usage limit`, `insufficient credits`, `ip blocked`, `403 region` ou um
erro de TLS, o `oci` gira a rota — `SIGNAL NEWNYM` no tor, conta nova no warp — e continua. Erros que
rotação não resolve (`compaction`, `context length`, `model not found`, `content policy`) são ignorados
de propósito.

## Debian em proot

O sistema roda nativo no Termux, mas nem tudo compila no bionic. Para o que precisa de glibc — binários do GitHub, `apt`, toolchains prontos — entra o Debian em proot, isolado, com o toolchain inteiro montado dentro.

```bash
turki debian-setup      # proot-distro install debian + provisiona tudo
turki debian            # entra
turki debian "apt install ripgrep"   # um comando e volta
```

O provisionamento instala: curl, git, python3 + venv + build-essential, node, npm, pnpm, opencode, gemini cli, tmux, zsh, fzf, rg, fd, jq, tor, privoxy, proxychains4. E escreve `/etc/tor/torrc`, `/etc/privoxy/config`, `/etc/proxychains4.conf` mais os atalhos `agent-net` e `agent-net-up`.

Dentro do Debian:

```bash
agent-net-up            # tor + privoxy, espera a 9050
agent-net on            # exporta o proxy na sessão
opencode .              # agente
gemini                  # agente do google
```

### opencode infinite

O instalador do MediaFire é um envelope: dentro dele vive um script bash de 2.397 linhas, extraído em
`vendor/instalar-termux.sh`, que instala Debian 12 slim, cria o usuário, instala o opencode v2 e puxa o
launcher público [gitlab.com/jekooo/opencode-infinite](https://gitlab.com/jekooo/opencode-infinite).

```bash
turki infinite
```

O launcher vigia o log do opencode, detecta limite do plano gratuito, troca o IP de saída (WARP, TOR ou
proxy), valida a rota numa sessão descartável e retoma a mesma conversa. Detalhes em
[docs/opencode-infinite.md](docs/opencode-infinite.md).

### Instalador universal (terceiro)

Existe também um instalador self-extracting de terceiro, guardado no MediaFire. Ele é um stub em bash com um binário Go embutido (arm64 e x86_64) que extrai e executa um payload próprio — as strings do binário estão ofuscadas, então não dá para auditar o conteúdo estaticamente.

```bash
turki baixar-instalador   # baixa com sha256 fixo conferido
turki bruto               # executa, mostrando hash e tipo antes
```

O download é verificado contra `6fdd58aa1a868f8ff574d1ac5d6b081582d25625715dbe913002b7f3961978e2`. Se o hash não bater, o script para e não executa nada. O `turki bruto` nunca roda sozinho: mostra o hash, avisa o que é e espera o enter.

## Uso

```bash
turki verify            # confere o ambiente inteiro, com a saída real de cada passo
turki net on            # sobe tor + privoxy e espera o circuito
turki net rotate        # pede circuito novo (newnym)
turki net status        # mostra portas e o ip de saída
turki agent             # abre o opencode em tmux no workspace
turki web               # sobe o opencode web em 127.0.0.1:4096
turki run "refatora isso"   # opencode run, sem tui
turki gemini "explica isso" # gemini cli direto
turki chat              # conversa no terminal
turki deepseek login    # guarda o token da conta do chat
turki debian            # entra no debian em proot
turki doctor            # disco, dns, rede, processos
turki update            # atualiza pacotes, opencode, gemini, pnpm
```

### Chat do DeepSeek sem chave de api

O `turki chat` fala com o **chat** do DeepSeek usando a sessão da sua conta, não com a API paga.

```bash
turki deepseek login
# cole o token: chat.deepseek.com → F12 → Application → Local Storage → userToken
turki deepseek status
turki chat "quem descobriu o brasil"
```

O script cria a sessão de chat, pede o desafio de prova de trabalho, resolve com sha3-256 e lê a resposta em streaming (SSE), imprimindo os pedaços conforme chegam. `--think` mostra o raciocínio no stderr, `--debug` imprime o desafio e a solução, `--session <id>` continua uma conversa.

Se o site mudar o esquema da prova, `--debug` mostra o desafio cru e o `--pow exact|prefix` alterna o modo de comparação. Nada é escondido atrás de "instalado com sucesso".

### Rede

`turki net on` sobe o tor e espera a 9050 abrir de verdade, então o privoxy em 8118. A partir daí:

```bash
agent-net on                        # exporta http_proxy/https_proxy na sessão
agent-net run curl https://ipinfo.io # um comando só, via proxychains
turki net rotate                    # circuito novo
```

## Estrutura

```
install.sh              bootstrap completo
bin/turki               comando único (chat, agent, web, net, deepseek, verify, doctor)
bin/start-agent         rede + opencode numa sessão tmux
bin/agent-net           proxy para a sessão ou por comando
scripts/deepseek-chat.mjs   ponte com o chat do deepseek (sessão da conta, SSE)
scripts/verify.sh       verificação com saída real por etapa
scripts/tor-rotate.sh   newnym pelo control port
```

## Diferença em relação ao app

| | app Umify | umify-termux |
|---|---|---|
| ambiente | proot + rootfs alpine | nativo no bionic |
| acesso ao sistema | limitado ao rootfs | total |
| tamanho | ~294 MB | ~200 MB de pacotes |
| terminal | dentro do app | o próprio Termux |
| ferramentas | as embutidas no rootfs | qualquer coisa que o `pkg` instalar |
| agente | opencode web em WebView | opencode tui, web ou run |

## Problemas comuns

**`pkg update` falha no espelho** — `termux-change-repo`, escolha um espelho próximo.

**tor não abre a 9050** — veja `$PREFIX/var/log/tor/notices.log`. Em rede móvel com CGNAT o bootstrap pode demorar; espere até 60 s.

**privoxy recusa iniciar** — `privoxy --config-test $PREFIX/etc/privoxy/config` mostra a linha do erro.

**opencode não executa** — confirme a arquitetura (`uname -m` deve ser `aarch64`) e baixe de novo com `turki update`.

**sem permissão de arquivos** — `termux-setup-storage` e aceite o diálogo do Android.

## Licença

MIT.
