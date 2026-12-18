#!/usr/bin/env bash
set -euo pipefail

SIZE="${MODEL_SIZE:-14b-q4km}"
mkdir -p models

case "$SIZE" in
  14b-q4km)
    URL="https://huggingface.co/unsloth/DeepSeek-R1-Distill-Qwen-14B-GGUF/resolve/main/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf"
    ;;
  32b-q2k)
    URL="https://huggingface.co/unsloth/DeepSeek-R1-Distill-Qwen-32B-GGUF/resolve/main/DeepSeek-R1-Distill-Qwen-32B-Q2_K.gguf"
    ;;
  *)
    echo "未知 model_size: $SIZE"
    exit 1
    ;;
esac

curl -L --retry 5 --retry-delay 5 -o models/model.gguf "$URL"
ls -lh models
chmod +x www/cgi-bin/chat.py
