#!/usr/bin/env bash
#==============================================================================
# run_sim.sh —— 5G 前传 CPRI<->eCPRI 网关一键仿真脚本
#------------------------------------------------------------------------------
# 用法：
#   ./sim/run_sim.sh          # 编译 + 仿真 + 出波形
#   ./sim/run_sim.sh --wave   # 仿真完后用 GTKWave 打开波形
#
# 依赖：Icarus Verilog (iverilog/vvp)。若没装，本脚本会尝试引导安装。
#==============================================================================
set -e

# 切到项目根目录（脚本所在目录的上一级）
cd "$(dirname "$0")/.."
PROJ_ROOT="$PWD"

echo "=================================================="
echo " 5G Fronthaul CPRI<->eCPRI Gateway Simulation"
echo "=================================================="
echo " Project root: $PROJ_ROOT"
echo ""

# ---------- 1. 检查 iverilog ----------
if ! command -v iverilog >/dev/null 2>&1; then
    echo "[ERROR] 未找到 iverilog。需要先安装 Icarus Verilog。"
    echo ""
    echo "  macOS (Apple Silicon) 安装方法（需要输入开机密码）:"
    echo "    /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
    echo "    brew install icarus-verilog gtkwave"
    echo ""
    echo "  安装完成后重新运行本脚本。"
    exit 1
fi

IVERILOG_VER=$(iverilog -V 2>/dev/null | head -1)
echo "[OK] 检测到 $IVERILOG_VER"

# ---------- 2. 编译 ----------
echo ""
echo "[1/3] 编译 RTL + TB ..."
mkdir -p "$PROJ_ROOT/sim/work"
iverilog -g2012 \
    -o "$PROJ_ROOT/sim/work/gateway_sim" \
    -I "$PROJ_ROOT/rtl" \
    "$PROJ_ROOT/rtl/cdc_fifo_async.v" \
    "$PROJ_ROOT/rtl/cpri_rx.v" \
    "$PROJ_ROOT/rtl/cpri_tx.v" \
    "$PROJ_ROOT/rtl/ecpri_tx.v" \
    "$PROJ_ROOT/rtl/ecpri_rx.v" \
    "$PROJ_ROOT/rtl/gateway_top.v" \
    "$PROJ_ROOT/tb/ecpri_bfm.v" \
    "$PROJ_ROOT/tb/tb_gateway.v"
echo "[OK] 编译完成 -> sim/work/gateway_sim"

# ---------- 3. 仿真 ----------
echo ""
echo "[2/3] 运行仿真 ..."
cd "$PROJ_ROOT/sim/work"
vvp gateway_sim

# ---------- 4. 波形 ----------
echo ""
echo "[3/3] 波形文件: sim/work/waveform.fst (用 GTKWave 打开)"
if [[ "$1" == "--wave" ]]; then
    if command -v gtkwave >/dev/null 2>&1; then
        gtkwave waveform.fst &
    else
        echo "[提示] 未安装 gtkwave，可运行: brew install gtkwave"
    fi
fi

echo ""
echo "完成。"
