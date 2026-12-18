#!/usr/bin/env bash
set -e

sudo apt-get update -qq
sudo apt-get install -y -qq busybox unzip libgomp1

# 1) 下载 llama.cpp 预编译包
mkdir -p llama-bin
LLAMA_URL="https://github.com/ggml-org/llama.cpp/releases/download/b13435/llama-b13435-bin-ubuntu-x64.tar.gz"
echo "下载 llama.cpp: $LLAMA_URL"
curl -L --retry 3 -o /tmp/llama.tar.gz "$LLAMA_URL"
tar -xzf /tmp/llama.tar.gz -C llama-bin

SERVER=$(find llama-bin -type f -name llama-server | head -1)
if [ -z "$SERVER" ]; then
  echo "没找到 llama-server"
  find llama-bin -maxdepth 4 -type f | head -80
  exit 1
fi
chmod +x "$SERVER"
BIN_DIR=$(dirname "$SERVER")
export LD_LIBRARY_PATH="$BIN_DIR:${LD_LIBRARY_PATH:-}"
echo "llama-server: $SERVER"
"$SERVER" --version || true

# 2) 下载模型
mkdir -p models
MODEL_URL="https://huggingface.co/unsloth/DeepSeek-R1-Distill-Qwen-14B-GGUF/resolve/main/DeepSeek-R1-Distill-Qwen-14B-Q4_K_M.gguf"
echo "下载模型: $MODEL_URL"
curl -L --retry 5 --retry-delay 5 -o models/model.gguf "$MODEL_URL"
ls -lh models/model.gguf

# 3) 生成 CGI 前端和接口脚本
mkdir -p www/cgi-bin

cat <<'EOF' > www/index.html
<!doctype html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>DeepSeek-R1 Chat</title>
<style>
body{font-family:system-ui,sans-serif;max-width:820px;margin:0 auto;padding:16px;background:#f5f5f7}
#chat{height:60vh;overflow-y:auto;background:#fff;border-radius:8px;padding:12px;box-shadow:0 1px 3px rgba(0,0,0,.1)}
.msg{padding:8px 12px;border-radius:8px;margin:8px 0;white-space:pre-wrap;word-break:break-word;line-height:1.5}
.user{background:#e3f2fd}.assistant{background:#f0f0f0}
.think{background:#fff8e1;color:#8d6e63;font-size:13px;font-style:italic}
form{display:flex;gap:8px;margin-top:12px}
textarea{flex:1;padding:8px;border-radius:8px;border:1px solid #ccc;font-family:inherit;resize:vertical}
button{padding:8px 20px;border-radius:8px;border:none;background:#1976d2;color:#fff;cursor:pointer;font-size:15px}
button:disabled{background:#aaa}
</style>
</head>
<body>
<h1>DeepSeek-R1 · CGI Chat</h1>
<div id="chat"></div>
<form id="f">
  <textarea id="p" rows="2" placeholder="输入你的问题..." required></textarea>
  <button type="submit" id="btn">发送</button>
</form>
<script>
const chat=document.getElementById('chat'),f=document.getElementById('f'),p=document.getElementById('p'),btn=document.getElementById('btn');
function append(cls,text){const d=document.createElement('div');d.className='msg '+cls;d.textContent=text;chat.appendChild(d);chat.scrollTop=chat.scrollHeight;return d;}
f.addEventListener('submit',async e=>{
  e.preventDefault();const prompt=p.value.trim();if(!prompt)return;
  p.value='';btn.disabled=true;append('user',prompt);
  const pending=append('assistant','思考中…');
  try{
    const r=await fetch('/cgi-bin/chat.py',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({prompt,max_tokens:512})});
    const j=await r.json();pending.remove();
    if(j.error){append('assistant','❌ 错误: '+j.error+(j.detail?'\n'+j.detail:''));return;}
    const msg=j.choices?.[0]?.message||{};
    let reasoning=msg.reasoning_content||'',content=msg.content||'';
    if(!reasoning&&content.includes('<think>')){
      const m=content.match(/<think>([\s\S]*?)<\/think>/);
      if(m){reasoning=m[1].trim();content=content.replace(/<think>[\s\S]*?<\/think>/,'').trim();}
    }
    if(reasoning)append('think','💭 '+reasoning);
    append('assistant',content||'(空回复)');
  }catch(err){pending.textContent='❌ 网络错误: '+err;}
  finally{btn.disabled=false;}
});
p.addEventListener('keydown',e=>{if(e.key==='Enter'&&(e.ctrlKey||e.metaKey))f.requestSubmit();});
</script>
</body>
</html>
EOF

cat <<'EOF' > www/cgi-bin/chat.py
#!/usr/bin/env python3
import json, os, sys, urllib.error, urllib.request
LLAMA_URL = os.environ.get("LLAMA_URL", "http://127.0.0.1:8080/v1/chat/completions")
API_KEY = "sk-llama-r1"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

def send_json(obj, status=200):
    data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
    out = sys.stdout.buffer
    out.write(f"Status: {status} OK\r\n".encode())
    out.write(b"Content-Type: application/json; charset=utf-8\r\n")
    out.write(b"Content-Length: " + str(len(data)).encode() + b"\r\n\r\n")
    out.write(data)

def main():
    if os.environ.get("REQUEST_METHOD", "GET") != "POST":
        send_json({"error": "use POST"}, 405); return
    try:
        length = int(os.environ.get("CONTENT_LENGTH") or 0)
        body = sys.stdin.buffer.read(length) if length > 0 else b""
        payload = json.loads(body.decode("utf-8") or "{}")
    except Exception:
        payload = {}
    prompt = (payload.get("prompt") or "").strip()
    if not prompt:
        send_json({"error": "empty prompt"}, 400); return
    max_tokens = int(payload.get("max_tokens") or 512)
    req_body = json.dumps({
        "model": "deepseek-r1-14b",
        "messages": [
            {"role": "system", "content": "You are a helpful assistant. Answer concisely."},
            {"role": "user", "content": prompt}
        ],
        "max_tokens": max_tokens,
        "temperature": 0.6,
        "stream": False
    }).encode("utf-8")
    req = urllib.request.Request(
        LLAMA_URL,
        data=req_body,
        headers={
            "Content-Type": "application/json",
            "Authorization": "Bearer " + API_KEY
        }
    )
    try:
        with opener.open(req, timeout=900) as resp:
            data = resp.read()
        out = sys.stdout.buffer
        out.write(b"Status: 200 OK\r\n")
        out.write(b"Content-Type: application/json; charset=utf-8\r\n")
        out.write(b"Content-Length: " + str(len(data)).encode() + b"\r\n\r\n")
        out.write(data)
    except urllib.error.HTTPError as e:
        send_json({"error": f"llama-server {e.code}", "detail": e.read().decode("utf-8","ignore")}, 502)
    except Exception as e:
        send_json({"error": str(e)}, 502)

if __name__ == "__main__":
    main()
EOF
chmod +x www/cgi-bin/chat.py

# 4) 启动 llama-server（开启别名和 API Key）
echo "启动 llama-server..."
nohup "$SERVER" -m models/model.gguf \
  --host 127.0.0.1 --port 8080 \
  -a deepseek-r1-14b \
  --api-key sk-llama-r1 \
  -c 2048 -t "$(nproc)" \
  > /tmp/llama.log 2>&1 &
LLAMA_PID=$!

ready=0
for i in $(seq 1 180); do
  if curl -sf http://127.0.0.1:8080/health >/dev/null 2>&1; then
    echo "llama-server ready after $((i*5))s"
    ready=1; break
  fi
  if ! kill -0 "$LLAMA_PID" 2>/dev/null; then
    echo "llama-server 退出，日志："
    tail -100 /tmp/llama.log
    exit 1
  fi
  sleep 5
done
if [ "$ready" -ne 1 ]; then
  echo "llama-server 启动超时："
  tail -100 /tmp/llama.log
  exit 1
fi

# 5) 启动 busybox httpd（CGI 网页）
nohup busybox httpd -f -p 8000 -h "$PWD/www" > /tmp/httpd.log 2>&1 &
sleep 2
curl -sfI http://127.0.0.1:8000/ >/dev/null && echo "httpd OK"

# 6) 下载 cloudflared
CF_URL="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64"
echo "下载 cloudflared: $CF_URL"
curl -L --retry 3 -o /tmp/cloudflared "$CF_URL"
chmod +x /tmp/cloudflared
/tmp/cloudflared --version

# 7) 两个隧道：8000 给 CGI Web，8080 给 OpenAI API
nohup /tmp/cloudflared tunnel --url http://127.0.0.1:8000 --no-autoupdate > /tmp/cf-web.log 2>&1 &
nohup /tmp/cloudflared tunnel --url http://127.0.0.1:8080 --no-autoupdate > /tmp/cf-api.log 2>&1 &

WEB_URL=""
API_URL=""
for i in $(seq 1 30); do
  WEB_URL=$(grep -oE 'https://[a-zA-Z0-9.-]+\.trycloudflare\.com' /tmp/cf-web.log | head -1 || true)
  API_URL=$(grep -oE 'https://[a-zA-Z0-9.-]+\.trycloudflare\.com' /tmp/cf-api.log | head -1 || true)
  if [ -n "$WEB_URL" ] && [ -n "$API_URL" ]; then
    break
  fi
  sleep 2
done

echo "=========================================================="
echo "CGI 聊天网页: $WEB_URL"
echo "OpenAI API Base URL: $API_URL/v1"
echo "API Key: sk-llama-r1"
echo "Model: deepseek-r1-14b"
echo "=========================================================="

tail -n 20 -f /tmp/cf-web.log /tmp/cf-api.log
