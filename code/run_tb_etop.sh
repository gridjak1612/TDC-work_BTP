#!/bin/sh
iverilog -g2012 -o tbetop tb_etop.v snapshot_fold.v && vvp -n tbetop && python3 check_etop.py tb_etop_out.txt
