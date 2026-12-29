set QSYS_SIMDIR $IP_SIM
source $IP_SIM/mentor/msim_setup.tcl
dev_com
com

vlog -sv -timescale 1ns/1ps -F $CORE/rtl/files.f $CORE/sim/tb/$TB.sv

set TOP_LEVEL_NAME $TB
elab
run -all
quit -f
