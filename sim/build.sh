#!/bin/bash
SL=/home/leo/prj/github/serial-test/serial_link
cd /tmp/vsim
exec verilator --binary --timing -Wno-fatal "$@" \
  -I$SL/src/include -I$SL/src/regs \
  -I$SL/.bender/git/checkouts/apb-0fe75091e8985ab9/include \
  -I$SL/.bender/git/checkouts/axi-027f4d374c643ffc/include \
  -I$SL/.bender/git/checkouts/common_cells-9e3acfffbc037bc7/include \
  -I/home/leo/prj/github/serial-test/serial_link/.bender/git/checkouts/axi_stream-f735fbbf909d68c9/include --public-flat-rw --top-module tb_serial_test -f all_files.txt -o vsim
