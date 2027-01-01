#!/bin/bash
# Talkspun's privacy promise, checked on every change: only PackStore.swift may use the network, and only to download
# language packs. AppleSpeech.swift may ask macOS to download Apple's own English model.
set -euo pipefail
cd "$(dirname "$0")/.."
found=$(grep -rlE 'URLSession|URLRequest|NWConnection|NWListener|CFSocket|CFStream|import Network|\bsocket\(|getaddrinfo|Data\(contentsOf: *URL\(string|WKWebView|curl ' Sources || true)
if [[ $found != Sources/TalkspunCore/Speech/PackStore.swift ]]; then
  echo "Network code belongs in Sources/TalkspunCore/Speech/PackStore.swift only. Found in:" >&2
  echo "${found:-nowhere}" >&2
  exit 1
fi
hosts=$(grep -ohE 'https?://[A-Za-z0-9./_-]+' "$found" | sed -E 's#https?://([^/]+).*#\1#' | sort -u)
[[ $hosts == huggingface.co ]] || { echo "Unexpected hosts: $hosts" >&2; exit 1; }
apple=$(grep -rlE 'AssetInventory|assetInstallationRequest' Sources || true)
if [[ $apple != Sources/TalkspunCore/Speech/AppleSpeech.swift ]]; then
  echo "Apple's model is downloaded in Sources/TalkspunCore/Speech/AppleSpeech.swift only. Found in:" >&2
  echo "${apple:-nowhere}" >&2
  exit 1
fi
# This one may send audio to Apple's servers.
if grep -rn 'SFSpeechRecognizer' Sources; then echo "Use SpeechTranscriber, which stays on the Mac." >&2; exit 1; fi
echo "Network use: $found, $hosts only"
