#!/bin/bash
set -e

# =====================================================
# Ollama Docker Wrapper (新版支援完整模型名稱)
# 使用方法：
#   ./ollama_wrapper_v2.sh list
#   ./ollama_wrapper_v2.sh generate <full_model_name> "<prompt>"
# =====================================================

CONTAINER_NAME="ollama"
OLLAMA_HOST_DIR="$HOME/.ollama"

# 確認 Docker 容器是否啟動
check_container() {
    if ! docker ps --format '{{.Names}}' | grep -q "^$CONTAINER_NAME$"; then
        echo "🔄 Ollama 容器未啟動，嘗試啟動..."
        docker run -d --gpus all \
            -v "$OLLAMA_HOST_DIR:/root/.ollama" \
            -p 11434:11434 \
            --restart unless-stopped \
            --name $CONTAINER_NAME \
            ollama/ollama:latest
        sleep 5
        echo "✅ Ollama 容器已啟動"
    fi
}

# 列出模型
list_models() {
    check_container
    echo "=== 可用模型 ==="
    docker exec -it $CONTAINER_NAME ollama list
}

# 生成文字
generate_text() {
    FULL_MODEL=$1
    PROMPT=$2

    if [ -z "$FULL_MODEL" ] || [ -z "$PROMPT" ]; then
        echo "❌ 使用方法: $0 generate <full_model_name> \"<prompt>\""
        echo "❌ 例如: $0 generate llama3.3:latest \"Hello world\""
        exit 1
    fi

    check_container

    RESPONSE=$(curl -s -X POST http://localhost:11434/api/generate \
        -H "Content-Type: application/json" \
        -d "{\"model\":\"$FULL_MODEL\",\"prompt\":\"$PROMPT\",\"stream\":false}")
    # 嘗試解析 JSON completion
    if command -v jq &>/dev/null; then
        echo "=== 生成結果 ==="
        echo "$RESPONSE" | jq -r '.completion'
    else
        echo "=== 生成結果 (未使用 jq) ==="
        echo "$RESPONSE"
    fi
}

# 主程式
COMMAND=$1
shift || true

case "$COMMAND" in
    list)
        list_models
        ;;
    generate)
        generate_text "$@"
        ;;
    *)
        echo "使用方法:"
        echo "  $0 list                           # 列出所有模型"
        echo "  $0 generate <full_model> \"<prompt>\" # 生成文字 (完整模型名稱)"
        exit 1
        ;;
esac

