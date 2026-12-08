#!/usr/bin/env node
// turki · ponte com o chat do deepseek usando a conta web (sem chave de api)
// uso: node turki-deepseek.mjs "sua mensagem" [--session id] [--debug] [--status]
import { createHash } from "node:crypto";
import { readFileSync, existsSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const CFG = join(homedir(), ".config", "turki", "deepseek.json");
const BASE = "https://chat.deepseek.com";
const UA = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36";

const args = process.argv.slice(2);
const flag = (n) => args.includes(n);
const valor = (n) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : null; };
const texto = args.filter((a) => !a.startsWith("--") && args[args.indexOf(a) - 1] !== "--session").join(" ");

function config() {
  if (!existsSync(CFG)) {
    console.error("sem token. rode: turki deepseek login");
    process.exit(2);
  }
  return JSON.parse(readFileSync(CFG, "utf8"));
}

function cabecalhos(cfg, extra = {}) {
  const h = {
    "content-type": "application/json",
    "user-agent": UA,
    "accept": "*/*",
    "referer": BASE + "/",
    "origin": BASE,
    "x-app-version": "20241129.1",
    "x-client-platform": "web",
    "x-client-version": "1.0.0-always",
    ...extra,
  };
  if (cfg.cookie) h.cookie = cfg.cookie;
  else if (cfg.token) h.authorization = "Bearer " + cfg.token;
  return h;
}

const sha3 = (s) => createHash("sha3-256").update(s).digest("hex");

/** o site usa um wasm para a prova de trabalho; aqui a mesma busca e feita com sha3-256 */
function resolver(desafio, modo) {
  const alvo = String(desafio.challenge || "");
  const sal = String(desafio.salt || "");
  const dureza = Number(desafio.difficulty || 4);
  const limite = Number(desafio.expire_at || 0);
  const fatia = modo === "exact" ? alvo.length : Math.min(dureza, alvo.length);
  const prefixo = alvo.slice(0, fatia);
  const inicio = Date.now();
  for (let n = 0; n < 5_000_000; n++) {
    if (limite && Date.now() > limite * 1000) break;
    const h = sha3(sal + n);
    if (fatia === 0 ? h === alvo : h.startsWith(prefixo)) {
      return { answer: n, ms: Date.now() - inicio, hash: h };
    }
  }
  return null;
}

async function desafio(caminho) {
  const cfg = config();
  const r = await fetch(BASE + "/api/v0/chat/create_pow_challenge", {
    method: "POST",
    headers: cabecalhos(cfg),
    body: JSON.stringify({ target_path: caminho }),
  });
  const j = await r.json().catch(() => null);
  const d = j?.data?.biz_data?.challenge;
  if (!d) throw new Error("sem desafio: " + r.status + " " + JSON.stringify(j).slice(0, 200));
  return d;
}

async function sessaoNova() {
  const cfg = config();
  const r = await fetch(BASE + "/api/v0/chat_session/create", {
    method: "POST",
    headers: cabecalhos(cfg),
    body: "{}",
  });
  const j = await r.json().catch(() => null);
  return j?.data?.biz_data?.chat_session?.id || j?.data?.biz_data?.id || null;
}

async function enviar(mensagem, sessao) {
  const cfg = config();
  const caminho = "/api/v0/chat/completion";
  const d = await desafio(caminho);
  if (flag("--debug")) console.error("desafio:", JSON.stringify(d));

  const sol = resolver(d, valor("--pow") || "prefix");
  if (!sol) throw new Error("nao resolvi a prova de trabalho — rode com --debug e me manda o desafio");
  if (flag("--debug")) console.error("solucao:", sol.answer, sol.ms + "ms", sol.hash);

  const pow = Buffer.from(JSON.stringify({
    algorithm: d.algorithm || "DeepSeekHashV1",
    challenge: d.challenge,
    salt: d.salt,
    answer: sol.answer,
    signature: d.signature,
    target_path: caminho,
  })).toString("base64");

  const corpo = {
    chat_session_id: sessao,
    parent_message_id: null,
    prompt: mensagem,
    ref_file_ids: [],
    thinking_enabled: true,
    search_enabled: false,
  };

  const r = await fetch(BASE + caminho, {
    method: "POST",
    headers: cabecalhos(cfg, { "x-ds-pow-response": pow, accept: "text/event-stream" }),
    body: JSON.stringify(corpo),
  });

  if (!r.ok) {
    const t = await r.text();
    throw new Error("http " + r.status + ": " + t.slice(0, 300));
  }

  const leitor = r.body.getReader();
  const dec = new TextDecoder();
  let buffer = "";
  let dito = "";
  let pensado = "";

  while (true) {
    const { value, done } = await leitor.read();
    if (done) break;
    buffer += dec.decode(value, { stream: true });
    const linhas = buffer.split("\n");
    buffer = linhas.pop() || "";
    for (const linha of linhas) {
      if (!linha.startsWith("data:")) continue;
      const cru = linha.slice(5).trim();
      if (!cru || cru === "[DONE]") continue;
      let ev;
      try { ev = JSON.parse(cru); } catch { continue; }
      const tipo = ev?.p || ev?.v?.type || "";
      const pedaco = ev?.v?.response?.content ?? ev?.v?.content ?? "";
      if (!pedaco) continue;
      if (String(tipo).includes("thinking") || String(tipo).includes("reason")) {
        pensado += pedaco;
        if (flag("--think")) process.stderr.write(pedaco);
      } else {
        dito += pedaco;
        process.stdout.write(pedaco);
      }
    }
  }
  if (!dito && pensado) process.stdout.write(pensado);
  process.stdout.write("\n");
  return dito;
}

async function principal() {
  if (flag("--status")) {
    const cfg = config();
    const r = await fetch(BASE + "/api/v0/users/current_user", { headers: cabecalhos(cfg) });
    const j = await r.json().catch(() => null);
    const u = j?.data?.biz_data?.user || j?.data?.biz_data;
    if (r.ok && u) console.log("conta ok:", u.email || u.mobile_number || u.id || "sessao valida");
    else console.log("sessao invalida (" + r.status + "). rode turki deepseek login");
    return;
  }
  if (!texto.trim()) {
    console.error('uso: turki chat "sua mensagem"');
    process.exit(1);
  }
  const sessao = valor("--session") || (await sessaoNova());
  if (!sessao) throw new Error("nao criei sessao de chat");
  await enviar(texto, sessao);
}

principal().catch((e) => {
  console.error("erro: " + e.message);
  process.exit(1);
});
