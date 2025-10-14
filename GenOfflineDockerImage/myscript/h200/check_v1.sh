#!/bin/bash

smi_timeout=120
smi_info_file="/tmp/gpu_info.csv"

nvidia_all_devices=$(lspci | grep -i "nvidia")
nvidia_devices=$(lspci | grep -i "nvidia" | grep -i "3d")
nvidia_gpu_count=$(lspci | grep -i "nvidia" | grep -i "3d" | wc -l)
nvidia_nvswitch_count=$(lspci | grep -i "nvidia" | grep -i "bridge" | wc -l)


#定义测试结果颜色，PASS为绿色，FAIL为红色
green_color='\e[38;2;0;255;0m'
red_color='\e[38;2;255;0;0m'
reset_color='\e[0m'

timeout $smi_timeout nvidia-smi --query-gpu=index,name,serial,pci.bus_id,temperature.gpu,power.draw,clocks_event_reasons.hw_slowdown,pcie.link.gen.current,\
pcie.link.width.current,pcie.link.width.max,ecc.mode.current,ecc.errors.corrected.aggregate.total,\
ecc.errors.uncorrected.aggregate.total,serial --format=csv | sed 's/, */,/g' > $smi_info_file &
nvidia_smi_pid=$!

#  Check if the GPU belongs to one of the specified series
function check_gpu_series(){

    #gpu_model=$(extract_columns_by_name "name" | head -n 1)
    gpu_model=$(nvidia-smi --query-gpu=gpu_name --format=csv,noheader | head -n 1)
    case $gpu_model in
        *A100*|*A800*|*H100*|*H800*|*H20*)
            #echo "Supported GPU detected: $gpu_model"
            return 0
            ;;
        *)
            echo -e " Error: Unsupported GPU model \033[1;31m $gpu_model \033[0m , scrpit exited!"
            exit 1
            ;;
    esac
    #echo $gpu_model
}


# Use lspci command to query all NVIDIA devices
# Only detect devices with 3D names in their names
function check_gpu_bus_revision() {
    check_flag=0
    # Iterate through all NVIDIA devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" | awk -F" " '{print $1}')
        device_info=$(lspci -s "$bus")

        # Check the Revision ID
        revision=$(echo "$device_info" | awk  '{print $NF}' | tr -d ' ' | tr -d ')')
        if [ "$revision" == "ff" ]; then
        #   echo -e "\033[1;31m GPU $bus has a Revision ID of ff, which indicates the device may be  offline.\033[0m";
            check_flag+=1
        fi
    done <<< "$nvidia_devices"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU PCI BUS Revision Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU PCI BUS Revision Check Result" "FAIL"
    fi
}

# Use lspci command to check the number of NVIDIA GPUs and NVSwitches
function check_gpu_nvswitch_count() {
    # Check if the number of NVIDIA GPUs is less than 8
    if [ $nvidia_gpu_count -lt 8 ] || [ $nvidia_nvswitch_count -lt 4 ]; then
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU and NVSwitches Counts Check Result" "FAIL"
    else
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU and NVSwitches Counts Check Result" "PASS"
    fi
}

# Use lspci command to query all NVIDIA devices
function check_gpu_link_status() {

    check_flag=0

    # Iterate through all NVIDIA devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" | awk -F" " '{print $1}')
        device_info=$(lspci -s "$bus" -vv)

        # Get Lnksta and Lnkcap status
        lnksta=$(echo "$device_info" | grep "LnkSta:" | awk  '{print $3}' | tr -d ',')
        lnkcap=$(echo "$device_info" | grep "LnkCap:" | awk -F":" '{print $2}' | awk  '{print $4}' | tr -d ',')

        # Print Lnksta and Lnkcap status
    #    echo "Device $bus:"
    #    echo "Lnksta: $lnksta"
    #    echo "Lnkcap: $lnkcap"

        # Check if Lnksta and Lnkcap are not equal
        if [ "$lnksta" != "$lnkcap" ]; then
        #   echo "\033[1;31m  Device $bus: Link status is abnormal \033[0m . Lnksta does not match Lnkcap."
            check_flag+=1
        fi
    done <<< "$nvidia_all_devices"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU Link Status Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU Link Status Check Result" "FAIL"
    fi
}

# Use lspci command to query all NVIDIA devices
function check_gpu_link_speed() {
    #nvidia_devices=$(lspci | grep -i "nvidia" | grep -i "3d" )
    check_flag=0
    # Iterate through all NVIDIA devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" | awk -F" " '{print $1}')
        device_info=$(lspci -s "$bus" -vv)

        # Get PCIe link speed
        link_speed=$(echo "$device_info" | grep "LnkSta:" | awk -F":" '{print $2}' | awk  '{print $2}' | tr -d ',' | tr '[A-Z]' '[a-z]')
        link_ctrl2=$(echo "$device_info" | grep "LnkCtl2:" | awk -F":" '{print $3}' | awk '{print $1}' | tr -d ',' | tr '[A-Z]' '[a-z]')

        # Check if PCIe link speed is lower than 4.0
        if [ "$link_speed" != "$link_ctrl2" ]; then
        #   echo -e "\033[1;31m Device $bus has abnormal.\033[0m PCIe link speed: $link_speed"
            check_flag+=1
        fi
    done <<< "$nvidia_devices"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU PCIe Link Speed Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU PCIe Link Speed Check Result" "FAIL"
    fi
}


# Use nvidia-smi command to query all NVIDIA GPU devices
function check_gpu_temperature() {
    check_flag=0
    nvidia_gpus_temp=$(extract_columns_by_name "index,temperature.gpu")
    # Iterate through all NVIDIA GPU devices
    while IFS=',' read -r gpu_index gpu_temp; do
        # Check if GPU temperature is higher than 85 degrees Celsius
        if [ "$gpu_temp" -gt 85 ]; then
        #   echo -e "GPU $gpu_index is running at high temperature: \033[1;31m $gpu_temp°C\033[0m"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_temp"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU temperature check result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU temperature check result" "FAIL"
    fi
}

# Use nvidia-smi command to query all NVIDIA GPU devices
function check_gpu_power() {
    #nvidia_gpus_power=$(nvidia-smi --query-gpu=index,power.draw --format=csv,noheader)
    check_flag=0

    nvidia_gpus_power=$(extract_columns_by_name "index,power.draw [W]")
    # Iterate through all NVIDIA GPU devices
    while IFS=',' read -r gpu_index gpu_power; do
        # Check if GPU power draw is "Unknown"
        if [ "$gpu_power" == "Unknown" ]; then
         #  echo -e "\033[1;31m GPU $gpu_index  power draw is abnormal\033[0m"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_power"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU Power Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU Power Check Result" "FAIL"
    fi
}

# Use nvidia-smi to query GPU devices
function check_gpu_hw_slowdown() {
    #nvidia_gpus_hw_slowdown_reasons=$(nvidia-smi --query-gpu=index,name,clocks_event_reasons.hw_slowdown --format=csv,noheader | sed 's/, */,/g')
    check_flag=0
    nvidia_gpus_hw_slowdown_reasons=$(extract_columns_by_name "index,name,clocks_event_reasons.hw_slowdown")

    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name gpu_hw_slowdown; do
        # Check if "HW Slowdown" is not active
        if [[ "$gpu_hw_slowdown" != "Not Active" ]]; then
        #   echo -e "\033[1;31m GPU $gpu_index ($gpu_name) has  'HW Slowdown' active.\033[0m"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_hw_slowdown_reasons"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU HW Slowdown Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU HW Slowdown Check Result" "FAIL"
    fi
}

# Use nvidia-smi to query GPU Link Gen
function check_gpu_pcie_link_gen() {
    #gpu_info=$(nvidia-smi --query-gpu=index,name,pcie.link.gen.current --format=csv,noheader | sed 's/, */,/g')
    check_flag=0
    nvidia_gpus_link_gen=$(extract_columns_by_name "index,name,pcie.link.gen.current")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name gpu_pcie_link_gen_current; do
    #echo $gpu_pcie_link_gen_current
        if [[ $gpu_pcie_link_gen_current -lt  5 ]]; then
        #   echo -e "\033[1;31m GPU $gpu_index ($gpu_name) PCIe Link Gen check  Fail.\033[0m"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_link_gen"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU PCIe Link Gen Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU PCIe Link Gen Check Result" "FAIL"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_pcie_link_width() {
    #num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    check_flag=0
    nvidia_gpus_link_width_info=$(extract_columns_by_name "index,pcie.link.width.current,pcie.link.width.max")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index link_width link_width_max; do
        #echo "GPU $gpu_index has PCIe link width: $link_width"
        #echo "GPU $gpu_index has PCIe link width max: $link_width_max"
        # Check if the link width is less than 16x
        if [ "$link_width" != "$link_width_max" ]; then
        #   echo -e "\033[1;31m GPU $gpu_index has abnormal PCIe link width:  $link_width\033[0m"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_link_width_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU PCIe Link Width Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU PCIe Link Width Check Result" "FAIL"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_nvlink_count() {
    #num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    check_flag=0
    nvidia_gpus_info=$(extract_columns_by_name "index,name")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name; do
        nvlink_count=$(nvidia-smi nvlink -s -i $gpu_index | grep "Link" | wc -l)
        # Check the GPU model and the NVLink count
        if [[ "$gpu_name" == *"A100"* ]] && [ "$nvlink_count" -lt 12 ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink count: $nvlink_count\033[0m"
            check_flag+=1
        elif [[ "$gpu_name" == *"A800"* ]] && [ "$nvlink_count" -lt 8 ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink count: $nvlink_count\033[0m"
            check_flag+=1
        elif [[ "$gpu_name" == *"H100"* ]] && [ "$nvlink_count" -lt 18 ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink count: $nvlink_count\033[0m"
            check_flag+=1
        elif [[ "$gpu_name" == *"H800"* ]] && [ "$nvlink_count" -lt 8 ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink count: $nvlink_count\033[0m"
            check_flag+=1
        elif [[ "$gpu_name" == *"H20"* ]] && [ "$nvlink_count" -lt 18 ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink count: $nvlink_count\033[0m"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU NVLink Counts Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU NVLink Counts Check Result" "FAIL"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_nvlink_bandwidth() {
    #num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    check_flag=0
    nvidia_gpus_info=$(extract_columns_by_name "index,name")

    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name; do
        # Get the NVLink bandwidth for the current GPU
        nvlink_bw=$(nvidia-smi nvlink -s -i $gpu_index | awk -F": " '{print $2}' | tr -d 'GB/s' | awk '{s+=$1} END {print s}')

        # Check the GPU model and the NVLink bandwidth
        if [[ "$gpu_name" == *"A100"* ]] && [ "$nvlink_bw" !=  "250" ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw\033[0m GB/s"
            check_flag+=1
        elif [[ "$gpu_name" == *"A800"* ]] && [ "$nvlink_bw" !=  "200" ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw\033[0m GB/s"
            check_flag+=1
        elif [[ "$gpu_name" == *"H100"* ]] && [ "$nvlink_bw" !=  "478.116" ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw\033[0m GB/s"
            check_flag+=1
        elif [[ "$gpu_name" == *"H800"* ]] && [ "$nvlink_bw" !=  "212.496" ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw\033[0m GB/s"
            check_flag+=1
        elif [[ "$gpu_name" == *"H20"* ]] && [ "$nvlink_bw" !=  "478.116" ]; then
        #   echo -e "\033[1;31m GPU $i ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw\033[0m GB/s"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU NVLink Bandwidth Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU NVLink Bandwidth Check Result" "FAIL"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_ecc_mode() {
    #num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    check_flag=0
    nvidia_gpus_info=$(extract_columns_by_name "index,ecc.mode.current")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index ecc_mode; do
        # Check if ECC mode is not enabled
        if [ "$ecc_mode" != "Enabled" ]; then
        #   echo -e "\033[1;31m GPU $i has abnormal ECC mode:  $ecc_mode\033[0m . Suggest enabling ECC mode"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU ECC Mode Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU ECC Mode Check Result" "FAIL"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_ecc_count() {
    # num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    check_flag=0
    nvidia_gpus_info=$(extract_columns_by_name "index,name,ecc.errors.corrected.aggregate.total,ecc.errors.uncorrected.aggregate.total")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name ecc_errors_corrected ecc_errors_uncorrected; do
        if [[ "$ecc_errors_corrected" -gt 0 ]] || [[ "$ecc_errors_uncorrected" -gt 0 ]]; then
        #   echo -e "\033[1;31m GPU $gpu_index has  ECC errors: $ecc_errors\033[0m"
            echo "Please further confirm the ECC count using the "nvidia-smi -q" command:
                If the SRAM UCE count is greater than 0, apply for repair;
                If the DRAM UCE count is greater than 10, apply for repair;
                If the DRAM CE count is greater than 100, apply for repair;"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU ECC Counts Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU ECC Counts Check Result" "FAIL"
    fi
}

# Use nvidia-smi to query the xid events
function check_gpu_xid_events() {
    if [ -f "/var/log/syslog" ]; then
        logfile="/var/log/syslog"
    else
        logfile="/var/log/messages"
    fi
    #nvlog=/root/testlog/nvidia-bug-report.log
    #xid_events=$(nvidia-smi -q | grep "Xid")
    #xid_events=$(grep "NVRM: Xid" $logfile | head -n 1  )
    #xid_events=$(grep "NVRM: Xid" $nvlog | head -n 1  )
    # Check if there are any xid events

    sn_info=$(extract_columns_by_name "serial,pci.bus_id" |tr -d ':')

    declare -A unique_xids
    while IFS= read -r line; do
        busid=$(echo "$line" | awk -F'[(|)]' '{print substr($2, 5)}'| tr -d ':')
        xid=$(echo "$line" | awk -F': ' '{print $4}' | cut -d ',' -f 1)
        unique_key="id_${busid}_${xid}"
        unique_xids[$unique_key]=""
    done < <(grep "NVRM: Xid" $logfile)

    #echo "${#unique_xids[@]}"
    if [ ${#unique_xids[@]} -gt 0 ]; then
        # Iterate through each unique xid event
            for key in "${!unique_xids[@]}"; do
            echo "Original Key: $key"  # 调试用
            key_without_prefix="${key#id_}"  # 移除前缀"id_"
            busid="${key_without_prefix%_*}"  # 从前到最后一个下划线前是busid
            xid="${key_without_prefix#*_}"  # 最后一个下划线后是xid
            # echo "Extracted BusID: $busid, Extracted XID: $xid"  # 调试用
            # echo "Complete key: $key"  # 显示整个键
            sn=$(echo $sn_info | grep "$busid" | awk '{print $1}')
            # Classify the xid event and provide the corresponding message
            case $xid in
                63)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : ECC page retirement or row remapping recording event detected. Please report this issue."
                    ;;
                64)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : ECC page retirement or row remapper recording failure detected. Please report this issue."
                    ;;
                74)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : NVLink Error detected. Please report this issue."
                    ;;
                48)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : Double Bit ECC Error detected. Please report this issue."
                    ;;
                79)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : GPU has fallen off the bus. Please report this issue."
                    ;;
                92)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : High single-bit ECC error rate detected. Please report this issue."
                    ;;
                94)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : Contained ECC error detected. Please report this issue."
                    ;;
                95)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : Uncontained ECC error detected. Please report this issue."
                    ;;
                *)
                    echo -e "\033[1;31m SN $sn Xid $xid\033[0m : Unknown xid event: $xid"
                    ;;
            esac
        done
    else
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU XID Events Check Result" "PASS"
    fi
}


function check_gpu_driver(){

    # Use nvidia-smi command to get the NVIDIA driver and CUDA version
    read nvidia_driver_version nvidia_cuda_version <<< $(nvidia-smi | awk '/Driver Version/ {print $6 " " $9}')

    # Print the driver version
    printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "The Current NVIDIA Driver Version Is:" "$nvidia_driver_version"

    # Print the CUDA version
    printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "The Current CUDA Version Is:" "$nvidia_cuda_version"
}

function extract_columns_by_name() {
    local columns="$1"  # 从函数的第一个参数接收列名

    # 使用awk命令处理CSV文件
    awk -v cols="$columns" '
    BEGIN {
        FS=OFS=",";  # 设置输入和输出的字段分隔符为逗号
        split(cols, colnames, ",");  # 将要提取的列名分割到数组colnames中
    }
    NR == 1 {
        for (i=1; i<=NF; i++) {
            colindex[$i] = i;  # 创建一个以列名为键，以列号为值的数组
        }
    }
    NR > 1 {
        for (c in colnames) {
            printf "%s%s", $(colindex[colnames[c]]), (c < length(colnames) ? OFS : ORS);  # 打印每个指定列的数据
        }
    }
    ' "$smi_info_file"
}

function main(){

    check_gpu_series

    check_gpu_bus_revision
    check_gpu_nvswitch_count
    check_gpu_link_status
    check_gpu_link_speed

    nvidia-smi -pm 1  2>&1 > /dev/null

    #wait for nvidia-smi to finish
    wait $nvidia_smi_pid
    nvidia_smi_exit_code=$?
    if [ $nvidia_smi_exit_code -ne 0 ]; then
        echo -e "\033[1;31m nvidia-smi failed with exit code  $nvidia_smi_exit_code\033[0m"
        exit $nvidia_smi_exit_code
    fi
    check_gpu_temperature
    check_gpu_power
    check_gpu_hw_slowdown
    check_gpu_pcie_link_gen
    check_gpu_pcie_link_width
    check_gpu_nvlink_count
    check_gpu_nvlink_bandwidth
    check_gpu_ecc_mode
    check_gpu_ecc_count
    check_gpu_xid_events
    check_gpu_driver
}

main

