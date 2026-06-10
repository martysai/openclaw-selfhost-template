#!/usr/bin/env bash
# OpenClaw free-tier fallback setup.
# Securely captures provider API keys via hidden prompts (never echoed),
# stores them as OpenClaw auth profiles, and registers fallback models.
set -uo pipefail
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

oc() { openclaw "$@"; }

add_keyed_fallback() {
  local name="$1" provider="$2" url="$3" model="$4"
  echo
  echo "== ${name} =="
  echo "   Free key: ${url}"
  local KEY=""
  read -rsp "   Paste ${name} API key (Enter to skip): " KEY; echo
  if [ -z "$KEY" ]; then echo "   skipped."; return 0; fi
  if printf '%s\n' "$KEY" | oc models auth paste-api-key --provider "$provider" --profile-id "${provider}:manual" >/dev/null 2>&1; then
    echo "   key stored (${provider}:manual)"
  else
    echo "   ERROR storing ${name} key"; KEY=""; return 1
  fi
  KEY=""
  if oc models fallbacks add "$model" >/dev/null 2>&1; then
    echo "   fallback added: ${model}"
  else
    echo "   NOTE: could not add ${model}; check: openclaw models list | grep ${provider}"
  fi
}

echo "OpenClaw free-tier fallback setup"
echo "Primary model stays github-copilot/claude-sonnet-4.5; these are fallbacks."

add_keyed_fallback "Groq"   groq   "https://console.groq.com/keys"                 "groq/llama-3.3-70b-versatile"
add_keyed_fallback "NVIDIA" nvidia "https://build.nvidia.com  (login -> Get API Key)" "nvidia/nemotron-3-super-120b-a12b"

# Gemini: model ids appear only after the key is added, so discover dynamically.
echo
echo "== Google Gemini =="
echo "   Free key: https://aistudio.google.com/apikey"
GKEY=""
read -rsp "   Paste Gemini API key (Enter to skip): " GKEY; echo
if [ -n "$GKEY" ]; then
  if printf '%s\n' "$GKEY" | oc models auth paste-api-key --provider google --profile-id google:manual >/dev/null 2>&1; then
    echo "   key stored (google:manual)"
    GKEY=""
    GM=$(oc models list --all 2>/dev/null | grep -oE '^google/gemini[^[:space:]]*' | grep -iE 'flash' | head -1)
    [ -z "$GM" ] && GM=$(oc models list --all 2>/dev/null | grep -oE '^google/gemini[^[:space:]]*' | head -1)
    if [ -n "$GM" ]; then
      oc models fallbacks add "$GM" >/dev/null 2>&1 && echo "   fallback added: ${GM}"
    else
      echo "   NOTE: no google/gemini model id detected; run: openclaw models list | grep google"
    fi
  else
    echo "   ERROR storing Gemini key"; GKEY=""
  fi
else
  echo "   skipped."
fi

echo
echo "Current fallback chain:"
oc models fallbacks list
echo
echo "Applying (gateway restart)..."
oc gateway restart >/dev/null 2>&1 && echo "gateway restarted." || echo "restart manually: openclaw gateway restart"
echo "Done."
