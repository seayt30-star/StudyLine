// Study Helper server: answers for computers that can't run Chrome's built-in AI.
// It holds YOUR Claude API key, so it only does Study Helper's own tasks (the prompts live
// here, not in the request), limits text size, and counts daily uses to cap your costs.
import Anthropic from "@anthropic-ai/sdk";
import { buildPrompt, TASKS } from "../../extension/prompts.js";

const MAX_CHARS = 30000;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "content-type",
};

const reply = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "content-type": "application/json" } });

const number = (value, fallback) => (Number.isFinite(Number(value)) && value !== "" ? Number(value) : fallback);

/** Asks ExtensionPay whether this person has paid. */
async function isPaid(env, payKey) {
  if (!env.EXTPAY_ID || typeof payKey !== "string" || payKey.length > 200) return false;
  try {
    const url = `https://extensionpay.com/extension/${encodeURIComponent(env.EXTPAY_ID)}/api/v2/user?api_key=${encodeURIComponent(payKey)}`;
    const response = await fetch(url, { headers: { Accept: "application/json" } });
    return response.ok && (await response.json()).paid === true;
  } catch {
    return false;
  }
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
    if (request.method !== "POST") return reply({ error: "Use POST." }, 405);

    let body;
    try {
      body = await request.json();
    } catch {
      return reply({ error: "Bad request." }, 400);
    }
    const { task, text, myAnswer = "", count = 5, title = "", topic = "", existing = [], installId, payKey } = body ?? {};
    if (!TASKS.includes(task) || typeof text !== "string" || !text.trim() || typeof myAnswer !== "string") {
      return reply({ error: "Bad request." }, 400);
    }
    // Topic names and titles are short, plain strings; anything else is refused.
    const shortText = (v, max) => typeof v === "string" && v.length <= max;
    if (!shortText(title, 200) || !shortText(topic, 100) || !Array.isArray(existing) || existing.length > 200 ||
        !existing.every((n) => shortText(n, 100))) {
      return reply({ error: "Bad request." }, 400);
    }
    if (typeof installId !== "string" || installId.length < 8 || installId.length > 100) {
      return reply({ error: "Bad request." }, 400);
    }
    if (text.length + myAnswer.length > MAX_CHARS) {
      return reply({ error: `That's too long (over ${MAX_CHARS} characters). Try a smaller piece.` }, 413);
    }

    // Daily limits: per person, plus a total for free use so your bill can't run away.
    const paid = await isPaid(env, payKey);
    const day = new Date().toISOString().slice(0, 10);
    const freeLimit = number(env.FREE_DAILY_LIMIT, 10);
    const limits = paid
      ? [[`paid:${day}:${payKey}`, number(env.PAID_DAILY_LIMIT, 200), "You've reached today's limit. It resets tomorrow."]]
      : [
          [`free:${day}:${installId}`, freeLimit, `You've used today's ${freeLimit} free questions. They reset tomorrow.`],
          [`free-all:${day}`, number(env.FREE_TOTAL_DAILY_LIMIT, 300), "Study Helper's free questions are used up for today. Try again tomorrow."],
        ];
    const counts = await Promise.all(limits.map(([key]) => env.USAGE.get(key).then((v) => Number(v) || 0)));
    for (const [i, [, limit, message]] of limits.entries()) {
      if (counts[i] >= limit) return reply({ error: message, upgrade: !paid && Boolean(env.EXTPAY_ID) }, 429);
    }

    const { system, user } = buildPrompt(task, { text, myAnswer, count, title, topic, existing });
    const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY });
    let message;
    try {
      message = await client.messages.create({
        model: env.MODEL || "claude-haiku-5-5",
        max_tokens: 8000,
        system,
        messages: [{ role: "user", content: user }],
        output_config: { effort: "low" },
      });
    } catch (error) {
      if (error instanceof Anthropic.RateLimitError) return reply({ error: "The AI is busy. Try again in a minute." }, 503);
      if (error instanceof Anthropic.APIError) return reply({ error: "The AI had a problem. Try again." }, 502);
      throw error;
    }
    if (message.stop_reason === "refusal") return reply({ error: "The AI declined this one. Try rephrasing it." }, 422);
    const out = message.content.filter((b) => b.type === "text").map((b) => b.text).join("");
    if (!out) return reply({ error: "No answer came back. Try again." }, 502);

    // Count this use (entries expire after two days).
    await Promise.all(limits.map(([key], i) => env.USAGE.put(key, String(counts[i] + 1), { expirationTtl: 172800 })));
    return reply({ text: out });
  },
};
