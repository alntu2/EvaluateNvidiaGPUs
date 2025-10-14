#!/bin/bash
set -e

# =====================================================
# Ollama 離線多模型安裝腳本 (for Offline GPU Server)
# 適用環境：Ubuntu 22.04 + CUDA + H100 / H200
# =====================================================

echo "=== [1/9] 檢查 GPU 與驅動 ==="
if ! command -v nvidia-smi &>/dev/null; then
  echo "❌ 錯誤：未偵測到 nvidia-smi，請確認已安裝驅動與 CUDA"
  exit 1
fi
nvidia-smi || true

echo "=== [2/9] 檢查 Docker 與 NVIDIA Runtime ==="
if ! command -v docker &>/dev/null; then
  echo "❌ 未安裝 Docker，請先安裝 docker-ce"
  exit 1
fi
if ! docker info | grep -q "Runtimes:.*nvidia"; then
  echo "⚠️ 注意：Docker 未啟用 NVIDIA runtime，請安裝 nvidia-container-toolkit"
fi

echo "=== [3/9] 確認檔案存在 ==="
for f in ollama_docker_image.tar ollama_models_multi.tar.gz SHA256SUMS; do
  if [ ! -f "$f" ]; then
    echo "❌ 缺少檔案：$f"
    exit 1
  fi
done

echo "=== [4/9] 驗證 SHA256 校驗碼 ==="
sha256sum -c SHA256SUMS

echo "=== [5/9] 匯入 Docker 映像 ==="
docker load -i ollama_docker_image.tar

echo "=== [6/9] 匯入模型資料 ==="
mkdir -p ~/.ollama
tar xzf ollama_models_multi.tar.gz -C ~/

echo "=== [7/9] 啟動 Ollama 容器 (GPU 模式) ==="
docker stop ollama 2>/dev/null || true
docker rm ollama 2>/dev/null || true

docker run -d --gpus all \
  -v ~/.ollama:/root/.ollama \
  -p 11434:11434 \
  --restart unless-stopped \
  --name ollama \
  ollama/ollama:latest

echo "=== [8/9] 檢查容器與 GPU 狀態 ==="
sleep 5
docker ps | grep ollama
docker logs ollama | tail -n 20

echo "=== [9/9] 顯示可用模型 ==="
curl -s http://localhost:11434/api/tags | jq '.models[].name' || echo "（可稍後用 curl 檢查）"

echo ""
echo "✅ 離線 Ollama 已成功啟動！"
echo "可用以下命令測試模型："
echo ""
echo 'curl http://localhost:11434/api/generate -d \'{"model":"llama3","prompt":"Hello"}\''
echo 'curl http://localhost:11434/api/generate -d \'{"model":"mistral","prompt":"你好"}\''
