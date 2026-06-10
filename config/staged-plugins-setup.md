# Optional plugin setup

`config/openclaw-desired-state.json5` is an example additive config patch. Some
plugins require API keys or service URLs before they are useful. Keep those
secrets on the VM, not in this repo.

## Web search providers

The web-search providers share the shape
`plugins.entries.<name>.config.webSearch.apiKey`. Prefer environment variables or
hidden prompts when possible.

| Plugin | Config path | Env alternative |
| --- | --- | --- |
| exa | `plugins.entries.exa.config.webSearch.apiKey` | `EXA_API_KEY` |
| tavily | `plugins.entries.tavily.config.webSearch.apiKey` | `TAVILY_API_KEY` |
| firecrawl | `plugins.entries.firecrawl.config.webSearch.apiKey` | `FIRECRAWL_API_KEY` |
| perplexity | `plugins.entries.perplexity.config.webSearch.apiKey` | `PERPLEXITY_API_KEY` |

Example:

```bash
openclaw config patch --stdin <<<'{plugins:{entries:{tavily:{config:{webSearch:{apiKey:"<TAVILY_KEY>"}}}}}}'
openclaw config validate
openclaw gateway restart
```

## SearXNG, no API key

A self-hosted SearXNG instance can be bound to loopback and used through the
OpenClaw searxng plugin.

```bash
sudo apt-get install -y docker.io
sudo systemctl enable --now docker
mkdir -p ~/searxng
cat > ~/searxng/settings.yml <<YML
use_default_settings: true
server:
  secret_key: "$(openssl rand -hex 32)"
search:
  formats: [html, json]
YML

docker run -d --name searxng --restart unless-stopped \
  -p 127.0.0.1:8888:8080 \
  -v ~/searxng:/etc/searxng \
  searxng/searxng

openclaw config patch --stdin <<<'{plugins:{entries:{searxng:{enabled:true,config:{webSearch:{baseUrl:"http://localhost:8888"}}}}}}'
```

## nano-pdf

`nano-pdf` needs a Gemini key and PDF/OCR system packages.

```bash
sudo apt-get install -y poppler-utils tesseract-ocr
openclaw config patch --stdin <<<'{skills:{entries:{"nano-pdf":{config:{geminiApiKey:"<GEMINI_KEY>"}}}}}'
openclaw skills check nano-pdf
```

## Verify

```bash
openclaw plugins check
openclaw skills check
openclaw config validate
```
