#!/bin/bash

smi_timeout=120
Sramerrcheck_driverversion="535.161.07"
CX7_FIRMWARE="28.39.1002"
#创建临时目录
temp_dir=$(mktemp -d)
smi_q_file="${temp_dir}/smi_q_info.txt"
smi_info_file="${temp_dir}/gpu_info.csv"
all_error_log="${temp_dir}/check_allerror.log"
> $all_error_log

#Only support Ethernet
network_all_devices=$(lspci | grep "Ethernet")
nvidia_all_devices=$(lspci | grep -i "nvidia")
nvidia_devices=$(lspci | grep -i "nvidia" | grep -i "3d")
nvidia_gpu_count=$(lspci | grep -i "nvidia" | grep -i "3d" | wc -l)
nvswitch_devices=$(lspci | grep -i "nvidia" | grep -i "bridge")
nvidia_nvswitch_count=$(lspci | grep -i "nvidia" | grep -i "bridge" | wc -l)

projects_requiring_reset=()
gpu_ids=()
#定义测试结果颜色，PASS为绿色，FAIL为红色
green_color='\e[38;2;0;255;0m'
red_color='\e[38;2;255;0;0m'
reset_color='\e[0m'
timeout $smi_timeout nvidia-smi --query-gpu=index,name,serial,pci.bus_id,temperature.gpu,temperature.gpu.tlimit,power.draw,clocks_event_reasons.hw_slowdown,pcie.link.gen.current,\
pcie.link.width.current,pcie.link.width.max,ecc.mode.current,ecc.errors.corrected.aggregate.total,\
ecc.errors.uncorrected.aggregate.total,serial --format=csv  > $smi_info_file  2>&1 &
nvidia_smi_pid=$!

function output_error() {
    printf '%*s\n' 60 '' | tr ' ' -
    echo -e "\033[1;31mError Log:\033[0m"
    if [ ! -s "$all_error_log" ];then
        printf "${green_color}    Check that no fault occurs PASS ${reset_color}\n"
    else
        cat $all_error_log
    fi

    rm -rf "$temp_dir"
}

function extract_columns_by_name() {
    sed -i 's/, */,/g' $smi_info_file

    columns="$1"  # 从函数的第一个参数接收列名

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
        output = "";
        for (c in colnames) {
            output = output (output == "" ? "" : OFS) $(colindex[colnames[c]]);  # 打印每个指定列的数据
        }
        print output;
    }
    ' "$smi_info_file"
}

#  Check if the GPU belongs to one of the specified series
function check_gpu_series(){
    gpu_model=$(echo "$nvidia_devices" | awk '{print $(NF-2)}'|uniq)

    case $gpu_model in
        *20b2*|*20f3*|*2330*|*2324*|*2329*)
            #echo "Supported GPU detected: $gpu_model"
            return 0
            ;;
        *)
            printf " Error: Unsupported GPU model ${red_color} $gpu_model ${reset_color} , scrpit exited!\n
            GM301    10de:20b2
            GM302    10de:20f3
            GM402    10de:2330
            GM401    10de:2324
            H20      10de:2329\n"

            output_error

            exit 1
            ;;
    esac
}

# Only check CX7 Net firmware version
function check_net_firmware(){
    local check_flag=0
    # Use ibdev2netdev command to get the Network firmware version
    # Search for ibdev2netdev in common directories
    if command -v ibdev2netdev &> /dev/null; then
        net_firmware_version=$(ibdev2netdev -v | grep -oP 'ConnectX-7.*fw \K[\d.]+'|uniq)
        if [ -z "$net_firmware_version" ] && [[ "$net_firmware_version" != "$CX7_FIRMWARE" ]];then
            echo -e "    Network firmware version\033[1;31m ($net_firmware_version) is faulty or inconsistent. \033[0m" >> "${temp_dir}/net_firmware"
            check_flag+=1
        fi
    else
        echo -e "    \033[1;31mNot Found ibdev2netdev command ! \033[0m" >> "${temp_dir}/net_firmware"
        check_flag+=1
    fi

    # Print the firmware version
    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "CX7 the Current Net Firmware Version Is:" "$net_firmware_version"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "CX7 the Current Net Firmware Version Is:" "FAIL"
        echo -e "Net Link Status Check Result:\n$(cat ${temp_dir}/net_firmware)" >> "$all_error_log"
    fi
}

# Use lspci command to query all Network devices
function check_net_link_status() {
    local check_flag=0
    # Iterate through all Network devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" | awk '{print $1}')
        device_info=$(lspci -s "$bus" -vv)

        # Get Lnksta and Lnkcap status
        lnksta=$(echo "$device_info" | awk -F"," '/LnkSta:/{print $2}' | awk '{print $2}' | tr -d ',')
        lnkcap=$(echo "$device_info" | awk -F"," '/LnkCap:/{print $3}' | awk '{print $2}' | tr -d ',')

        # Check if Lnksta and Lnkcap are not equal
        if [ "$lnksta" != "$lnkcap" ]; then
            echo "\033[1;31m    Device $bus: Link status is abnormal \033[0m . Lnksta does not match Lnkcap." >> "${temp_dir}/net_lnksta"
            check_flag+=1
        fi
    done <<< "$network_all_devices"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "Net Link Status Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "Net Link Status Check Result" "FAIL"
        echo -e "Net Link Status Check Result:\n$(cat ${temp_dir}/net_lnksta)" >> "$all_error_log"
    fi
}

# Use lspci command to query all Network devices
function check_net_link_speed() {
    local check_flag=0
    # Iterate through all Network devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" |awk '{print $1}')
        bus_pci=$(echo "$device" | awk '{print $1}'|awk -F'.' '{print $NF}')
        device_info=$(lspci -s "$bus" -vv)

        # Get PCIe link speed
        link_sta=$(echo "$device_info" | awk -F"," '/LnkSta:/{print $1}' | awk '{print $3}' | tr -d ',' | tr '[A-Z]' '[a-z]')
        link_cap=$(echo "$device_info" | awk -F"," '/LnkCap:/{print $2}' | awk '{print $2}' | tr -d ',' | tr '[A-Z]' '[a-z]')

        # Check if PCIe link speed whether it meets expectations
        if [ "$bus_pci" -eq 0 ] && [ "$link_sta" != "$link_cap" ]; then
            echo -e "\033[1;31m    Device $bus has abnormal.\033[0m PCIe link speed: $link_sta " >> "${temp_dir}/net_linkspeed"
            check_flag+=1
        fi
    done <<< "$network_all_devices"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "Net PCIe Link Speed Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "Net PCIe Link Speed Check Result" "FAIL"
        echo -e "Net PCIe Link Speed Check Result:\n$(cat ${temp_dir}/net_linkspeed)" >> "$all_error_log"
    fi
}

# Use nvidia-smi to query the xid events
function check_net_log() {
    if [ -f "/var/log/syslog" ]; then
        logfile="/var/log/syslog"

    else
        logfile="/var/log/messages"
    fi

    strings "$logfile" | grep "mlx5_core" > "${temp_dir}/netlog"
    local check_flag=0
    # Iterate through all Network devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" | awk -F" " '{print $1}')
        mlx_error=$(cat "${temp_dir}/netlog" | grep "$bus" | grep -i error | tail -n1)
        mlx_down=$(cat "${temp_dir}/netlog" | grep "$bus" | grep "down" | tail -1)

        # Check if Network error & updown log
        if [ ! -z "$mlx_error" ] || [ ! -z "$mlx_down" ]; then
            echo -e "\033[1;31m    $mlx_error\n$mlx_down \033[0m"   >> "${temp_dir}/net_updown"
            check_flag+=1
        fi

    done <<< "$network_all_devices"


    if [ "$check_flag" == 0 ];then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "Net Log Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "Net Log Check Result" "FAIL"
        echo -e "Net Log Check Result:\n$(cat ${temp_dir}/net_updown)" >> "$all_error_log"
    fi
}

function check_gpu_driver(){
    # Use nvidia-smi command to get the NVIDIA driver and CUDA version
    #read nvidia_driver_version nvidia_cuda_version <<< $(nvidia-smi | awk '/Driver Version/ {print $6 " " $9}')

    # Search for nvcc in common directories
    if command -v nvcc &> /dev/null; then
        nvidia_cuda_version=$(nvcc --version | grep -oP 'release \K[\d.]+')
    else
        # Search for nvcc in common directories
        nvcc_path=$(sudo find /usr/local -name nvcc 2>/dev/null | head -n 1)

        if [ -z "$nvcc_path" ]; then
            echo -e "The Current CUDA Version Is: \033[1;31mNot Found nvcc command ! \033[0m" >> "$all_error_log"
            printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "The Current CUDA Version Is:" "FAIL"
        else
            # echo "nvcc found at: $nvcc_path"
            nvidia_cuda_version=$($nvcc_path --version | grep -oP 'release \K[\d.]+')
        fi
    fi
    # Print the CUDA version
    printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "The Current CUDA Version Is:" "$nvidia_cuda_version"


    # NVIDIA driver
    nvidia_driver_version1=$(timeout $smi_timeout nvidia-smi | awk '/Driver Version/ {print $6}')
    nvidia_driver_version2=$(modinfo nvidia | awk '/version:/{print $NF}' | head -1)

    # Print the driver version
    if [[ "$nvidia_driver_version1" == "$nvidia_driver_version2" ]];then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "The Current NVIDIA Driver Version Is:" "$nvidia_driver_version1"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "The Current NVIDIA Driver Version Is:" "FAIL"
        echo -e "The Current NVIDIA Driver Version Is:\n    \033[1;31mThe Nvidia driver and 'lsmod' load nvidia driver versions are inconsistent or Not Found Nvidia Driver ! \033[0m" >> "$all_error_log"
    fi
}

# Use lspci command to query all NVIDIA devices
# Only detect devices with 3D names in their names
function check_gpu_bus_revision() {
    local check_flag=0
    # Iterate through all NVIDIA devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" | awk -F" " '{print $1}')
        device_info=$(lspci -s "$bus")

        # Check the Revision ID
        revision=$(echo "$device_info" | awk  '{print $NF}' | tr -d ' ' | tr -d ')')
        if [ "$revision" != "a1" ]; then
            echo -e "\033[1;31m    GPU $bus has a Revision ID of ff, which indicates the device may be  offline. \033[0m" >> "${temp_dir}/lspci_ff"
            check_flag+=1
        fi
    done <<< "$nvidia_devices"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU PCI BUS Revision Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU PCI BUS Revision Check Result" "FAIL"
        echo -e "GPU PCI BUS Revision Check Result:\n$(cat ${temp_dir}/lspci_ff)" >> "$all_error_log"
    fi
}

# Use lspci command to check the number of NVIDIA GPUs and NVSwitches
function check_gpu_nvswitch_count() {
    local check_flag=0
    nvswitch_model=$(echo "$nvswitch_devices" | grep -E "1af1|22a3" |awk '{print $(NF-2)}'|sort -u)
    #A serial nvswitch numbers
    [ "$nvswitch_model" == "1af1" ] && nvswitch_nums=6
    #H serial nvswitch numbers
    [ "$nvswitch_model" == "22a3" ] && nvswitch_nums=4

    if [ $nvidia_gpu_count -eq 8 ] && [ $nvidia_nvswitch_count -eq $nvswitch_nums ]; then
        # Iterate through all NVSwitch devices
        while read -r device; do
            # Extract device information
            bus=$(echo "$device" | awk '{print $1}')
            device_info=$(lspci -vvs "$bus")

            # Get Lnksta and Lnkcap status
            lnksta=$(echo "$device_info" | awk -F"," '/LnkSta:/{print $2}' | awk '{print $2}' | tr -d ',')
            lnkcap=$(echo "$device_info" | awk -F"," '/LnkCap:/{print $3}' | awk '{print $2}' | tr -d ',')

            # Get PCIe link speed
            link_sta=$(echo "$device_info" | awk -F"," '/LnkSta:/{print $1}' | awk '{print $3}' | tr -d ',' | tr '[A-Z]' '[a-z]')
            link_cap=$(echo "$device_info" | awk -F"," '/LnkCap:/{print $2}' | awk '{print $2}' | tr -d ',' | tr '[A-Z]' '[a-z]')

            # Check if Lnksta and Lnkcap are not equal,Check if PCIe link speed is lower than 3.0x2
            if [[ "$lnksta" != "$lnkcap" ]] && [[ "$link_sta" != "$link_cap" ]]; then
                echo -e "\033[1;31m    Device $bus: Link status is abnormal, Lnkcap:"$lnkcap","$link_cap" . \033[0mLnksta does not match Lnkcap, Lnksta:"$lnksta","$link_sta"." >> "${temp_dir}/nvsw_lnksta"
                check_flag+=1
            fi
        done <<< "$nvidia_devices"
    else
        echo -e "GPU and NVSwitches Counts Check Result: \033[1;31mPlease check the number of Gpus and NVswitches,GPU Nums:$nvidia_gpu_count ,NVswitch Nums:$nvidia_nvswitch_count \033[0m" >> "${temp_dir}/nvsw_lnksta"
        check_flag+=1
    fi

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU NVSwitches Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU NVSwitches Check Result" "FAIL"
        echo -e "GPU Link Status Check Result:\n$(cat ${temp_dir}/nvsw_lnksta)" >> "$all_error_log"
    fi
}

# Use lspci command to query all NVIDIA devices
function check_gpu_link_status() {
    local check_flag=0
    # Iterate through all NVIDIA devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" | awk -F" " '{print $1}')
        device_info=$(lspci -s "$bus" -vv)

        # Get Lnksta and Lnkcap status
        lnksta=$(echo "$device_info" | awk -F"," '/LnkSta:/{print $2}' | awk '{print $2}' | tr -d ',')
        lnkcap=$(echo "$device_info" | awk -F"," '/LnkCap:/{print $3}' | awk '{print $2}' | tr -d ',')

        # Check if Lnksta and Lnkcap are not equal
        if [ "$lnksta" != "$lnkcap" ]; then
            echo -e "\033[1;31m    Device $bus: Link status is abnormal . \033[0mLnksta does not match Lnkcap." >> "${temp_dir}/gpu_lnksta"
            check_flag+=1
        fi
    done <<< "$nvidia_devices"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU Link Status Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU Link Status Check Result" "FAIL"
        echo -e "GPU Link Status Check Result:\n$(cat ${temp_dir}/gpu_lnksta)" >> "$all_error_log"
    fi
}

# Use lspci command to query all NVIDIA devices
function check_gpu_link_speed() {
    #nvidia_devices=$(lspci | grep -i "nvidia" | grep -i "3d" )
    local check_flag=0
    # Iterate through all NVIDIA devices
    while read -r device; do
        # Extract device information
        bus=$(echo "$device" | awk -F" " '{print $1}')
        device_info=$(lspci -s "$bus" -vv)

        # Get PCIe link speed
        link_sta=$(echo "$device_info" | awk -F"," '/LnkSta:/{print $1}' | awk '{print $3}' | tr -d ',' | tr '[A-Z]' '[a-z]')
        link_cap=$(echo "$device_info" | awk -F"," '/LnkCap:/{print $2}' | awk '{print $2}' | tr -d ',' | tr '[A-Z]' '[a-z]')

        # Check if PCIe link speed is lower than 4.0
        if [ "$link_sta" != "$link_cap" ]; then
            echo -e "\033[1;31m   Device $bus has abnormal. \033[0mPCIe link speed: $link_sta" >> "${temp_dir}/gpu_linkspeed"
            check_flag+=1
        fi
    done <<< "$nvidia_devices"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU PCIe Link Speed Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU PCIe Link Speed Check Result" "FAIL"
        echo -e "GPU PCIe Link Speed Check Result:\n$(cat ${temp_dir}/gpu_linkspeed)" >> "$all_error_log"
    fi
}

# Use nvidia-smi command to query all NVIDIA GPU devices
function check_gpu_temperature() {
    #nvidia_gpus_power=$(nvidia-smi --query-gpu=index,temperature.gpu,temperature.gpu.tlimit --format=csv,noheader)
    local check_flag=0
    nvidia_gpus_temp=$(extract_columns_by_name "index,temperature.gpu,temperature.gpu.tlimit")
    # Iterate through all NVIDIA GPU devices
    while IFS=',' read -r gpu_index gpu_temp gpu_temp_tlimit; do
        sum_gpu_temp=$(( "$gpu_temp" + "$gpu_temp_tlimit" ))
        # Check if GPU temperature is higher than 85 degrees Celsius
        if [ "$sum_gpu_temp" -lt 85 ]; then
            echo -e "    \033[1;31mGPU$gpu_index is running at  low temperature:  $sum_gpu_temp°C\033[0m" >> "${temp_dir}/gpu_temperature"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_temp"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU temperature check result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU temperature check result" "FAIL"
        echo -e "GPU temperature check result:\n$(cat ${temp_dir}/gpu_temperature)" >> "$all_error_log"
    fi
}

# Use nvidia-smi command to query all NVIDIA GPU devices
function check_gpu_power() {
    #nvidia_gpus_power=$(nvidia-smi --query-gpu=index,power.draw --format=csv,noheader)
    local check_flag=0
    nvidia_gpus_power=$(extract_columns_by_name "index,power.draw [W]")
    # Iterate through all NVIDIA GPU devices
    while IFS=',' read -r gpu_index gpu_power; do
        # Check if GPU power draw is "Unknown"
        if [ "$gpu_power" == "Unknown" ]; then
            echo -e "    \033[1;31mGPU$gpu_index  power draw is abnormal\033[0m" >> "${temp_dir}/gpu_powerstate"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_power"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU Power Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU Power Check Result" "FAIL"
        echo -e "GPU Power Check Result:\n$(cat ${temp_dir}/gpu_powerstate)"  >> "$all_error_log"
    fi
}

# Use nvidia-smi to query GPU devices
function check_gpu_hw_slowdown() {
    #nvidia_gpus_hw_slowdown_reasons=$(nvidia-smi --query-gpu=index,name,clocks_event_reasons.hw_slowdown --format=csv,noheader | sed 's/, */,/g')
    local check_flag=0
    nvidia_gpus_hw_slowdown_reasons=$(extract_columns_by_name "index,name,clocks_event_reasons.hw_slowdown")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name gpu_hw_slowdown; do
        # Check if "HW Slowdown" is not active
        if [[ "$gpu_hw_slowdown" != "Not Active" ]]; then
            echo -e "   \033[1;31mGPU$gpu_index ($gpu_name) has 'HW Slowdown' active. \033[0m" >> "${temp_dir}/gpu_hwslowdown"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_hw_slowdown_reasons"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU HW Slowdown Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU HW Slowdown Check Result" "FAIL"
        echo -e "GPU HW Slowdown Check Result:\n$(cat ${temp_dir}/gpu_hwslowdown)" >> "$all_error_log"
    fi
}

# Use nvidia-smi to query GPU Link Gen
function check_gpu_pcie_link_gen() {
    #gpu_info=$(nvidia-smi --query-gpu=index,name,pcie.link.gen.current --format=csv,noheader | sed 's/, */,/g')
    local check_flag=0
    nvidia_gpus_link_gen=$(extract_columns_by_name "index,name,pcie.link.gen.current")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name gpu_pcie_link_gen_current; do
    #echo $gpu_pcie_link_gen_current
        if [[ $gpu_pcie_link_gen_current -lt  5 ]]; then
            echo -e "   \033[1;31mGPU$gpu_index ($gpu_name) PCIe Link Gen check Fail. \033[0m" >> "${temp_dir}/gpu_linkgen"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_link_gen"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU PCIe Link Gen Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU PCIe Link Gen Check Result" "FAIL"
        echo -e "GPU PCIe Link Gen Check Result:\n$(cat ${temp_dir}/gpu_linkgen)" >> "$all_error_log"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_pcie_link_width() {
    #num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    local check_flag=0
    nvidia_gpus_link_width_info=$(extract_columns_by_name "index,pcie.link.width.current,pcie.link.width.max")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index link_width link_width_max; do
        #echo "GPU $gpu_index has PCIe link width: $link_width"
        #echo "GPU $gpu_index has PCIe link width max: $link_width_max"
        # Check if the link width is less than 16x
        if [ "$link_width" != "$link_width_max" ]; then
            echo -e "    \033[1;31mGPU$gpu_index has abnormal PCIe link width:  $link_width \033[0m" >> "${temp_dir}/gpu_linkwidth"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_link_width_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU PCIe Link Width Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU PCIe Link Width Check Result" "FAIL"
        echo -e "GPU PCIe Link Width Check Result:\n$(cat ${temp_dir}/gpu_linkwidth)" >> "$all_error_log"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_nvlink_count() {
    #num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    local check_flag=0
    nvidia_gpus_info=$(extract_columns_by_name "index,name")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name; do
        nvlink_count=$(nvidia-smi nvlink -s -i $gpu_index | grep "Link" | wc -l)
        # Check the GPU model and the NVLink count
        if [[ "$gpu_name" == *"A100"* ]] && [ "$nvlink_count" -lt 12 ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink count: $nvlink_count \033[0m" >> "${temp_dir}/gpu_nvlink"
            check_flag+=1
        elif [[ "$gpu_name" == *"A800"* ]] && [ "$nvlink_count" -lt 8 ]; then
            echo -e "    \033[1;31mGPU$gpu_index($gpu_name) has abnormal NVLink count: $nvlink_count \033[0m" >> "${temp_dir}/gpu_nvlink"
            check_flag+=1
        elif [[ "$gpu_name" == *"H100"* ]] && [ "$nvlink_count" -lt 18 ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink count: $nvlink_count \033[0m" >> "${temp_dir}/gpu_nvlink"
            check_flag+=1
        elif [[ "$gpu_name" == *"H800"* ]] && [ "$nvlink_count" -lt 8 ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink count: $nvlink_count \033[0m" >> "${temp_dir}/gpu_nvlink"
            check_flag+=1
        elif [[ "$gpu_name" == *"H20"* ]] && [ "$nvlink_count" -lt 18 ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink count: $nvlink_count \033[0m" >> "${temp_dir}/gpu_nvlink"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU NVLink Counts Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU NVLink Counts Check Result" "FAIL"
        echo -e "GPU NVLink Counts Check Result:\n$(cat ${temp_dir}/gpu_nvlink)" >> "$all_error_log"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_nvlink_bandwidth() {
    #num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    local check_flag=0
    nvidia_gpus_info=$(extract_columns_by_name "index,name")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index gpu_name; do
        # Get the NVLink bandwidth for the current GPU
        nvlink_bw=$(nvidia-smi nvlink -s -i $gpu_index | awk -F": " '{print $2}' | tr -d 'GB/s' | awk '{s+=$1} END {print s}')
        # Check the GPU model and the NVLink bandwidth
        if [[ "$gpu_name" == *"A100"* ]] && [ "$nvlink_bw" !=  "250" ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw \033[0m GB/s" >> "${temp_dir}/gpu_nvlinkwidth"
            check_flag+=1
        elif [[ "$gpu_name" == *"A800"* ]] && [ "$nvlink_bw" !=  "200" ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw \033[0m GB/s" >> "${temp_dir}/gpu_nvlinkwidth"
            check_flag+=1
        elif [[ "$gpu_name" == *"H100"* ]] && [ "$nvlink_bw" !=  "478.116" ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw \033[0m GB/s" >> "${temp_dir}/gpu_nvlinkwidth"
            check_flag+=1
        elif [[ "$gpu_name" == *"H800"* ]] && [ "$nvlink_bw" !=  "212.496" ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw \033[0m GB/s" >> "${temp_dir}/gpu_nvlinkwidth"
            check_flag+=1
        elif [[ "$gpu_name" == *"H20"* ]] && [ "$nvlink_bw" !=  "478.116" ]; then
            echo -e "    \033[1;31mGPU$gpu_index ($gpu_name) has abnormal NVLink bandwidth: $nvlink_bw \033[0m GB/s" >> "${temp_dir}/gpu_nvlinkwidth"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU NVLink Bandwidth Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU NVLink Bandwidth Check Result" "FAIL"
        echo -e "GPU NVLink Bandwidth Check Result:\n$(cat ${temp_dir}/gpu_nvlinkwidth)" >> "$all_error_log"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_ecc_mode() {
    #num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    local check_flag=0
    nvidia_gpus_info=$(extract_columns_by_name "index,ecc.mode.current")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index ecc_mode; do
        # Check if ECC mode is not enabled
        if [ "$ecc_mode" != "Enabled" ]; then
            echo -e "    \033[1;31mGPU$gpu_index has abnormal ECC mode:  $ecc_mode \033[0m . Suggest enabling ECC mode"  >> "${temp_dir}/gpu_eccmode"
            check_flag+=1
        fi
    done <<< "$nvidia_gpus_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU ECC Mode Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU ECC Mode Check Result" "FAIL"
        echo -e "GPU ECC Mode Check Result:\n$(cat ${temp_dir}/gpu_eccmode)" >> "$all_error_log"
    fi
}

# Use nvidia-smi to query the number of GPU devices
function check_gpu_ecc_count() {
    # num_gpus=$(nvidia-smi --query-gpu=index --format=csv,noheader|wc -l)
    local check_flag=0
    local reset_flag=0
    nvidia_gpus_info=$(extract_columns_by_name "index,ecc.errors.corrected.aggregate.total,ecc.errors.uncorrected.aggregate.total,pci.bus_id")
    # Iterate through each GPU device
    while IFS=',' read -r gpu_index  ecc_errors_corrected ecc_errors_uncorrected gpu_busid; do
        if [[ "$ecc_errors_corrected" -gt 0 ]] || [[ "$ecc_errors_uncorrected" -gt 0 ]]; then
            if [[ "$(printf '%s\n' "$nvidia_driver_version" "$Sramerrcheck_driverversion" | sort -V | head -n1)" == $Sramerrcheck_driverversion ]]; then
                sram_threshold_exceeded=$(nvidia-smi -q -i $gpu_index | grep "SRAM Threshold Exceeded" | awk '{print $NF}')
                if [[ "$sram_threshold_exceeded" == "Yes" ]]; then
                    printf "${red_color}    GPU$gpu_index has SRAM Threshold Exceeded: YES. Please report this issue.${reset_color}" >> "${temp_dir}/gpu_ecccounts"
                    check_flag+=1
                elif [[ "$sram_threshold_exceeded" == "No" ]]; then
                    printf "${green_color}    GPU$gpu_index ${reset_color}has ECC errors but SRAM Threshold Exceeded: No. Please reset this GPU or reboot system!" >> "${temp_dir}/gpu_ecccounts"
                    reset_flag+=1
                    if [[ ! " ${gpu_ids[@]} " =~ " ${gpu_busid} " ]]; then
                        gpu_ids+=("$gpu_busid")
                    fi
                else
                    printf "${green_color}    GPU$gpu_index has ECC errors: $ecc_errors_corrected corrected, $ecc_errors_uncorrected uncorrected. Please report this issue.${reset_color}\n" >> "${temp_dir}/gpu_ecccounts"
                fi
            else
            #   echo -e "\033[1;31m GPU $gpu_index has  ECC errors: $ecc_errors\033[0m"
                echo -e "${green_color}    Please further confirm the ECC count using the "nvidia-smi -q -i $gpu_index" command:${reset_color}
                    If the SRAM UCE count is greater than 0, apply for repair;
                    If the DRAM UCE count is greater than 10, apply for repair;
                    If the DRAM CE count is greater than 100, apply for repair;" >> "${temp_dir}/gpu_ecccounts"
                check_flag+=1
            fi
        fi
    done <<< "$nvidia_gpus_info"

    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU ECC Counts Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU ECC Counts Check Result" "FAIL"
        echo -e "GPU ECC Counts Check Result:\n$(cat ${temp_dir}/gpu_ecccounts)" >> "$all_error_log"
    fi

    if [ "$reset_flag" != 0 ]; then
        projects_requiring_reset+=("GPU_ECC_Counts_Check")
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
    done <<< "$(grep "NVRM: Xid" $logfile)"

    #echo "${#unique_xids[@]}"
    if [ ${#unique_xids[@]} -gt 0 ]; then
        # Iterate through each unique xid event
        for key in "${!unique_xids[@]}"; do
            #echo "busid-xid: $key"  # 调试用
            key_without_prefix="${key#id_}"  # 移除前缀"id_"
            busid="${key_without_prefix%_*}"  # 从前到最后一个下划线前是busid
            xid="${key_without_prefix#*_}"  # 最后一个下划线后是xid
            # echo "Extracted BusID: $busid, Extracted XID: $xid"  # 调试用
            # echo "Complete key: $key"  # 显示整个键
            sn=$(echo $sn_info | grep "$busid" | awk '{print $1}')
            # Classify the xid event and provide the corresponding message
            if [ ! -z "$xid" ];then
                case $xid in
                    63)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : ECC page retirement or row remapping recording event detected. Please report this issue." >> "${temp_dir}/gpu_xid"
                        ;;
                    64)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : ECC page retirement or row remapper recording failure detected. Please report this issue." >> "${temp_dir}/gpu_xid"
                        ;;
                    74)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : NVLink Error detected. Please report this issue." >> "${temp_dir}/gpu_xid"
                        ;;
                    48)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : Double Bit ECC Error detected. Please report this issue." >> "${temp_dir}/gpu_xid"
                        ;;
                    79)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : GPU has fallen off the bus. Please report this issue." >> "${temp_dir}/gpu_xid"
                        ;;
                    92)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : High single-bit ECC error rate detected. Please report this issue." >> "${temp_dir}/gpu_xid"
                        ;;
                    94)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : Contained ECC error detected. Please report this issue." >> "${temp_dir}/gpu_xid"
                        ;;
                    95)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : Uncontained ECC error detected. Please report this issue." >> "${temp_dir}/gpu_xid"
                        ;;
                    *)
                        echo -e "    \033[1;31m SN $sn Xid $xid\033[0m : Unknown xid event: $xid" >> "${temp_dir}/gpu_xid"
                        ;;
                esac
                printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU XID Events Check Result" "FAIL"
                echo -e "GPU XID Events Check Result:\n$(cat ${temp_dir}/gpu_xid)" >> "$all_error_log"
            else
                printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU XID Events Check Result" "PASS"
            fi
        done
    else
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU XID Events Check Result" "PASS"
    fi
}

# Check nvidia-fabricmanager status
function check_nvfabricmanager_status(){
    local check_flag=0
    if systemctl list-unit-files | grep -q "nvidia-fabricmanager.service"; then
        systemctl is-active --quiet nvidia-fabricmanager.service
        if [[ $? -eq 0 ]]; then
            fm_version=$(nv-fabricmanager --version 2>/dev/null | grep -oP '\d+\.\d+\.\d+')
            if [[ -z $fm_version ]]; then
                echo "    \033[1;31mFailed to get nvidia-fabricmanager version. \033[0m"  >> "${temp_dir}/gpu_nvfab"
                check_flag+=1
            else
                if [[ $fm_version != $nvidia_driver_version1 ]]; then
                    echo "    \033[1;31mVersions do not match: nvidia-fabricmanager ($fm_version) vs Nvidia-GPU driver ($nvidia_driver_version1) \033[0m" >> "${temp_dir}/gpu_nvfab"
                    check_flag+=1
                fi
            fi
        else
            check_flag+=1
            echo "   \033[1;31mnvidia-fabricmanager.service is not running. \033[0m" >> "${temp_dir}/gpu_nvfab"
        fi
    else
        echo "    \033[1;31nvidia-fabricmanager.service does not exist. \033[0m" >> "${temp_dir}/gpu_nvfab"
        check_flag+=1
    fi
    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "nvidia-fabricmanager Counts Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "nvidia-fabricmanager Counts Check Result" "FAIL"
        echo -e "nvidia-fabricmanager Counts Check Result:\n$(cat ${temp_dir}/gpu_nvfab)" >> "$all_error_log"
    fi
}

# Check nvidia-smi -q if gpu needs reset
function checksmi_gpu_reset() {
    local check_flag=0
    timeout $smi_timeout nvidia-smi -q > $smi_q_file 2>&1 &
    nvidia_smi_q_pid=$!
    wait $nvidia_smi_q_pid
    # nvidia_smi_output=$(cat smi-qinfo.txt)
    nvidia_smi_output=$(cat $smi_q_file)

    # Extract GPU index and check for reset requirement
    while IFS= read -r line; do
        if [[ "$line" == GPU* ]]; then
            gpu_busid=$(echo "$line" | awk -F ' ' '{print $2}')
        elif [[ "$line" == *"GPU requires reset"* ]]; then
            gpu_reset_required=true
            if [[ ! " ${gpu_ids[@]} " =~ " ${gpu_busid} " ]]; then
                gpu_ids+=("$gpu_busid")
            fi
            check_flag+=1
        fi
    done <<< "$nvidia_smi_output"
    if [ "$check_flag" == 0 ]; then
        printf "%-50s | ${green_color} %-4s ${reset_color} |\n" "GPU reset Check Result" "PASS"
    else
        printf "%-50s | ${red_color} %-4s ${reset_color} |\n" "GPU reset Check Result" "FAIL"
        projects_requiring_reset+=("GPU_reset_Check ")
    fi
}

# Check if gpu needs reset
function gpu_reset() {
    if [[ ${#projects_requiring_reset[@]} -gt 0 ]]; then
        printf "${green_color}The following projects require GPU reset:${reset_color}\n"
        for project in "${projects_requiring_reset[@]}"; do
            echo -e "- ${red_color} $project ${reset_color}"
        done

        for gpu_busid in "${gpu_ids[@]}"; do
            gpu_index=$(grep $gpu_busid /tmp/gpu_info.csv | awk -F ',' '{print $1}')
            printf "GPU $gpu_index requires reset. Please run ${red_color} nvidia-smi --gpu-reset -i $gpu_index ${reset_color} \n"
        done

        get_gpu_pids
    fi
}

function get_gpu_pids() {
    pids=$(fuser /dev/nvidia* 2>/dev/null | tr -s ' ' '\n' | sort -u)
    printf "${red_color}GPU-related processes:${reset_color} \n"
    echo "PID    Process Name"
    services_to_stop=()
    for pid in $pids; do
        if [[ -d /proc/$pid ]]; then
            pname=$(ps -p $pid -o comm= | tr -d '[:space:]')
            echo "$pid    $pname"
            if [[ "$pname" == "elfin-epc" || "$pname" == "nvidia-persiste" || "$pname" == "nv-fabricmanage" ]]; then
                case "$pname" in
                    "elfin-epc")
                        service_name="elfin-epc.service"
                        ;;
                    "nvidia-persiste")
                        service_name="nvidia-persistenced.service"
                        ;;
                    "nv-fabricmanage")
                        service_name="nvidia-fabricmanager.service"
                        ;;
                esac
                if [[ ! " ${services_to_stop[@]} " =~ " ${service_name} " ]]; then
                    services_to_stop+=("$service_name")
                fi
            else
                echo "Please manually stop the process $pname (PID $pid)."
            fi
        fi
    done
    if [[ ${#services_to_stop[@]} -gt 0 ]]; then
        printf "${red_color}Please stop the following services before resetting the GPUs:${reset_color} \n"
        for service in "${services_to_stop[@]}"; do
            echo "systemctl stop $service"
        done
        echo "Please stop all processes using the GPUs before resetting them. And use the fuser command to check if any process is still using the GPUs."
        printf "${green_color}fuser /dev/nvidia* ${reset_color} \n"
    fi
}

function main(){
    check_gpu_series
    check_net_firmware
    check_net_link_status
    check_net_link_speed
    check_net_log
    check_gpu_driver
    check_gpu_bus_revision
    check_gpu_nvswitch_count
    check_gpu_link_status
    check_gpu_link_speed
    #wait for nvidia-smi to finish
    wait $nvidia_smi_pid
    nvidia_smi_exit_code=$?
    if [ $nvidia_smi_exit_code -ne 0 ]; then
        echo -e "    \033[1;31m nvidia-smi failed with exit code  $nvidia_smi_exit_code, $(cat $smi_info_file)\033[0m" >> "$all_error_log"
        output_error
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
    check_nvfabricmanager_status
    checksmi_gpu_reset
    gpu_reset
    output_error

}
main

