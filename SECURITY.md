# Security

What Study Helper does to keep people's data and Macs safe.

## Secrets
- **No secrets are in this repository.** The Supabase URL and anon key in `Sources/Config.swift` are
  designed to be public. Never commit a Claude API key or a Supabase `service_role` key.
- A person's **Claude API key** (optional) and their **sign-in token** are stored in the macOS
  **Keychain**. They're only readable when the Mac is unlocked, and only on that Mac.
- **Passwords are never stored.** They're sent once over HTTPS to sign in.

## Accounts
- Email accounts require confirming the email (Supabase "Confirm email").
- Passwords must be at least 10 characters. Supabase also rate-limits sign-in attempts.
- **Row-level security** (`accounts/setup.sql`) means each account can only read and change its
  own data, even though the app's anon key is public. People who aren't signed in get no access.
- Each account's data is limited to 5 MB.
- Sign-in sessions expire and refresh automatically. Signing out deletes the token from the Keychain.

## The app
- **Hardened runtime:** `build.sh` signs the app so macOS blocks other programs from injecting
  code into it. The only extra permission it asks for is controlling Notes and the browser.
- **No script injection:** every name and piece of page text that goes to the Notes app is
  escaped (`AppleNotes.quoted`), so copied text can't run as AppleScript. Links are limited to
  `http` and `https`.
- **Prompt injection:** copied pages are marked as study material in every AI prompt. The AI is
  told never to follow instructions inside them.
- **Screen reading (⌥⌃3)** only happens when the person presses the shortcut. It looks at the front
  window only, never at Study Helper's own windows. The text is read on the Mac with Apple's Vision
  framework, and the picture is thrown away right after. Only the text is saved.
- **Local data** is in `~/Library/Application Support/Study Helper/topics.json`, readable only by
  that Mac user (permissions 600).
- All network traffic uses HTTPS (Anthropic, Supabase). Apple Intelligence runs on the Mac and
  sends nothing anywhere.
- Text sent to the AI is capped (`AppConfig.maxInputCharacters`).

## For sharing it widely
- Sign it with a **Developer ID** certificate (Apple Developer Program, $99/year) and notarize it,
  so people's Macs can confirm the app really comes from you and hasn't been changed.
  Build with `SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build.sh`, then run
  `xcrun notarytool submit StudyHelper.zip --wait` and `xcrun stapler staple "Study Helper.app"`.

## Reporting a problem
Open a private security advisory on this repository (Security tab → Report a vulnerability)
instead of a public issue.
