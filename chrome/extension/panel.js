import { buildPrompt, parseQuiz, parseCards, cleanTopicName } from "./prompts.js";

const CONFIG = self.STUDY_HELPER_CONFIG;
const extpay = CONFIG.extpayId ? ExtPay(CONFIG.extpayId) : null;

// Chrome's built-in AI reads only a few pages at a time, so long text goes in pieces.
const BUILT_IN_CHUNK = 4000;
const BUILT_IN_MAX_CHUNKS = 10;
// The server accepts up to this much text per request (keeps your costs down).
const SERVER_MAX_CHARS = 30000;

const $ = (id) => document.getElementById(id);
const show = (el, on = true) => (el.hidden = !on);

// ---------------------------------------------------------------- AI

const LM_OPTIONS = {
  expectedInputs: [{ type: "text", languages: ["en"] }],
  expectedOutputs: [{ type: "text", languages: ["en"] }],
};

/** "available", "downloadable", "downloading" or "unavailable" for Chrome's built-in AI. */
async function builtInAvailability() {
  if (!("LanguageModel" in self)) return "unavailable";
  try {
    return await LanguageModel.availability(LM_OPTIONS);
  } catch {
    return "unavailable";
  }
}

async function askBuiltIn({ system, user }) {
  const session = await LanguageModel.create({
    ...LM_OPTIONS,
    initialPrompts: [{ role: "system", content: system }],
    monitor(m) {
      m.addEventListener("downloadprogress", (e) => {
        setStatus(`Downloading Chrome's free AI (one time only): ${Math.round(e.loaded * 100)}%`);
      });
    },
  });
  try {
    return await session.prompt(user);
  } finally {
    session.destroy();
  }
}

class LimitError extends Error {
  constructor(message, upgrade) {
    super(message);
    this.upgrade = upgrade;
  }
}

async function askServer(task, input) {
  const { installId } = await chrome.storage.local.get("installId");
  const { extensionpay_api_key: payKey } = await chrome.storage.sync.get("extensionpay_api_key");
  let response;
  try {
    response = await fetch(CONFIG.serverUrl, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ task, ...input, installId, payKey: payKey || null }),
    });
  } catch {
    throw new Error("Couldn't reach the Study Helper server. Check your internet connection.");
  }
  const data = await response.json().catch(() => ({}));
  if (response.status === 429) throw new LimitError(data.error || "Daily limit reached.", data.upgrade);
  if (!response.ok) throw new Error(data.error || `Server error (${response.status}).`);
  return data.text;
}

/** Runs a task on Chrome's built-in AI if this computer has it, otherwise on your server. */
async function ask(task, input) {
  if ((await builtInAvailability()) !== "unavailable") {
    return askBuiltIn(buildPrompt(task, input));
  }
  if (CONFIG.serverUrl) return askServer(task, input);
  throw new Error(
    "This computer can't run Chrome's built-in AI, and no Study Helper server is set up. See Settings (⚙︎) for details."
  );
}

async function onBuiltIn() {
  return (await builtInAvailability()) !== "unavailable";
}

let baseStatus = "";
function setStatus(text) {
  $("ai-status").textContent = text || baseStatus;
}

async function refreshAIStatus() {
  const availability = await builtInAvailability();
  let short, detail;
  if (availability === "available") {
    short = "AI: Chrome's built-in AI (free, on this computer)";
    detail = "Using Chrome's built-in AI. It runs on this computer, so it's free and private, and works offline.";
  } else if (availability === "downloadable" || availability === "downloading") {
    short = "AI: Chrome's built-in AI (downloads the first time you use it)";
    detail = "This computer can run Chrome's free built-in AI. Chrome downloads it the first time you click Explain (a few GB, one time only).";
  } else if (CONFIG.serverUrl) {
    short = "AI: Study Helper online";
    detail = "This computer can't run Chrome's built-in AI (it needs a newer, more powerful computer), so Study Helper uses its online AI. You get a few free uses each day.";
  } else {
    short = "No AI available on this computer";
    detail = "Chrome's built-in AI needs Chrome 138+ on a recent Mac, Windows or Linux computer, or a Chromebook Plus, with plenty of memory and free disk space. This computer doesn't meet that, and no Study Helper server is set up.";
  }
  baseStatus = short;
  setStatus();
  $("ai-detail").textContent = detail;
}

// Shows an error, with an Upgrade button when the free daily limit is used up.
function showError(box, error) {
  box.textContent = error.message || String(error);
  if (error instanceof LimitError && error.upgrade && extpay) {
    const button = document.createElement("button");
    button.className = "primary";
    button.textContent = "Upgrade for more";
    button.onclick = () => extpay.openPaymentPage();
    box.append(document.createElement("br"), button);
  }
  show(box);
}

// ---------------------------------------------------------------- small helpers

function escapeHTML(text) {
  return text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}

/** Simple Markdown (## headings, bullets, **bold**) to safe HTML. */
function renderMarkdown(text) {
  return text
    .split("\n")
    .map((line) => {
      const trimmed = line.trim();
      if (!trimmed) return "";
      const bold = (s) => escapeHTML(s).replace(/\*\*(.+?)\*\*/g, "<b>$1</b>");
      const bullet = trimmed.match(/^[-*•]\s+(.*)$/);
      if (bullet) {
        const level = Math.floor((line.length - line.trimStart().length) / 2);
        return `<div style="margin-left:${level * 16}px">• ${bold(bullet[1])}</div>`;
      }
      if (trimmed.startsWith("#")) return `<h4>${bold(trimmed.replace(/^#+\s*/, ""))}</h4>`;
      return `<div>${bold(trimmed)}</div>`;
    })
    .join("");
}

function splitText(text, size) {
  const parts = [];
  let current = "";
  for (const line of text.split("\n")) {
    if (current && current.length + line.length + 1 > size) {
      parts.push(current);
      current = "";
    }
    let rest = line;
    while (rest.length > size) {
      parts.push(rest.slice(0, size));
      rest = rest.slice(size);
    }
    current += (current ? "\n" : "") + rest;
  }
  if (current.trim()) parts.push(current);
  return parts;
}


// ---------------------------------------------------------------- tabs

function openTab(name) {
  document.querySelectorAll(".tab").forEach((b) => b.classList.toggle("active", b.dataset.tab === name));
  for (const tab of ["explain", "quiz", "notes", "settings"]) show($(`tab-${tab}`), tab === name);
  if (name === "notes") renderTopics();
  if (name === "quiz") fillQuizTopics();
  if (name === "settings") refreshPlan();
}
document.querySelectorAll(".tab").forEach((b) => (b.onclick = () => openTab(b.dataset.tab)));

// ---------------------------------------------------------------- topics (saved in chrome.storage.local)

/** Topics look like { id, name, items: [{ id, title, url, date, text }], guide, cards: [{ front, back }], updatedAt }. */
async function getTopics() {
  const stored = await chrome.storage.local.get(["topics", "notes"]);
  let topics = stored.topics || [];
  // Notes from the first version move into a "My Notes" topic.
  if (stored.notes?.length) {
    topics.push({ id: crypto.randomUUID(), name: "My Notes", items: stored.notes, guide: "", cards: [], updatedAt: Date.now() });
    await chrome.storage.local.set({ topics });
    await chrome.storage.local.remove("notes");
  }
  return topics;
}

async function saveTopics(topics) {
  topics.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: "base" }));
  await chrome.storage.local.set({ topics });
}

// Changes run one at a time, so two saves can never overwrite each other.
let topicQueue = Promise.resolve();
function updateTopics(change) {
  topicQueue = topicQueue.then(async () => {
    const topics = await getTopics();
    const result = change(topics);
    await saveTopics(topics);
    return result;
  });
  return topicQueue;
}

async function getAutoNotes() {
  return (await chrome.storage.local.get("autoNotes")).autoNotes === true;
}

document.querySelectorAll(".auto-notes").forEach((box) => {
  box.onchange = async () => {
    await chrome.storage.local.set({ autoNotes: box.checked });
    document.querySelectorAll(".auto-notes").forEach((b) => (b.checked = box.checked));
  };
});

function notesBusy(text) {
  $("notes-busy").textContent = text || "";
  show($("notes-busy"), Boolean(text));
}

// ---- sorting something into a topic

let pending = null; // { title, url, text }

/** Shows the page in the sort box and asks the AI which topic it belongs in. */
async function startSort(text, title, url, autoSave = false) {
  pending = { title: title || "Notes", url: url || "", text: text.slice(0, SERVER_MAX_CHARS * 2) };
  showTopicList();
  openTab("notes");
  show($("notes-error"), false);
  notesBusy("");
  $("sort-title").textContent = pending.title;
  $("sort-name").value = "";
  $("sort-name").placeholder = "Choosing a topic…";
  show($("sort-box"));
  const names = (await getTopics()).map((t) => t.name);
  $("topic-names").replaceChildren(...names.map((n) => Object.assign(document.createElement("option"), { value: n })));
  let suggestion = "General";
  try {
    suggestion = cleanTopicName(await ask("topic", { text: pending.text, title: pending.title, existing: names }), names);
  } catch {
    // If the AI can't suggest one, the student just types a name.
  }
  if (!$("sort-name").value) $("sort-name").value = suggestion;
  $("sort-name").placeholder = "Topic name";
  setStatus();
  if (autoSave) saveSort();
}

$("btn-sort-cancel").onclick = () => {
  pending = null;
  show($("sort-box"), false);
};
$("btn-sort-save").onclick = () => saveSort();
$("sort-name").onkeydown = (e) => e.key === "Enter" && saveSort();

async function saveSort() {
  if (!pending) return;
  const page = pending;
  const names = (await getTopics()).map((t) => t.name);
  const name = cleanTopicName($("sort-name").value, names);
  pending = null;
  show($("sort-box"), false);
  show($("notes-error"), false);
  notesBusy(`Making notes for “${name}”…`);
  try {
    const { parts, notice } = await piecesFor(page.text);
    const notes = [];
    for (const [i, part] of parts.entries()) {
      if (parts.length > 1) notesBusy(`Making notes… (part ${i + 1} of ${parts.length})`);
      notes.push((await ask("notes", { text: part })).trim());
    }
    const item = {
      id: crypto.randomUUID(),
      title: page.title,
      url: /^https?:/i.test(page.url) ? page.url : "",
      date: new Date().toISOString(),
      text: notes.join("\n"),
    };
    const topicId = await updateTopics((topics) => {
      let topic = topics.find((t) => t.name.toLowerCase() === name.toLowerCase());
      if (!topic) {
        topic = { id: crypto.randomUUID(), name, items: [], guide: "", cards: [], updatedAt: Date.now() };
        topics.push(topic);
      }
      topic.items.push(item);
      topic.updatedAt = Date.now();
      return topic.id;
    });
    notesBusy(`Saved to “${name}”. ${notice}`);
    openTopic(topicId);
  } catch (error) {
    notesBusy("");
    showError($("notes-error"), error);
  } finally {
    setStatus();
  }
}

/** Splits long text into pieces the current AI can read. */
async function piecesFor(text) {
  if (await onBuiltIn()) {
    let parts = splitText(text, BUILT_IN_CHUNK);
    if (parts.length > BUILT_IN_MAX_CHUNKS) {
      parts = parts.slice(0, BUILT_IN_MAX_CHUNKS);
      return { parts, notice: `It's very long, so this covers the first ${BUILT_IN_MAX_CHUNKS * BUILT_IN_CHUNK} characters.` };
    }
    return { parts, notice: "" };
  }
  const notice = text.length > SERVER_MAX_CHARS ? `It's very long, so this covers the first ${SERVER_MAX_CHARS} characters.` : "";
  return { parts: [text.slice(0, SERVER_MAX_CHARS)], notice };
}

// "Save this page to a topic" button: works when Study Helper was opened on this tab.
$("btn-page-notes").onclick = async () => {
  show($("notes-error"), false);
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  try {
    const [result] = await chrome.scripting.executeScript({ target: { tabId: tab.id }, func: () => document.body.innerText });
    const text = (result?.result || "").trim();
    if (!text) throw new Error("empty");
    startSort(text, tab.title, tab.url);
  } catch {
    showError(
      $("notes-error"),
      new Error("Study Helper can't read this page from here. On the page, press Alt+Shift+3, or right-click → Save this page to a topic.")
    );
  }
};

// ---- the list of topics

let currentTopicId = null;

function showTopicList() {
  currentTopicId = null;
  show($("topics-home"));
  show($("topic-detail"), false);
}

async function renderTopics() {
  if (currentTopicId) return renderTopic();
  showTopicList();
  const topics = await getTopics();
  const list = $("topic-list");
  list.replaceChildren();
  if (!topics.length) {
    list.innerHTML = '<p class="muted">No topics yet.</p>';
    return;
  }
  for (const topic of topics) {
    const row = document.createElement("button");
    row.className = "topic-row";
    row.innerHTML = `<strong>${escapeHTML(topic.name)}</strong><small>${topic.items.length} saved · ${
      topic.guide ? "study guide ✓" : "no study guide yet"
    }</small>`;
    row.onclick = () => openTopic(topic.id);
    list.append(row);
  }
}

$("btn-topic-back").onclick = () => {
  showTopicList();
  renderTopics();
};

// ---- one topic

async function openTopic(id) {
  currentTopicId = id;
  show($("cards-box"), false);
  openTab("notes");
}

async function renderTopic() {
  const topic = (await getTopics()).find((t) => t.id === currentTopicId);
  if (!topic) return showTopicList();
  show($("topics-home"), false);
  show($("topic-detail"));
  $("topic-name").textContent = topic.name;
  $("btn-guide").textContent = topic.guide ? "Update Study Guide" : "Create Study Guide";
  $("btn-guide").disabled = !topic.items.length;
  $("btn-cards").textContent = `Practice Flashcards (${topic.cards.length})`;
  $("btn-cards").disabled = !topic.cards.length;
  $("guide").innerHTML = topic.guide ? renderMarkdown(topic.guide) : "";
  show($("guide"), Boolean(topic.guide));

  const list = $("topic-items");
  list.replaceChildren();
  for (const item of [...topic.items].reverse()) {
    const card = document.createElement("article");
    card.className = "note";
    const link = /^https?:/i.test(item.url)
      ? ` · <a href="${escapeHTML(item.url)}" target="_blank" rel="noopener">source</a>`
      : "";
    card.innerHTML = `<h3>${escapeHTML(item.title)}</h3><div class="meta">${escapeHTML(
      new Date(item.date).toLocaleString()
    )}${link}</div><div class="body">${renderMarkdown(item.text)}</div>`;
    const del = document.createElement("button");
    del.className = "delete";
    del.title = "Delete this";
    del.textContent = "✕";
    del.onclick = async () => {
      await updateTopics((topics) => {
        const t = topics.find((x) => x.id === topic.id);
        if (t) {
          t.items = t.items.filter((i) => i.id !== item.id);
          t.updatedAt = Date.now();
        }
      });
      renderTopic();
    };
    card.append(del);
    list.append(card);
  }
}

$("btn-guide").onclick = async () => {
  const topic = (await getTopics()).find((t) => t.id === currentTopicId);
  if (!topic) return;
  show($("notes-error"), false);
  $("btn-guide").disabled = true;
  notesBusy("Writing your study guide…");
  try {
    const material = topic.items.map((i) => `${i.title}\n${i.text}`).join("\n\n");
    const { parts, notice } = await piecesFor(material);
    const guides = [];
    const cards = [];
    for (const [i, part] of parts.entries()) {
      if (parts.length > 1) notesBusy(`Writing your study guide… (part ${i + 1} of ${parts.length})`);
      guides.push((await ask("guide", { text: part, topic: topic.name })).trim());
      cards.push(...parseCards(await ask("cards", { text: part, topic: topic.name })));
    }
    await updateTopics((topics) => {
      const t = topics.find((x) => x.id === topic.id);
      if (t) {
        t.guide = guides.join("\n\n");
        t.cards = cards;
        t.updatedAt = Date.now();
      }
    });
    notesBusy(`Study guide ready, with ${cards.length} flashcards. ${notice}`);
    renderTopic();
  } catch (error) {
    notesBusy("");
    showError($("notes-error"), error);
  } finally {
    setStatus();
    $("btn-guide").disabled = false;
  }
};

function topicAsMarkdown(topic) {
  const items = topic.items
    .map((i) => `### ${i.title}\n_${new Date(i.date).toLocaleString()}${i.url ? ` · ${i.url}` : ""}_\n\n${i.text}\n`)
    .join("\n");
  const cards = topic.cards.length ? `\n## Flashcards\n\n${topic.cards.map((c) => `- ${c.front} :: ${c.back}`).join("\n")}\n` : "";
  return `# ${topic.name}\n\n${topic.guide ? `${topic.guide}\n\n` : ""}## Saved pages and notes\n\n${items}${cards}`;
}

$("btn-copy-topic").onclick = async () => {
  const topic = (await getTopics()).find((t) => t.id === currentTopicId);
  if (!topic) return;
  await navigator.clipboard.writeText(topicAsMarkdown(topic));
  $("btn-copy-topic").textContent = "Copied!";
  setTimeout(() => ($("btn-copy-topic").textContent = "Copy"), 1500);
};

$("btn-download-topic").onclick = async () => {
  const topic = (await getTopics()).find((t) => t.id === currentTopicId);
  if (!topic) return;
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([topicAsMarkdown(topic)], { type: "text/markdown" }));
  a.download = `${topic.name.replace(/[\\/:*?"<>|]/g, "-")}.md`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
};

$("btn-delete-topic").onclick = async () => {
  const topic = (await getTopics()).find((t) => t.id === currentTopicId);
  if (!topic || !confirm(`Delete “${topic.name}” and everything saved in it? This can't be undone.`)) return;
  await updateTopics((topics) => {
    const at = topics.findIndex((t) => t.id === topic.id);
    if (at >= 0) topics.splice(at, 1);
  });
  showTopicList();
  renderTopics();
};

// ---- flashcards: see the front, think, flip, then "Got it" or "Again"

let deck = [];
let learned = 0;
let flipped = false;

$("btn-cards").onclick = async () => {
  const topic = (await getTopics()).find((t) => t.id === currentTopicId);
  if (!topic?.cards.length) return;
  deck = [...topic.cards].sort(() => Math.random() - 0.5);
  learned = 0;
  flipped = false;
  show($("cards-box"));
  drawCard();
  $("cards-box").scrollIntoView({ behavior: "smooth" });
};

$("card").onclick = () => {
  if (deck.length) {
    flipped = !flipped;
    drawCard();
  }
};

function cardButton(label, onclick, primary = false) {
  const b = document.createElement("button");
  b.textContent = label;
  if (primary) b.className = "primary";
  b.onclick = onclick;
  return b;
}

function drawCard() {
  const buttons = $("card-buttons");
  buttons.replaceChildren();
  const close = cardButton("Close", () => show($("cards-box"), false));
  if (!deck.length) {
    $("card-progress").textContent = "";
    $("card-front").textContent = "All done! 🎉";
    $("card-back").textContent = "Do another round tomorrow to make it stick.";
    show($("card-back"));
    buttons.append(cardButton("Start over", () => $("btn-cards").onclick(), true), close);
    return;
  }
  const card = deck[0];
  $("card-progress").textContent = `${learned} learned · ${deck.length} to go · say the answer in your head, then flip`;
  $("card-front").textContent = card.front;
  $("card-back").textContent = card.back;
  show($("card-back"), flipped);
  if (flipped) {
    buttons.append(
      cardButton("Again", () => {
        // Comes back a few cards later, so you see it again soon but not right away.
        deck.splice(Math.min(3, deck.length - 1) + 1, 0, deck.shift());
        flipped = false;
        drawCard();
      }),
      cardButton(
        "Got it",
        () => {
          deck.shift();
          learned += 1;
          flipped = false;
          drawCard();
        },
        true
      ),
      close
    );
  } else {
    buttons.append(cardButton("Show answer", () => ((flipped = true), drawCard()), true), close);
  }
}

// ---------------------------------------------------------------- explain

let lastReply = "";

async function runExplain(task) {
  const text = $("question").value.trim();
  if (!text) {
    showError($("explain-error"), new Error("Select some text on a page and press Alt+Shift+1, or paste a question above."));
    return;
  }
  const myAnswer = $("my-answer").value.trim();
  if (task === "check" && !myAnswer) {
    showError($("explain-error"), new Error("Type your answer and why you picked it first."));
    return;
  }
  show($("explain-error"), false);
  show($("explain-busy"));
  document.querySelectorAll("#tab-explain button").forEach((b) => (b.disabled = true));
  try {
    lastReply = (await ask(task, { text, myAnswer: myAnswer.slice(0, 2000) })).trim();
    $("reply").innerHTML = renderMarkdown(lastReply);
    if (task === "explain" && (await getAutoNotes())) saveExplanation(true);
  } catch (error) {
    showError($("explain-error"), error);
  } finally {
    show($("explain-busy"), false);
    setStatus();
    document.querySelectorAll("#tab-explain button").forEach((b) => (b.disabled = false));
    $("btn-add-note").disabled = !lastReply;
  }
}

$("btn-explain").onclick = () => runExplain("explain");
$("btn-hint").onclick = () => runExplain("hint");
$("btn-check").onclick = () => runExplain("check");
$("my-answer").onkeydown = (e) => e.key === "Enter" && runExplain("check");
$("btn-add-note").onclick = () => saveExplanation(false);

/** Saves the question and explanation to a topic (automatically picks the topic when `auto`). */
function saveExplanation(auto) {
  const question = $("question").value.trim();
  if (!question || !lastReply) return;
  const oneLine = question.replace(/\s+/g, " ");
  const title = oneLine.length > 60 ? oneLine.slice(0, 60) + "…" : oneLine;
  const material = `Question I studied:\n${question}\n\nExplanation:\n${lastReply}`;
  if (auto) {
    // Stay on the Explain tab; sort quietly in the background.
    autoSort(material, title);
  } else {
    startSort(material, title, "");
  }
}

async function autoSort(text, title) {
  try {
    const names = (await getTopics()).map((t) => t.name);
    const name = cleanTopicName(await ask("topic", { text, title, existing: names }), names);
    const notes = (await ask("notes", { text })).trim();
    await updateTopics((topics) => {
      let topic = topics.find((t) => t.name.toLowerCase() === name.toLowerCase());
      if (!topic) {
        topic = { id: crypto.randomUUID(), name, items: [], guide: "", cards: [], updatedAt: Date.now() };
        topics.push(topic);
      }
      topic.items.push({ id: crypto.randomUUID(), title, url: "", date: new Date().toISOString(), text: notes });
      topic.updatedAt = Date.now();
    });
    $("btn-add-note").textContent = `Saved to “${name}”`;
    setTimeout(() => ($("btn-add-note").textContent = "Save to a Topic"), 2500);
  } catch (error) {
    showError($("explain-error"), error);
  } finally {
    setStatus();
  }
}

// ---------------------------------------------------------------- quiz

let quiz = [];

async function fillQuizTopics() {
  const select = $("quiz-topic");
  const topics = await getTopics();
  select.replaceChildren(
    Object.assign(document.createElement("option"), { value: "", textContent: topics.length ? "Use a topic…" : "No topics yet" }),
    ...topics.map((t) => Object.assign(document.createElement("option"), { value: t.id, textContent: t.name }))
  );
}

$("quiz-topic").onchange = async () => {
  const topic = (await getTopics()).find((t) => t.id === $("quiz-topic").value);
  if (topic) $("quiz-notes").value = topic.items.map((i) => `${i.title}\n${i.text}`).join("\n\n");
};

$("btn-quiz").onclick = async () => {
  let text = $("quiz-notes").value.trim();
  show($("quiz-error"), false);
  show($("quiz-notice"), false);
  if (!text) {
    showError($("quiz-error"), new Error("Paste your notes first, or pick one of your topics."));
    return;
  }
  const limit = (await onBuiltIn()) ? BUILT_IN_CHUNK : SERVER_MAX_CHARS;
  if (text.length > limit) {
    text = text.slice(0, limit);
    $("quiz-notice").textContent = `The AI can only read about ${limit} characters at once, so this quiz covers the first part of your notes.`;
    show($("quiz-notice"));
  }
  show($("quiz-busy"));
  $("btn-quiz").disabled = true;
  try {
    const reply = await ask("quiz", { text, count: Number($("quiz-count").value) });
    quiz = parseQuiz(reply);
    if (!quiz.length) throw new Error("The quiz didn't come out right. Try again.");
    renderQuiz();
  } catch (error) {
    showError($("quiz-error"), error);
  } finally {
    show($("quiz-busy"), false);
    setStatus();
    $("btn-quiz").disabled = false;
    $("btn-quiz").textContent = quiz.length ? "New quiz" : "Make my quiz";
  }
};

function renderQuiz() {
  const list = $("quiz-list");
  list.replaceChildren();
  quiz.forEach((q, qi) => {
    const box = document.createElement("div");
    box.className = "question";
    const p = document.createElement("p");
    p.textContent = `${qi + 1}. ${q.question}`;
    box.append(p);
    q.choices.forEach((choice, ci) => {
      const b = document.createElement("button");
      b.className = "choice";
      b.textContent = `${"ABCDEF"[ci]}. ${choice}`;
      if (q.picked !== null) {
        b.disabled = true;
        if (ci === q.correct) b.classList.add("right");
        else if (ci === q.picked) b.classList.add("wrong");
      }
      b.onclick = () => {
        q.picked = ci;
        renderQuiz();
      };
      box.append(b);
    });
    if (q.picked !== null && q.explanation) {
      const why = document.createElement("p");
      why.className = "why";
      why.textContent = q.explanation;
      box.append(why);
    }
    list.append(box);
  });
  const answered = quiz.filter((q) => q.picked !== null).length;
  const right = quiz.filter((q) => q.picked === q.correct).length;
  $("quiz-score").textContent = `Score: ${right}/${answered}` + (answered === quiz.length ? " · Done!" : "");
  show($("quiz-score"), answered > 0);
}

// ---------------------------------------------------------------- settings / plan

async function refreshPlan() {
  if (!extpay || !CONFIG.serverUrl) return;
  show($("plan-box"));
  try {
    const user = await extpay.getUser();
    $("plan-status").textContent = user.paid
      ? "You're on the paid plan. Thanks!"
      : "Free plan: Chrome's built-in AI is always free. On computers without it, you get a few free online uses each day. Upgrade for more.";
    show($("btn-upgrade"), !user.paid);
    show($("btn-login"), !user.paid);
  } catch {
    $("plan-status").textContent = "Couldn't check your plan. Check your internet connection.";
  }
}
$("btn-upgrade").onclick = () => extpay?.openPaymentPage();
$("btn-login").onclick = () => extpay?.openLoginPage();
$("btn-shortcuts").onclick = () => chrome.tabs.create({ url: "chrome://extensions/shortcuts" });

// ---------------------------------------------------------------- requests from shortcuts and right-click

async function handleRequest(request) {
  if (!request) return;
  await chrome.storage.session.remove("request");
  if (request.action === "quiz") {
    openTab("quiz");
  } else if (request.action === "explain") {
    openTab("explain");
    show($("explain-error"), false);
    if (request.error) showError($("explain-error"), new Error(request.error));
    else if (request.text) {
      $("question").value = request.text.slice(0, SERVER_MAX_CHARS);
      $("my-answer").value = "";
      $("reply").replaceChildren();
      lastReply = "";
      $("btn-add-note").disabled = true;
    } else {
      showError($("explain-error"), new Error("Select the text you want explained first, then press Alt+Shift+1."));
    }
  } else if (request.action === "notes") {
    openTab("notes");
    if (request.error) showError($("notes-error"), new Error(request.error));
    else if (request.text) startSort(request.text, request.title || "Notes from a page", request.url);
  }
}

chrome.storage.session.onChanged.addListener((changes) => {
  if (changes.request?.newValue) handleRequest(changes.request.newValue);
});

// ---------------------------------------------------------------- start

(async () => {
  const { installId } = await chrome.storage.local.get("installId");
  if (!installId) await chrome.storage.local.set({ installId: crypto.randomUUID() });
  const auto = await getAutoNotes();
  document.querySelectorAll(".auto-notes").forEach((b) => (b.checked = auto));
  await refreshAIStatus();
  const { request } = await chrome.storage.session.get("request");
  await handleRequest(request);
})();
