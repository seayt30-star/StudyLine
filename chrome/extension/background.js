// Opens the side panel and collects text from the page for it.
importScripts("config.js", "ExtPay.js");

const CONFIG = self.STUDY_HELPER_CONFIG;
if (CONFIG.extpayId) ExtPay(CONFIG.extpayId).startBackground();

chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true }).catch(() => {});

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({ id: "explain", title: "Explain with Study Helper", contexts: ["selection"] });
    chrome.contextMenus.create({ id: "notes", title: "Save this page to a Study Helper topic", contexts: ["page"] });
  });
});

chrome.commands.onCommand.addListener((command, tab) => start(command, tab));

chrome.contextMenus.onClicked.addListener((info, tab) => {
  start(info.menuItemId === "explain" ? "explain" : "notes", tab, info.selectionText);
});

function start(action, tab, selection = "") {
  if (!tab) return;
  // Open the panel right away, while Chrome still counts this as something the user did.
  chrome.sidePanel.open({ windowId: tab.windowId }).catch(() => {});
  collect(action, tab, selection);
}

async function collect(action, tab, selection) {
  const request = { action, title: tab.title || "", url: tab.url || "", text: selection, at: Date.now() };
  if (action !== "quiz" && !selection) {
    try {
      const [result] = await chrome.scripting.executeScript({
        target: { tabId: tab.id },
        func: (mode) => (mode === "explain" ? String(getSelection()) : document.body.innerText),
        args: [action],
      });
      request.text = (result?.result || "").trim();
    } catch {
      request.error =
        "Chrome doesn't let extensions read this page (for example, Chrome's own pages or some PDFs). Copy the text and paste it into Study Helper instead.";
    }
  }
  await chrome.storage.session.set({ request });
}
