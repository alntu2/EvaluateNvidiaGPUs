#!/bin/bash

# === 設定參數 ===
API_URL="http://${SERVER_IP:-localhost}:11434/api/generate"
MODEL="llama3.3:latest"
PROMPT="introduce China history in 1000 words"
STREAM=false

# === 發送請求並取得回傳資料 ===
echo "Sending request to LLM..."

RESPONSE=$(curl -s -X POST "$API_URL" \
  -H "Content-Type: application/json" \
  -d "{\"model\":\"$MODEL\",\"prompt\":\"$PROMPT\",\"stream\":$STREAM}")

# === 解析資料 ===
total_duration=$(echo "$RESPONSE" | jq '.total_duration')
load_duration=$(echo "$RESPONSE" | jq '.load_duration')
prompt_eval_duration=$(echo "$RESPONSE" | jq '.prompt_eval_duration')
eval_duration=$(echo "$RESPONSE" | jq '.eval_duration')
prompt_eval_count=$(echo "$RESPONSE" | jq '.prompt_eval_count')
eval_count=$(echo "$RESPONSE" | jq '.eval_count')

# === 計算轉換為秒和吞吐量 ===
ns_to_sec() {
  echo "scale=3; $1 / 1000000000" | bc
}
ns_to_ms() {
  echo "scale=2; $1 / 1000000" | bc
}

total_s=$(ns_to_sec $total_duration)
load_ms=$(ns_to_ms $load_duration)
prompt_eval_ms=$(ns_to_ms $prompt_eval_duration)
eval_s=$(ns_to_sec $eval_duration)

# === Token throughput ===
if [ "$eval_duration" -gt 0 ] && [ "$eval_count" -gt 0 ]; then
  token_per_sec=$(echo "scale=2; $eval_count / $eval_s" | bc)
else
  token_per_sec="N/A"
fi

# === 輸出報告 ===
echo "========== LLM Latency Report =========="
echo "Model:            $MODEL"
echo "Prompt:           \"$PROMPT\""
echo "----------------------------------------"
echo "Total Latency:    ${total_s} sec"
echo "Load Duration:    ${load_ms} ms"
echo "Prompt Eval:      ${prompt_eval_ms} ms"
echo "Generation Time:  ${eval_s} sec"
echo "----------------------------------------"
echo "Input Tokens:     $prompt_eval_count"
echo "Output Tokens:    $eval_count"
echo "Token Throughput: ${token_per_sec} tokens/sec"
echo "========================================"

