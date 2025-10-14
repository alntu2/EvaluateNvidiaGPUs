








#!/bin/bash

# === NCCL 測試 binary 路徑 ===
NCCL_TESTS_DIR="$HOME/nccl-tests/build"

# === GPU 數量（請依你的系統調整）===
GPUS=8

# === 欲測試的項目（新增完整清單）===
TESTS=(
    "all_reduce_perf"
    "reduce_perf"
    "broadcast_perf"
    "all_gather_perf"
    "reduce_scatter_perf"
    "alltoall_perf"
    "gather_perf"
    "scatter_perf"
    "sendrecv_perf"
    "hypercube_perf"
)

# === 測試參數（建議讓 GPU 滿載）===
MIN_BYTES="1MB"       # 1MB
MAX_BYTES="512MB"     # 512MB
STEP_FACTOR=2
ITERS=1               # 每個 test iteration 次數，可調整
DURATION_HOURS=0.01       # 總測試時間

# === Log 儲存目錄 ===
LOG_DIR="$HOME/nccl_test_logs"
mkdir -p "$LOG_DIR"

echo "[*] NCCL GPU Stress Test 開始，目標持續 $DURATION_HOURS 小時"
START_TIME=$(date +%s)
END_TIME=$(echo "$START_TIME + $DURATION_HOURS * 3600" | bc -l | cut -d. -f1)

# === 主測試迴圈 ===
while [ "$(date +%s)" -lt "$END_TIME" ]; do
    for test in "${TESTS[@]}"; do
        TEST_PATH="$NCCL_TESTS_DIR/$test"
        if [ ! -x "$TEST_PATH" ]; then
            echo "[!] 測試 binary 不存在：$TEST_PATH"
            continue
        fi

        TIMESTAMP=$(date +%Y%m%d_%H%M%S)
        LOGFILE="$LOG_DIR/${test}_$TIMESTAMP.log"

        echo "[+] 執行測試：$test @ $TIMESTAMP"
        "$TEST_PATH" -b $MIN_BYTES -e $MAX_BYTES -f $STEP_FACTOR -g $GPUS -n $ITERS > "$LOGFILE" 2>&1

        echo "[✓] 測試完成：$test，log 已儲存：$LOGFILE"
    done
done

echo "[✔] 全部測試完成！總測試時間已達 $DURATION_HOURS 小時"




