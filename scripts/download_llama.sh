#!/usr/bin/env bash
set -euo pipefail

mkdir -p llama-bin

URL=""

# 方案 A：latest release 里的 nightly-tag.txt -> 拼 URL
LATEST_ASSET=$(curl -fsSL "https://api.github.com/repos/ggml-org/llama.cpp/releases/latest" \
  | grep -oE 'https://[^"]*nightly-tag\.txt' | head -1 || true)

if [ -n "$LATEST_ASSET" ]; then
  BUILD=$(curl -fsSL "$LATEST_ASSET" | tr -d '[:space:]\r\n')
  echo "nightly-tag.txt 内容: [$BUILD]"
  if [ -n "$BUILD" ]; then
    for ext in zip tar.gz; do
      CANDIDATE="https://github.com/ggml-org/llama.cpp/releases/download/${BUILD}/llama-${BUILD}-bin-ubuntu-x64.${ext}"
      if curl -fsSLI "$CANDIDATE" >/dev/null 2>&1; then
        URL="$CANDIDATE"
        echo "方案 A 命中: $URL"
        break
      fi
    done
  fi
fi

# 方案 B：遍历最近 50 个 release
if [ -z "$URL" ]; then
  echo "方案 A 未命中，遍历 release 列表..."
  ALL_URLS=$(curl -fsSL "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=50" \
    | grep -oE 'https://[^"]*bin-ubuntu-x64\.(zip|tar\.gz)' || true)
  URL=$(echo "$ALL_URLS" | grep -vE '(cuda|vulkan|rocm|sycl)' | head -1 || true)
  if [ -z "$URL" ]; then
    URL=$(echo "$ALL_URLS" | head -1 || true)
  fi
  [ -n "$URL" ] && echo "方案 B 命中: $URL"
fi

if [ -z "$URL" ]; then
  echo "找不到 ubuntu-x64 二进制。最近 5 个 release 的全部资产："
  curl -fsSL "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=5" \
    | grep -oE '"browser_download_url": *"[^"]*"' | head -50
  exit 1
fi

echo "最终下载: $URL"
curl -L --retry 3 --retry-delay 5 -o /tmp/llama.bin "$URL"

case "$URL" in
  *.zip)
    sudo apt-get update -qq && sudo apt-get install -y -qq unzip >/dev/null
    unzip -o /tmp/llama.bin -d llama-bin
    ;;
  *.tar.gz)
    tar -xzf /tmp/llama.bin -C llama-bin
    ;;
esac

SERVER=$(find llama-bin -type f -name llama-server | head -1)
if [ -z "$SERVER" ]; then
  echo "解压后未找到 llama-server，目录内容："
  find llama-bin -maxdepth 3 -type f | head -50
  exit 1
fi
chmod +x "$SERVER"
echo "llama-server: $SERVER"
"$SERVER" --version || true
