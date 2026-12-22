#!/bin/bash -e

#   cd rtl/rt_core
#   sim/run.sh tb_fp
#   sim/run.sh tb_ray_gen

TB=${1:?usage: sim/run.sh <testbench>, e.g. tb_fp or tb_ray_gen}

CORE=$(cd "$(dirname "$0")/.." && pwd)      
REPO=$(cd "$CORE/../.." && pwd)     
OUT=$CORE/sim/out
IP_SIM=$OUT/ip_sim

mkdir -p "$OUT"

if [ ! -f "$IP_SIM/mentor/msim_setup.tcl" ]; then
    (cd "$REPO" && ip-setup-simulation --quartus-project=de25_standard.qpf --output-directory="$IP_SIM")
fi

python3 "$CORE/sw/tools/gen_vectors.py" --out "$OUT/vectors"

cd "$OUT"
vsim -c -do "set TB $TB; set CORE $CORE; set IP_SIM $IP_SIM; do $CORE/sim/run.do" | tee "$TB.log"

grep -q "PASS $TB" "$TB.log"
