---
layout: ../layouts/Article.astro
title: Support
description: Help with RouteFM — contact, and answers to common questions.
---

Email [support@routefm.com](mailto:support@routefm.com) and we’ll get back to you, usually within two working days. Please include your device, its system version and the RouteFM version (Mac: RouteFM › About RouteFM).

## Frequently asked questions

### How do I use the AI commands?

Choose a service in Settings › AI. For Claude or OpenAI, paste an API key from the provider’s website ([Anthropic](https://console.anthropic.com/) or [OpenAI](https://platform.openai.com/api-keys)); usage is billed by them. With Other…, RouteFM uses any OpenAI- or Anthropic-compatible server, including one running on your own Mac such as [Ollama](https://ollama.com/). If no key is set yet, the AI bar shows an Add API Key… button that takes you there. Every AI plan is shown for your approval before anything changes, and deletions go to the Trash.

### How do I install or update RouteFM on my Mac?

With [Homebrew](https://brew.sh/), run `brew trust --cask 3mincan/routefm/routefm && brew install --cask 3mincan/routefm/routefm` (Homebrew installs apps from other taps only after you trust them), and later `brew upgrade --cask routefm` to update. You can also [download the DMG](https://github.com/3mincan/homebrew-routefm/releases/latest/download/RouteFM.dmg) and drag RouteFM to Applications. The iPhone and iPad app comes from the App Store.

### Why does macOS ask before RouteFM opens some folders?

macOS asks before any app opens Desktop, Documents, Downloads, iCloud Drive or removable drives. Click Allow once and RouteFM remembers it. To skip the questions for every folder, turn RouteFM on in System Settings › Privacy & Security › Full Disk Access.

### How do I connect my iPhone wirelessly?

Install RouteFM on the iPhone, sign in to the same Apple Account as your Mac, and turn on Mac Access. The iPhone then appears in the Phone pane on your Mac. With a cable, unlock the iPhone and tap “Trust” if asked.

### A server says its identity (host key) changed

RouteFM remembers each SFTP server’s identity and warns you if it changes, because that can mean someone is intercepting the connection. If you know the server was reinstalled, remove it and add it again.

### Can I undo a change?

Yes. On the Mac, press ⌘Z right after a copy, move, rename or delete — including ones an AI plan made. Deleted items go to the Trash.

## More

- [Privacy Policy](/privacy)
