# Study Helper for Chrome (Chromebooks, Macs, Windows)

A Chrome extension with a side panel for studying: explanations and hints, practice quizzes, and
topics with study guides and flashcards. It explains the ideas instead of giving away answers.

| Shortcut | What it does |
|---|---|
| Alt+Shift+1 (Option+Shift+1 on Mac) | Explain the text you selected on the page |
| Alt+Shift+2 | Practice quiz |
| Alt+Shift+3 | Sort the page you're on into a topic |

You can also right-click selected text and choose **Explain with Study Helper**, or right-click a page
and choose **Save this page to a Study Helper topic**. To change the shortcuts, go to
`chrome://extensions/shortcuts`.

## Topics, study guides and flashcards

Press Alt+Shift+3 on a page. Study Helper suggests a topic: keep it, pick one of yours, or type a new
one. Then click **Save to Topic**, and it makes notes on the page. Open a topic in the **Topics** tab and
click **Create Study Guide** to get big ideas, key terms, memory tricks and self-check questions,
plus flashcards. **Practice Flashcards** shows the front of each card. Flip it, then choose **Got it**
or **Again**. Cards you miss come back a few cards later.

## How it stays free

1. **Chrome's built-in AI (free, for everyone).** On computers that can run it, the AI runs inside
   Chrome itself, so it costs nothing and nobody needs an account or key. That means Chrome 138+
   on a recent Mac, Windows or Linux computer, or a Chromebook Plus, with enough memory and disk
   space. Chrome downloads the model the first time it's used.
2. **Your server (optional, for everything else).** Most school Chromebooks can't run Chrome's AI.
   For them you can run the small server in `server/`, which uses the cheapest Claude model with your
   API key. It gives each person a few free uses a day, and caps the total, so your bill stays small.
   That's about $0.0003 per explanation, so the default cap of 300 free uses a day is about $0.10.
   It runs on Cloudflare Workers' free plan.
3. **Charging (optional).** With ExtensionPay (extensionpay.com, payments through Stripe), people
   who pay get more server uses each day. Chrome's built-in AI is always free.

## Try it

1. Download **StudyHelper-Chrome.zip** from this repository's **Releases** (or use the `extension`
   folder here) and unzip it.
2. Open `chrome://extensions`, turn on **Developer mode**, click **Load unpacked**, and pick the
   unzipped `extension` folder.
3. Click the Study Helper icon to open the side panel.

## Set up the server (optional)

You need a Cloudflare account and a Claude API key (console.anthropic.com).
```bash
cd server && npm install
```
```bash
npx wrangler login
```
```bash
npx wrangler kv namespace create USAGE
```
Paste the id it prints into `wrangler.toml`, then:
```bash
npx wrangler secret put ANTHROPIC_API_KEY
```
```bash
npx wrangler deploy
```
Put the URL it prints into `extension/config.js` as `serverUrl`.

## Charging (optional)

Register the extension at extensionpay.com. Put its id in `extension/config.js` (`extpayId`) and in
`server/wrangler.toml` (`EXTPAY_ID`), then deploy the server again.

## Publishing

Zip the `extension` folder and upload it in the Chrome Web Store Developer Dashboard (one-time $5
registration). Schools can then allow it for their students' Chromebooks in the Google Admin console.

## Notes and privacy

Topics are saved in the browser (`chrome.storage.local`) for that person's Chrome profile. Each
topic can be copied or downloaded as a file. With Chrome's built-in AI, nothing leaves the computer. With the server,
the text you ask about goes to your server and to Anthropic.
