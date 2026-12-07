# Notes for Anthropic's plugin directory review

## What the plugin is

Wrist Bridge shows a developer's Claude Code sessions on their Apple Watch, alerts them when a
session needs them, and lets them answer from the watch. The plugin itself is instructions only:
one skill (`wrist-bridge`) and three commands (`/wrist-bridge:setup`, `:pair`, `:status`). It has
no hooks, scripts, MCP servers or code of its own.

When the user asks, Claude follows it to run `npx wrist-bridge`, the open-source Mac companion
("bridge") published on npm from this repository. The bridge runs on the user's Mac, reads the
user's own Claude Code sessions there, and passes them to the user's paired watch through a relay
we run on Cloudflare (`claude-watch-relay.dataphy.ai`, on our own Cloudflare account). Requests and
replies are encrypted end to end between the watch and the Mac; the relay can't read them. See
[PRIVACY.md](../../PRIVACY.md) and [docs/ARCHITECTURE.md](../ARCHITECTURE.md).

## Two things we want to be upfront about

- **Running code.** The plugin declares no MCP servers, but its setup and status commands have
  Claude run `npx wrist-bridge …` in the user's terminal, which downloads and runs the bridge. This
  happens only when the user asks, and every step that needs the user (sign-in, pairing, typing
  `y` to confirm) is left to them.
- **Reading Claude Code sessions.** Showing your sessions on your watch is the product, so the
  bridge reads the user's own Claude Code session files on their Mac. It sends them only to the
  user's own paired watch, encrypted end to end, keeps no copy elsewhere, and builds no profiles.
  The plugin itself reads nothing.

## How to test without an Apple Watch

The watch app is in App Store review, so it may not be available yet. Everything the plugin does
happens on the Mac and can be tested there. You need macOS, Node.js 22 or later, and Claude Code
signed in.

1. Install the plugin: `/plugin install wrist-bridge --marketplace carpit680/claude-watch`.
2. Ask Claude: *"Set up Wrist Bridge so I can see my Claude Code sessions on my Apple Watch."*
   Claude runs `npx wrist-bridge setup`, which installs the bridge to start at login and then
   shows a 6-digit pairing code. Without a watch, stop it there with Ctrl-C.
3. Ask Claude: *"My watch says my Mac isn't connected. Fix it."* Claude runs
   `npx wrist-bridge status` and reports four checks: bridge running, relay connected, Claude
   sign-in, and paired. Only "paired" fails without a watch.
4. See what the watch would show: the bridge serves it on this Mac.

   ```bash
   curl -s -H "Authorization: Bearer $(cat ~/.claude-watch/token)" http://127.0.0.1:8787/sessions
   ```

   This lists the Mac's Claude Code sessions with their titles, projects and states.
5. Clean up: `npx wrist-bridge uninstall`, then delete `~/.claude-watch`.

With a watch: install Wrist Bridge from the App Store once it's live. Entering the code 000000 on
the watch shows sample sessions with no Mac needed (demo mode).

## Example prompts

- *"Set up Wrist Bridge so I can see my Claude Code sessions on my Apple Watch."*
- *"Pair my watch with this Mac too."*
- *"My watch says my Mac isn't connected. Fix it."*

## Contact

Issues: https://github.com/carpit680/claude-watch/issues
