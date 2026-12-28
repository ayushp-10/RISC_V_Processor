`timescale 1ns/1ps
module tb_riscv;
    wire trace_done, edge_done, fault_done;
    tb_trace core_test(trace_done);
    tb_edge led_test(edge_done);
    tb_faults halt_test(fault_done);
    initial begin
        wait(trace_done && edge_done && fault_done);
        $display("RV32 ALL TESTS PASSED");
        $finish;
    end
    initial begin
        #100000;
        $fatal(1,"RV32 test suite timed out");
    end
endmodule

`timescale 1ns/1ps
module tb_trace(output reg done);
    initial done=0;
    reg clk=0, reset=1;
    always #5 clk=!clk;
    wire [3:0] fault;
    wire [31:0] fault_pc, pc, data;
    wire [4:0] rd;
    wire valid, stall, redirect;
    rv32_soc #(.ROM_FILE("simulation/check.hex")) dut(
        .clk(clk), .reset(reset), .switches(8'b0), .led_data(),
        .fault(fault), .fault_pc(fault_pc), .retire_valid(valid),
        .retire_pc(pc), .retire_rd(rd), .retire_data(data),
        .stall(stall), .redirect(redirect)
    );
    wire mem_a = dut.valid_x && dut.bypass_m && dut.rd_m == dut.ra_x;
    wire mem_b = dut.valid_x && dut.bypass_m && dut.rd_m == dut.rb_x;
    wire wb_a = dut.valid_x && !mem_a && dut.we_w && dut.rd_w == dut.ra_x;
    wire wb_b = dut.valid_x && !mem_b && dut.we_w && dut.rd_w == dut.rb_x;
    integer fm=0, fw=0, stores=0, loads=0, writes=0, branches=0;
    reg check_hold=0;
    reg [31:0] held_pc, held_insn;
    always @(negedge clk) if (!reset) begin
        if (check_hold && (dut.pc_d !== held_pc || dut.insn_d !== held_insn || dut.valid_x !== 0))
            $fatal(1,"Load-use stall failed to hold ID and bubble EX");
        check_hold = stall;
        held_pc = dut.pc_d;
        held_insn = dut.insn_d;
        if (mem_a || mem_b) fm=fm+1;
        if (wb_a || wb_b) fw=fw+1;
        if ((mem_a && dut.a_x !== dut.result_m) || (mem_b && dut.b_x !== dut.result_m) ||
            (wb_a && dut.a_x !== dut.data_w) || (wb_b && dut.b_x !== dut.data_w))
            $fatal(1,"Forwarding error at PC=%h",dut.pc_x);
        if (dut.valid_m && dut.store_m) stores=stores+1;
        if (dut.valid_m && dut.load_m) loads=loads+1;
        if (dut.we_w) writes=writes+1;
        if (redirect && dut.branch_x) branches=branches+1;
    end
    integer fd, count=0, stalls=0, jumps=0;
    reg [31:0] ref_pc, ref_val;
    reg [7:0] ref_dest;
    task get_next;
        begin
            if ($fscanf(fd,"%h %h %h",ref_pc,ref_dest,ref_val) != 3)
                $fatal(1,"Trace file ended unexpectedly");
        end
    endtask
    initial begin
        fd=$fopen("simulation/trace.txt","r");
        if (!fd) $fatal(1,"Cannot open reference trace");
        get_next();
        repeat (3) @(negedge clk);
        reset=0;
        repeat (2000) begin
            @(negedge clk);
            if (stall) stalls=stalls+1;
            if (redirect) jumps=jumps+1;
            if (valid) begin
                if (pc !== ref_pc || {3'b0,rd} !== ref_dest || data !== ref_val)
                    $fatal(1,"#%0d expected pc=%h x%0d=%h, got pc=%h x%0d=%h",
                           count,ref_pc,ref_dest,ref_val,pc,rd,data);
                count=count+1;
                get_next();
            end
            if (fault != 0 && fault != 3) $fatal(1,"fault %h at PC %h",fault,fault_pc);
            if (fault == 3 && !dut.valid_m && !valid) begin
                if (ref_dest !== 8'hff || fault_pc !== ref_pc)
                    $fatal(1,"Early or missing EBREAK at %h, expected PC %h",fault_pc,ref_pc);
                $display("PASS Unicorn trace, %0d retired, %0d stalls, %0d redirects",count,stalls,jumps);
                if (count!=716 || stalls!=9 || jumps!=13 || fm==0 || fw==0 ||
                    stores==0 || loads==0 || writes==0 || branches==0)
                    $fatal(1,"Unexpected instruction or hazard coverage");
                $display("PASS MEM bypass=%0d WB bypass=%0d taken branches=%0d loads=%0d stores=%0d writes=%0d",fm,fw,branches,loads,stores,writes);
                $fclose(fd);
                done=1; wait(!done);
            end
        end
        $fatal(1,"Timeout");
    end
endmodule

`timescale 1ns/1ps
module tb_edge(output reg done);
    initial done=0;
    reg clk = 0;
    reg reset_btn = 0;
    reg [7:0] sw = 10;
    wire [15:0] led;
    edge_top dut (.clk(clk), .reset_btn(reset_btn), .sw(sw), .led(led));
    always #5 clk = !clk;
    integer i, cycles, stalls = 0, redirects = 0;
    reg [15:0] expected;
    always @(posedge clk) begin
        if (dut.cpu.stall) stalls <= stalls+1;
        if (dut.cpu.redirect) redirects <= redirects+1;
    end
    task check_n(input integer n);
        begin
            @(negedge clk);
            sw = n[7:0];
            expected = 16'h8000 | (n*(n+1)/2);
            cycles = 0;
            while (led !== expected && cycles < 2800) begin
                @(negedge clk);
                cycles = cycles+1;
                if (dut.fault !== 0) $fatal(1,"fault %h at pc=%h",dut.fault,dut.cpu.fault_pc);
            end
            if (led !== expected) $fatal(1,"N=%0d: LED=%h expected=%h",n,led,expected);
            if (n==10 || n==255 || n==0) $display("N=%0d LED=%h",n,led);
        end
    endtask
    initial begin
        repeat (4) @(negedge clk);
        check_n(10);
        check_n(5);
        check_n(255);
        @(negedge clk); reset_btn=1;
        repeat (5) @(negedge clk);
        if (led !== 0) $fatal(1,"Button reset did not clear LED output");
        sw=0; reset_btn=0;
        check_n(0);
        if (stalls == 0 || redirects == 0) $fatal(1,"Expected hazard and redirect activity");
        $display("PASS edge_top, stalls=%0d redirects=%0d",stalls,redirects);
        done=1; wait(!done);
    end
endmodule

`timescale 1ns/1ps
module tb_faults(output reg done);
    initial done=0;
    reg clk=0, reset=1;
    always #5 clk=!clk;
    wire [3:0] fault;
    wire [31:0] fault_pc;
    wire [15:0] leds;
    wire retire;
    rv32_soc dut (
        .clk(clk), .reset(reset), .switches(8'b0), .led_data(leds),
        .fault(fault), .fault_pc(fault_pc), .retire_valid(retire),
        .retire_pc(), .retire_rd(), .retire_data(), .stall(), .redirect()
    );
    integer checks=0;
    task check_fault(input [31:0] op, input [3:0] expected);
        begin
            reset=1;
            repeat (3) @(negedge clk);
            dut.fetch.rom[0]=32'h02a00093; // addi x1,x0,42
            dut.fetch.rom[1]=32'h00001137; // lui x2,1 (outside RAM)
            dut.fetch.rom[2]=32'h00102023; // older store of 42 must complete
            dut.fetch.rom[3]=op;
            dut.fetch.rom[4]=32'h00002023; // younger store must not take effect
            dut.fetch.rom[5]=32'h00100093;
            dut.mem.ram[0]=32'hdeadbeef;
            dut.rf.regs[3]=32'h12345678;
            reset=0;
            repeat (18) @(negedge clk);
            if (fault !== expected || fault_pc !== (expected==8 ? 4096 : 12))
                $fatal(1,"Op=%h expected=%d got=%d pc=%h",op,expected,fault,fault_pc);
            if (dut.mem.ram[0] !== 42 || dut.rf.regs[1] !== 42 ||
                dut.rf.regs[3] !== 32'h12345678 || leds !== 0 || retire !== 0)
                $fatal(1,"Imprecise halt for %h",op);
            checks=checks+1;
        end
    endtask
    initial begin
        @(negedge clk);
        check_fault(32'hffffffff,1);
        check_fault(32'h021081b3,1); // MUL requires M
        check_fault(32'h02009193,1); // illegal shift amount
        check_fault(32'h00000073,2);
        check_fault(32'h00100073,3);
        check_fault(32'h002001ef,4); // jal x3,+2 must not write link
        check_fault(32'h00101183,5); // lh x3,1(x0)
        check_fault(32'h00202183,5); // lw x3,2(x0)
        check_fault(32'h00102123,6); // sw x1,2(x0)
        check_fault(32'h001010a3,6); // sh x1,1(x0)
        check_fault(32'h00012183,7); // lw x3,0(x2)
        check_fault(32'h00012023,7); // sw x0,0(x2)
        check_fault(32'h00010067,8); // jalr x0,0(x2)
        $display("PASS %0d precise halt and reset cases",checks);
        done=1; wait(!done);
    end
endmodule
