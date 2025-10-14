



#!/bin/bash

# === NCCL 測試工具目錄 ===
NCCL_TESTS_DIR="$HOME/nccl-tests/build"

# === 測試清單（你可以自行加減） ===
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

TESTS_old=(
    "all_reduce_perf"
    "reduce_perf"
    "broadcast_perf"
    "all_gather_perf"
    "reduce_scatter_perf"
	#
	"alltoall_perf"
	"gather_perf"
	"hypercube_perf"
	"scatter_perf"
	"sendrecv_perf"
)

# === 測試參數 ===
GPUS=8
MIN_BYTES=4M        #1048576		# 1MB
MAX_BYTES=64G       #68719476736  #  137438953472  # 512M*256=128G
STEP_FACTOR=2
ITERS=100
DURATION_HOURS=12  # ⏱ 可調整運行時間

# === 輸出 log 目錄 ===
LOG_DIR="$HOME/nccl_test_logs"
mkdir -p "$LOG_DIR"

echo "[*] NCCL Stress Test 開始，將持續運行 $DURATION_HOURS 小時"
START_TIME=$(date +%s)
END_TIME=$((START_TIME + DURATION_HOURS * 3600))

# === 主迴圈：持續跑直到到達時間 ===
while [ "$(date +%s)" -lt "$END_TIME" ]; do
    for test in "${TESTS[@]}"; do
        TEST_PATH="$NCCL_TESTS_DIR/$test"
        if [ ! -x "$TEST_PATH" ]; then
            echo "[!] 測試工具未找到：$TEST_PATH"
            continue
        fi

        TIMESTAMP=$(date +%Y%m%d_%H%M%S)
        LOGFILE="$LOG_DIR/${test}_$TIMESTAMP.log"

        echo "[+] 開始測試 $test @ $TIMESTAMP"
        "$TEST_PATH" -b $MIN_BYTES -e $MAX_BYTES -f $STEP_FACTOR -g $GPUS -n $ITERS > "$LOGFILE" 2>&1

        echo "[✓] 測試完成 $test，結果記錄於 $LOGFILE"
    done
done

echo "[✔] NCCL Stress Test 已結束（$(date)）"







