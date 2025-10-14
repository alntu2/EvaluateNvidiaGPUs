#!/bin/bash
set -e

# =====================================================
# Ollama Docker Wrapper v3 (完整版本)
# 功能：
#  - 自動抓取最新模型完整名稱
#  - stream:false 避免 null
#  - 多模型 fallback
#  - Host 上像直接使用 ollama CLI
# =====================================================

CONTAINER_NAME="ollama"
OLLAMA_HOST_DIR="$HOME/.ollama"

# ======== 檢查 Docker 容器 ========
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

# ======== 取得最新可用模型 ========
get_latest_model() {
    check_container
    MODEL=$(docker exec -it $CONTAINER_NAME ollama list --json | jq -r '.[0].name')
    if [ -z "$MODEL" ] || [ "$MODEL" = "null" ]; then
        echo "❌ 沒有可用模型，請先拉模型"
        exit 1
    fi
    echo "$MODEL"
}

# ======== 列出所有模型 ========
list_models() {
    check_container
    echo "=== 可用模型 ==="
    docker exec -it $CONTAINER_NAME ollama list
}

# ======== 生成文字 ========
generate_text() {
    MODEL=$1
    PROMPT=$2

    if [ -z "$PROMPT" ]; then
        echo "❌ 使用方法: $0 generate [<model_name>] \"<prompt>\""
        echo "❌ 若不指定 <model_name>，會自動選用最新模型"
        exit 1
    fi

    # 若未指定模型，自動抓最新模型
    if [ -z "$MODEL" ]; then
        MODEL=$(get_latest_model)
        echo "ℹ️ 未指定模型，自動使用最新模型：$MODEL"
    fi

    check_container

    RESPONSE=$(curl -s -X POST http://localhost:11434/api/generate \
        -H "Content-Type: application/json" \
        -d "{\"model\":\"$MODEL\",\"prompt\":\"$PROMPT\",\"stream\":false}")

    # 嘗試解析 JSON completion
    if command -v jq &>/dev/null; then
        echo "=== 生成結果 ==="
        echo "$RESPONSE" | jq -r '.completion'
    else
        echo "=== 生成結果 (未使用 jq) ==="
        echo "$RESPONSE"
    fi
}

# ======== 主程式 ========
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
        echo "  $0 list                        # 列出所有模型"
        echo "  $0 generate [<model>] \"<prompt>\" # 生成文字 (不指定模型會自動使用最新)"
        exit 1
        ;;
esac

