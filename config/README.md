# OpenClaw config template

`openclaw-desired-state.json5` is an example additive config patch. It is meant
as a starting point for a self-hosted VM, not a universal default.

Apply with:

```bash
openclaw config patch --file config/openclaw-desired-state.json5
openclaw config validate
openclaw gateway restart
```

## Principles

- Keep credentials out of this repo.
- Enable only the channels, providers, and skills you actually use.
- Treat this file as additive desired state, not a full config replacement.
- Inspect schema with `openclaw config schema` or OpenClaw docs before adding
  unfamiliar keys.

## Suggested categories

| Category | Examples | Notes |
| --- | --- | --- |
| Channels | Telegram, Discord | Enable only after tokens are configured securely on the VM. |
| Models/providers | GitHub Copilot, Groq, OpenAI-compatible providers | Configure auth profiles outside git. |
| Web search | DuckDuckGo, SearXNG, Tavily, Exa, Firecrawl, Perplexity | API-keyed providers need secrets or env vars. |
| Content | document extraction, readability | Useful for research/document tasks. |
| Memory | memory-core, memory-wiki | Check privacy and storage paths before enabling. |
| Skills | github, coding-agent, tmux, summarize | Some require external CLIs. |

## Small-VM reliability knobs

The example desired-state includes conservative defaults for small self-hosted
VMs:

- active transcript compaction before prompts grow too large;
- shorter exec timeout for accidental long-running commands;
- loop detection for repeated identical tool calls.

Tune these to your own VM size and usage pattern.

## Gateway systemd drop-in

Some runtime limits are better enforced by systemd than by OpenClaw config. See:

```text
systemd/openclaw-gateway.service.d/throttle-limits.conf
```

Copy it to:

```text
~/.config/systemd/user/openclaw-gateway.service.d/throttle-limits.conf
```

Then reload and restart:

```bash
systemctl --user daemon-reload
systemctl --user restart openclaw-gateway.service
systemctl --user show openclaw-gateway.service -p MemoryHigh -p MemoryMax
```
