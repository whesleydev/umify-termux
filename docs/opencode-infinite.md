# opencode infinite — o que é e como funciona

O instalador do MediaFire é só um envelope. Ele carrega um script bash de 2.397 linhas (extraído em
`vendor/instalar-termux.sh`) que instala Debian 12 slim via `proot-distro`, cria o usuário
`kakaroto`, instala o opencode v2 e depois puxa o launcher do projeto público:

    https://gitlab.com/jekooo/opencode-infinite

Projeto aberto, 38 estrelas, atualizado diariamente. O launcher é `opencode-infinite.sh`, 96 KB de bash.

## O que o launcher faz

Ele embrulha o `opencode` e vigia o log. Quando aparece um erro de limite do plano gratuito, ele troca o
IP de saída, testa a rota nova numa sessão descartável e retoma a mesma conversa. Sem pedir "continue".

### Detecção

Três listas de regex, todas configuráveis em `~/.config/opencode-infinite/patterns.conf`:

| lista | padrão | ação |
|---|---|---|
| `rotate` | `usage limit`, `out of usage`, `insufficient credits`, `payment required`, `ip blocked`, `403 region` | troca de IP sozinho |
| `ask` | `rate limit`, `429`, `too many requests` | pergunta antes de trocar |
| `noop` | `compaction`, `context length`, `model not found`, `content policy` | nunca troca |
| `tls` | `ssl handshake failed`, `net_error -202`, `cert_verify failed` | troca (rota quebrada) |

### Egress

Quatro modos: `WARP`, `TOR`, `PROXY`, `NONE`.

- **WARP**: `wgcf` gera o perfil, `wireproxy` expõe um socks local. Cada rotação re-registra o perfil.
- **TOR**: sobe `tor` + `privoxy` e pede `SIGNAL NEWNYM`.
- **PROXY**: usa a lista que você fornecer.

O `oc-switchboard.js` mantém dois slots de saída e aponta o opencode para uma porta local fixa, então a
troca de IP não fecha a conexão que o opencode está usando.

### Retomada

O launcher guarda o PID dos processos que ele mesmo iniciou (`oc.pids`), detecta o limite no log, para o
processo, troca a rota, valida com um `curl` no `cloudflare.com/cdn-cgi/trace` e reabre o opencode no
mesmo workspace. A conversa continua porque o estado está no banco do opencode, não na sessão.

## O "jailbreak"

Não é bypass de modelo. É o conjunto de presets de agente: qualquer `.md` em `agents/` aparece como
preset selecionável no menu AGENTS.md do app, e o instalador escreve presets em
`~/.config/opencode/agent/`. Instruções de sistema próprias, sem filtro de fábrica, mais o MCP
`termux-mcp` que dá ao agente dentro do Debian acesso ao shell do Termux (fora do proot).

## Como usamos

```bash
turki infinite
```

Instala Debian + opencode v2 + launcher, conferindo o `SHA256SUMS` do projeto antes de executar.
Se o hash não bater, para. O código é público: dá para ler tudo antes de rodar.

## Nossa versão

`scripts/oci.sh` faz o mesmo trabalho com menos peças: escolha de egress no menu, porta local fixa
(`127.0.0.1:40000`), vigia de log com as mesmas listas de regex e retomada. Sem depender do launcher
deles — que continua instalável com `turki infinite` se você quiser comparar.
