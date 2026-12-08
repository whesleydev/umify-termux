# umify-termux

Agente no Android em duas camadas: o Termux nativo (rápido, sem overhead) e o Ubuntu em proot (glibc, `apt`, binário de terceiro). A interface é uma só: `turkia`.

## Instalação

No Termux:

```bash
pkg install -y git
git clone https://github.com/whesleydev/umify-termux
cd umify-termux
proot-distro install ubuntu
```

Dentro do Ubuntu (o `/tmp` existe lá; no Termux não existe — lá use `$PREFIX/tmp`):

```bash
proot-distro login ubuntu
curl -fsSL https://raw.githubusercontent.com/whesleydev/umify-termux/main/install-ubuntu.sh -o /tmp/install-ubuntu.sh
bash /tmp/install-ubuntu.sh
```

Se o repositório já está clonado no Termux, o caminho curto é `bash scripts/ubuntu-proot.sh` — ele instala o Ubuntu, copia o instalador pelo `--shared-tmp` e roda.

O instalador (v1.2.0) executa 10 etapas com barra de progresso real — porcentagem medida, não estimada — e imprime a evidência de cada uma:

0. listas do apt
1. pacotes base (curl, git, python3, jq, socat, tor, privoxy, tmux, zsh, rg, fd)
2. node 22 (NodeSource, com tarball oficial como reserva)
3. pnpm e gemini cli
4. opencode v2
5. tor + privoxy (9050 socks, 9051 controle com cookie auth, 8118 http)
6. wgcf + wireproxy (WARP)
7. preset de agente em `~/.config/opencode/agent/`
8. `turkia` em `/usr/local/bin/turkia`
9. verificação final, ferramenta por ferramenta

Se o aparelho reiniciar no meio da instalação, rode `bash scripts/diag.sh` no Termux antes de tentar de novo — ele lê temperatura, memória, `ro.boot.bootreason`, `console-ramoops` e o logcat de crash, e diz qual das três causas foi: térmica, bateria ou memória.

O instalador já se protege: roda com `nice`/`ionice` (pico de calor menor) e pausa sozinho se a zona térmica mais quente passar de 62°C, esperando esfriar em blocos de 10 s. Para mudar o limite: `TURKIA_TEMP_MAX=55 bash install-ubuntu.sh`.

Se o comando `turkia` quebrar (arquivo corrompido depois de um crash do aparelho), o conserto é só ele:

```bash
bash install-ubuntu.sh --so-turkia
```

O instalador grava o `turkia` e valida na hora (`#!` no começo e `bash -n`). Se o arquivo sair corrompido, reescreve pelo bloco base64 embutido. Ctrl+C cancela sem deixar lixo.

No fim:

```bash
turkia
```

## A interface

```
  turkia 1.0.0   opencode · tor · warp
  egress tor    ip 45.xx.xx.xx
  tor      ativo   warp     parado  privoxy  ativo

  1 abrir opencode
  2 abrir opencode web (127.0.0.1:4096)
  3 conversar (opencode run)
  4 saída: tor
  5 saída: warp
  6 saída: proxy próprio
  7 saída: direto
  8 girar ip
  9 verificar ambiente
  10 atualizar
  11 ver log
  0 sair
```

Por comando:

```bash
turkia run "refatora isso"    # opencode run, com vigia de limite
turkia web                    # opencode web em 127.0.0.1:4096
turkia serve                  # servidor headless
turkia egress tor|warp|proxy|none
turkia rotate                 # gira o ip agora
turkia status                 # estado das rotas e ip atual
turkia verify                 # confere as ferramentas
turkia update                 # atualiza opencode e pacotes
turkia log                    # últimas linhas
turkia stop                   # derruba tor, privoxy, wireproxy
```

## Como o giro funciona

O opencode aponta sempre para `127.0.0.1:40000`. O `socat` faz a ponte para onde a rota estiver — 9050 no tor, o socks do `wireproxy` no warp. Girar mexe no outro lado da ponte, então a sessão do opencode não cai.

- **tor**: `SIGNAL NEWNYM` no control port com cookie auth
- **warp**: conta nova (`wgcf register`), perfil regerado, `wireproxy` reaberto
- **proxy**: o que você colar em `turkia egress proxy`

O vigia roda o opencode com `tee` no log e casa com:

| casa com | ação |
|---|---|
| `usage limit`, `insufficient credits`, `ip blocked`, `403 region`, erro TLS | gira |
| `rate limit`, `429` | gira |
| `compaction`, `context length`, `model not found`, `content policy` | ignora |

## Camada nativa (Termux)

Para o que não precisa de glibc, sem proot:

```bash
bash install.sh        # instala turki, opencode musl, gemini, tor, tmux, zsh
turki verify
turki net on
turki agent            # opencode em tmux
turki chat             # chat pelo site do deepseek, sem chave de api
turki deepseek login
turki doctor
```

## O que veio do instalador do MediaFire

O arquivo é um stub bash com dois ELFs Go embutidos que escrevem um script em `$PREFIX/tmp` e executam. Extraí o script (2.397 linhas) e o preset de agente:

- `vendor/instalar-termux.sh` — o instalador original, sha256 em `vendor/instalar-termux.sha256`
- `vendor/agent-Jailbreak.md` — preset de 630 linhas que ele grava em `~/.config/opencode/agent/`
- `docs/opencode-infinite.md` — anatomia do launcher público ([gitlab.com/jekooo/opencode-infinite](https://gitlab.com/jekooo/opencode-infinite))

Para usar o launcher deles em vez do nosso: `turki infinite`.

## Estrutura

```
install-ubuntu.sh          instalador para rodar DENTRO do ubuntu (embute o turkia)
bin/turkia                 a interface (também instalada pelo instalador)
bin/turki                  comando do lado Termux (nativo, sem proot)
bin/start-agent            rede + opencode em tmux
bin/agent-net              proxy para a sessão ou por comando
install.sh                 bootstrap do lado Termux
scripts/ubuntu-proot.sh    wrapper: instala o ubuntu e roda o install-ubuntu.sh
scripts/oci.sh             versão anterior da interface (tor/warp), mantida
scripts/deepseek-chat.mjs  chat pelo site do deepseek (sessão da conta, SSE)
scripts/verify.sh          verificação do lado Termux
vendor/                    código extraído do instalador original
docs/                      anatomia do opencode infinite
```

## Estado

| peça | estado |
|---|---|
| `install-ubuntu.sh` | escrito e revisado; não executado num Android real |
| `turkia` (menu, egress, giro, verify) | escrito; sintaxe e caminhos de erro testados |
| tor + newnym | testado fora do Android; depende do cookie do control port |
| warp (wgcf + wireproxy) | escrito; `wgcf register` não testado aqui |
| opencode v2 | instalado via script oficial; versão não fixada |
| preset Jailbreak.md | extraído e publicado; conteúdo não avaliado linha a linha |
| camada Termux (`turki`) | escrita; não executada num Android real |

O que falta para fechar: rodar o `install-ubuntu.sh` num aparelho e mandar as linhas que falharem. Cada etapa imprime o que fez, então o erro aparece onde aconteceu.

## Licença

MIT.
