#!/bin/sh
# needs iverilog, verilator 5.x, python3 + numpy.   ./run_sim.sh
set -e
cd "$(dirname "$0")"
iverilog -g2012 -I ../model -s tb_core -o core.vvp tb_core.v ../rtl/preproc.v ../rtl/mlp.v
vvp -n core.vvp
python3 gen_strokes.py
verilator --binary --timing -O3 -Wno-fatal -I../model --top-module tb_top -Mdir obj_dir -o tbtop tb_top.v ../rtl/*.v > verilator.log 2>&1
rm -f out_*.txt
./obj_dir/tbtop
python3 check_sim.py
