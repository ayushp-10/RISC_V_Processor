# Five-stage RV32I processor

A 32-bit pipelined RV32I processor designed in Verilog. I verified the [RTL](rtl/edge_rv32.v) with a SystemVerilog testbench in Vivado 2022.2 and demonstrated two programs on the virtual EDGE Artix-7 FPGA in Makerchip Virtual FPGA Lab.

## Architecture

| Stage | Operation |
| --- | --- |
| IF | Fetch an instruction from the 4 KiB synchronous ROM. |
| ID | Decode the opcode and function fields, generate the immediate and read both operands. |
| EX | Perform arithmetic, logic, shifts and signed or unsigned comparisons. Resolve branches and jumps. |
| MEM | Access the 4 KiB data RAM or the memory-mapped switches and LEDs. |
| WB | Extend byte and halfword loads and write the result to the register file. |

The IF/ID, ID/EX, EX/MEM and MEM/WB registers carry the PC, a valid bit and the data and control signals needed by the next stage. The register file has 32 entries, two read ports and one write port. Reads of `x0` always return zero.

The forwarding logic gives MEM priority over WB for both EX operands. On a load-use hazard, the interlock holds the PC and IF/ID register for one cycle and inserts a bubble into EX. A taken branch or jump flushes the younger instructions and redirects fetch.

[RTL schematic](results/rtl_schematic.png) · [Pipeline waveform](results/pipeline.png) · [Hazards and forwarding](results/hazards_forwarding.png)

## Simulation results

The [testbench](simulation/tb_riscv.sv) ran [check.hex](simulation/check.hex) and matched the PC, destination register and writeback value of all **716 retired instructions** against the [reference trace](simulation/trace.txt). All **13 fault and reset cases** passed.

| Event | Count |
| --- | ---: |
| Load-use stalls | 9 |
| Control-flow redirects | 13 |
| MEM forwarding cycles | 40 |
| WB forwarding cycles | 28 |
| Memory loads | 120 |
| Memory stores | 81 |
| Register writes | 594 |

## Virtual FPGA demonstration

Both programs use the same five-stage processor with different instructions in ROM. The processor reads the virtual switches and writes the result to the LEDs. LED 15 marks a valid result. The four seven-segment digits show the decimal value.

| Program | Input | Output |
| --- | ---: | ---: |
| Summation | 5 | 15 |
| Summation | 10 | 55 |
| Summation | 20 | 210 |
| Fibonacci | 20 | 6765 |

| Summation, N = 20 | Fibonacci, N = 20 |
| --- | --- |
| ![Virtual EDGE board showing 0210](results/summation.png) | ![Virtual EDGE board showing 6765](results/fibonacci.png) |

## Run

From the repository root in a Vivado 2022.2 command shell, run

```sh
xvlog rtl/edge_rv32.v
xvlog -sv simulation/tb_riscv.sv
xelab tb_riscv -s rv32_test
xsim rv32_test -runall
```

A successful run prints `RV32 ALL TESTS PASSED`.

For the virtual board, paste [RV32_EDGE_Display.tlv](virtual_fpga/RV32_EDGE_Display.tlv) or [RV32_EDGE_Fibonacci.tlv](virtual_fpga/RV32_EDGE_Fibonacci.tlv) into [Makerchip](https://www.makerchip.com/sandbox/). Set `DEMO_N` (0–20 for Fibonacci), run the simulation and open VIZ. Both files default to 20.
