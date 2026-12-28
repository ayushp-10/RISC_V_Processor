\m5_TLV_version 1d -p verilog --bestsv --noline: tl-x.org
\SV
   m4_include_lib(['https://raw.githubusercontent.com/os-fpga/Virtual-FPGA-Lab/2d5d6c2daca94465a2d31f4acc32a825f9f1c42c/tlv_lib/fpga_includes.tlv'])

module edge_top #(parameter ROM_FILE = "") (
    input wire clk,
    input wire reset_btn,
    input wire [7:0] sw,
    output wire [15:0] led
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] rst_pipe = 2'b11;
    (* ASYNC_REG = "TRUE" *) reg [7:0] sw_meta = 0, sw_sync = 0;
    always @(posedge clk) begin
        rst_pipe <= {rst_pipe[0],reset_btn};
        sw_meta <= sw;
        sw_sync <= sw_meta;
    end
    wire [15:0] led_data;
    wire [3:0] fault;
    rv32_soc #(.ROM_FILE(ROM_FILE)) cpu (
        .clk(clk), .reset(rst_pipe[1]), .switches(sw_sync), .led_data(led_data),
        .fault(fault), .fault_pc(), .retire_valid(), .retire_pc(),
        .retire_rd(), .retire_data(), .stall(), .redirect()
    );
    assign led = (fault != 0) ? {12'hfff,fault} : led_data;
endmodule

module rv32_fetch #(parameter ROM_FILE = "") (
    input wire clk, reset, hold, kill, redirect,
    input wire [31:0] target,
    output reg valid_d,
    output reg [31:0] pc_d, insn_d
);
    reg [31:0] pc_f;
    reg [31:0] rom [0:1023];
    integer n;
    initial begin
        begin
            for (n=0; n<1024; n=n+1) rom[n] = 0;
            rom[ 0] = 32'h100002b7; // lui  x5,0x10000
            rom[ 1] = 32'h00008337; // lui  x6,8
            rom[ 2] = 32'h0002a503; // poll: lw x10,0(x5)
            rom[ 3] = 32'h018000ef; // jal  x1,fib
            rom[ 4] = 32'h00b02023; // sw   x11,0(x0)
            rom[ 5] = 32'h00002603; // lw   x12,0(x0)
            rom[ 6] = 32'h006666b3; // or   x13,x12,x6
            rom[ 7] = 32'h00d2a223; // sw   x13,4(x5)
            rom[ 8] = 32'hfe9ff06f; // jal  x0,poll
            rom[ 9] = 32'h00000593; // fib: addi x11,x0,0
            rom[10] = 32'h00100713; // addi x14,x0,1
            rom[11] = 32'h00050c63; // beq x10,x0,done
            rom[12] = 32'h00e587b3; // loop: add x15,x11,x14
            rom[13] = 32'h00070593; // addi x11,x14,0
            rom[14] = 32'h00078713; // addi x14,x15,0
            rom[15] = 32'hfff50513; // addi x10,x10,-1
            rom[16] = 32'hfe0518e3; // bne x10,x0,loop
            rom[17] = 32'h00008067; // done: jalr x0,0(x1)
        end
    end
    always @(posedge clk) begin
        if (!hold) insn_d <= rom[pc_f[11:2]];
        if (reset) begin
            pc_f <= 0;
            pc_d <= 0;
            valid_d <= 0;
        end else if (kill || redirect) begin
            valid_d <= 0;
            if (redirect) pc_f <= target;
        end else if (!hold) begin
            valid_d <= 1;
            pc_d <= pc_f;
            pc_f <= pc_f + 32'd4;
        end
    end
endmodule

module rv32_decode (
    input wire [31:0] insn,
    output reg [31:0] imm,
    output reg [3:0] alu_op,
    output reg uses_a, uses_b, writes, src_imm, src_pc, load, store,
    output reg branch, jal, jalr,
    output reg [3:0] exception
);
    wire [2:0] f3 = insn[14:12];
    wire [6:0] f7 = insn[31:25];
    always @* begin
        imm = {{20{insn[31]}},insn[31:20]};
        alu_op = 4'b0000;
        uses_a = 0; uses_b = 0; writes = 0; src_imm = 0; src_pc = 0;
        load = 0; store = 0; branch = 0; jal = 0; jalr = 0;
        exception = 0;
        case (insn[6:0])
            7'b0110011: begin
                uses_a = 1; uses_b = 1; writes = 1;
                alu_op = {insn[30],f3};
                if (f7 != 0 && !(f7 == 7'h20 && (f3 == 0 || f3 == 5)))
                    exception = 1;
            end
            7'b0010011: begin
                uses_a = 1; writes = 1; src_imm = 1;
                alu_op = {(f3 == 5) && insn[30],f3};
                if ((f3 == 1 && f7 != 0) ||
                    (f3 == 5 && f7 != 0 && f7 != 7'h20)) exception = 1;
            end
            7'b0000011: begin
                uses_a = 1; writes = 1; src_imm = 1; load = 1;
                if (f3 == 3 || f3 >= 6) exception = 1;
            end
            7'b0100011: begin
                uses_a = 1; uses_b = 1; src_imm = 1; store = 1;
                imm = {{20{insn[31]}},insn[31:25],insn[11:7]};
                if (f3 > 2) exception = 1;
            end
            7'b1100011: begin
                uses_a = 1; uses_b = 1; branch = 1;
                imm = {{19{insn[31]}},insn[31],insn[7],insn[30:25],insn[11:8],1'b0};
                if (f3 == 2 || f3 == 3) exception = 1;
            end
            7'b0110111, 7'b0010111: begin
                writes = 1; src_imm = 1; src_pc = (insn[6:0] == 7'b0010111);
                imm = {insn[31:12],12'b0};
            end
            7'b1101111: begin
                writes = 1; jal = 1;
                imm = {{11{insn[31]}},insn[31],insn[19:12],insn[20],insn[30:21],1'b0};
            end
            7'b1100111: begin
                uses_a = 1; writes = 1; jalr = 1;
                if (f3 != 0) exception = 1;
            end
            7'b0001111: if (f3 != 0) exception = 1;
            7'b1110011: case (insn)
                32'h00000073: exception = 2;
                32'h00100073: exception = 3;
                default: exception = 1;
            endcase
            default: exception = 1;
        endcase
    end
endmodule

module rv32_regfile (
    input wire clk, we,
    input wire [4:0] ra, rb, rd,
    input wire [31:0] wd,
    output wire [31:0] a, b
);
    reg [31:0] regs [0:31];
    always @(posedge clk)
        if (we && rd != 0) regs[rd] <= wd;
    assign a = ra == 0 ? 32'b0 : (we && rd == ra) ? wd : regs[ra];
    assign b = rb == 0 ? 32'b0 : (we && rd == rb) ? wd : regs[rb];
endmodule

module rv32_hazard (
    input wire valid_d, valid_x, load_x, use_a_d, use_b_d,
    input wire [4:0] ra_d, rb_d, rd_x,
    output wire stall
);
    assign stall = valid_d && valid_x && load_x && rd_x != 0 &&
                   ((use_a_d && ra_d == rd_x) || (use_b_d && rb_d == rd_x));
endmodule

module rv32_forward (
    input wire [4:0] rs, rd_m, rd_w,
    input wire bypass_m, bypass_w,
    input wire [31:0] original, data_m, data_w,
    output wire [31:0] value
);
    assign value = (rs == 0) ? 0 :
                   (bypass_m && rd_m == rs) ? data_m :
                   (bypass_w && rd_w == rs) ? data_w : original;
endmodule

module rv32_alu (
    input wire [31:0] a,b,
    input wire [3:0] op,
    output reg [31:0] y
);
    always @* begin
        case (op)
            4'h0: y = a + b;
            4'h8: y = a - b;
            4'h1: y = a << b[4:0];
            4'h2: y = {31'b0, $signed(a) < $signed(b)};
            4'h3: y = {31'b0, a < b};
            4'h4: y = a ^ b;
            4'h5: y = a >> b[4:0];
            4'hd: y = $signed(a) >>> b[4:0];
            4'h6: y = a | b;
            4'h7: y = a & b;
            default: y = 0;
        endcase
    end
endmodule

module rv32_branch (
    input wire [31:0] a,b,pc,imm,
    input wire [2:0] f3,
    input wire branch, jal, jalr,
    output wire taken,
    output wire [31:0] target
);
    reg cond;
    always @* begin
        case (f3)
            3'b000: cond = a == b;
            3'b001: cond = a != b;
            3'b100: cond = $signed(a) <  $signed(b);
            3'b101: cond = $signed(a) >= $signed(b);
            3'b110: cond = a <  b;
            3'b111: cond = a >= b;
            default: cond = 0;
        endcase
    end
    assign taken = jal || jalr || (branch && cond);
    assign target = jalr ? ((a + imm) & 32'hffff_fffe) : (pc + imm);
endmodule

module rv32_access (
    input wire [31:0] addr,
    input wire [2:0] f3,
    input wire load, store,
    output reg [3:0] error
);
    wire misaligned = (f3[1:0] == 1 && addr[0]) ||
                      (f3[1:0] == 2 && addr[1:0] != 0);
    wire io_ok = f3 == 2 && ((load && addr == 32'h1000_0000) ||
                              (store && addr == 32'h1000_0004));
    always @* begin
        error = 0;
        if (load || store) begin
            if (misaligned) error = load ? 5 : 6;
            else if (addr[31:12] != 0 && !io_ok) error = 7;
        end
    end
endmodule

module rv32_memory (
    input wire clk, reset, store,
    input wire [2:0] f3,
    input wire [31:0] addr, data,
    input wire [7:0] switches,
    output reg [15:0] led_data,
    output wire [31:0] word_w
);
    (* ram_style = "block" *) reg [31:0] ram [0:1023];
    reg [31:0] ram_q;
    reg [7:0] switches_q;
    reg io_q;
    reg [3:0] mask;
    reg [31:0] aligned;
    wire ram_write = store && !reset && addr[31:12] == 0;
    always @* begin
        case (f3)
            0: begin mask = 4'b0001 << addr[1:0]; aligned = {4{data[7:0]}}; end
            1: begin mask = addr[1] ? 4'b1100 : 4'b0011; aligned = {2{data[15:0]}}; end
            default: begin mask = 4'b1111; aligned = data; end
        endcase
    end
    integer lane;
    always @(posedge clk) begin
        for (lane=0; lane<4; lane=lane+1)
            if (ram_write && mask[lane])
                ram[addr[11:2]][8*lane +: 8] <= aligned[8*lane +: 8];
        ram_q <= ram[addr[11:2]];
        switches_q <= switches;
        io_q <= (addr == 32'h1000_0000);
        if (reset) led_data <= 0;
        else if (store && addr == 32'h1000_0004) led_data <= data[15:0];
    end
    assign word_w = io_q ? {24'b0,switches_q} : ram_q;
endmodule

module rv32_writeback (
    input wire load,
    input wire [2:0] f3,
    input wire [31:0] result, word_in,
    output wire [31:0] data
);
    wire [15:0] h = result[1] ? word_in[31:16] : word_in[15:0];
    wire [7:0] b = result[0] ? h[15:8] : h[7:0];
    reg [31:0] extended;
    always @* begin
        case (f3)
            0: extended = {{24{b[7]}},b};
            1: extended = {{16{h[15]}},h};
            4: extended = {24'b0,b};
            5: extended = {16'b0,h};
            default: extended = word_in;
        endcase
    end
    assign data = load ? extended : result;
endmodule

module rv32_soc #(parameter ROM_FILE = "") (
    input wire clk, reset,
    input wire [7:0] switches,
    output wire [15:0] led_data,
    output reg [3:0] fault,
    output reg [31:0] fault_pc,
    output wire retire_valid,
    output wire [31:0] retire_pc,
    output wire [4:0] retire_rd,
    output wire [31:0] retire_data,
    output wire stall, redirect
);
    wire valid_d, stop_x;
    wire [31:0] pc_d, insn_d, target_x;
    rv32_fetch #(.ROM_FILE(ROM_FILE)) fetch (
        .clk(clk), .reset(reset), .hold(stall), .kill(stop_x),
        .redirect(redirect), .target(target_x),
        .valid_d(valid_d), .pc_d(pc_d), .insn_d(insn_d)
    );

    wire [4:0] ra_d = insn_d[19:15];
    wire [4:0] rb_d = insn_d[24:20];
    wire [31:0] imm_d, a_d, b_d;
    wire [3:0] alu_d, error_d;
    wire use_a_d, use_b_d, writes_d, src_imm_d, src_pc_d;
    wire load_d, store_d, branch_d, jal_d, jalr_d;
    rv32_decode decode (
        .insn(insn_d), .imm(imm_d), .alu_op(alu_d),
        .uses_a(use_a_d), .uses_b(use_b_d), .writes(writes_d),
        .src_imm(src_imm_d), .src_pc(src_pc_d), .load(load_d), .store(store_d),
        .branch(branch_d), .jal(jal_d), .jalr(jalr_d), .exception(error_d)
    );

    reg valid_x, writes_x, src_imm_x, src_pc_x, load_x, store_x, branch_x, jal_x, jalr_x;
    reg [31:0] pc_x, a_saved, b_saved, imm_x;
    reg [4:0] ra_x, rb_x, rd_x;
    reg [2:0] f3_x;
    reg [3:0] alu_x, error_x;

    reg valid_m, writes_m, load_m, store_m;
    reg [31:0] pc_m, result_m, store_data_m;
    reg [4:0] rd_m;
    reg [2:0] f3_m;

    reg valid_w, writes_w, load_w;
    reg [31:0] pc_w, result_w;
    reg [4:0] rd_w;
    reg [2:0] f3_w;
    wire [31:0] word_w, data_w;
    wire we_w = !reset && valid_w && writes_w && rd_w != 0;
    wire bypass_m = valid_m && writes_m && !load_m && rd_m != 0;

    rv32_regfile rf (
        .clk(clk), .we(we_w), .ra(ra_d), .rb(rb_d),
        .rd(rd_w), .wd(data_w), .a(a_d), .b(b_d)
    );
    wire hazard;
    rv32_hazard interlock (
        .valid_d(valid_d), .valid_x(valid_x), .load_x(load_x),
        .use_a_d(use_a_d), .use_b_d(use_b_d), .ra_d(ra_d), .rb_d(rb_d),
        .rd_x(rd_x), .stall(hazard)
    );
    assign stall = hazard && !stop_x && !redirect && !reset;
    always @(posedge clk) begin
        valid_x <= !reset && !stop_x && !redirect && !stall && valid_d;
        pc_x <= pc_d;
        ra_x <= use_a_d ? ra_d : 0;
        rb_x <= use_b_d ? rb_d : 0;
        rd_x <= insn_d[11:7];
        a_saved <= a_d;
        b_saved <= b_d;
        imm_x <= imm_d;
        f3_x <= insn_d[14:12];
        alu_x <= alu_d;
        writes_x <= writes_d;
        src_imm_x <= src_imm_d;
        src_pc_x <= src_pc_d;
        load_x <= load_d;
        store_x <= store_d;
        branch_x <= branch_d;
        jal_x <= jal_d;
        jalr_x <= jalr_d;
        error_x <= pc_d[31:12] != 0 ? 4'd8 : error_d;
    end

    wire [31:0] a_x, b_x, alu_result, result_x;
    rv32_forward forward_a (
        .rs(ra_x), .rd_m(rd_m), .rd_w(rd_w), .bypass_m(bypass_m), .bypass_w(we_w),
        .original(a_saved), .data_m(result_m), .data_w(data_w), .value(a_x)
    );
    rv32_forward forward_b (
        .rs(rb_x), .rd_m(rd_m), .rd_w(rd_w), .bypass_m(bypass_m), .bypass_w(we_w),
        .original(b_saved), .data_m(result_m), .data_w(data_w), .value(b_x)
    );
    rv32_alu alu (
        .a(src_pc_x ? pc_x : a_x), .b(src_imm_x ? imm_x : b_x),
        .op(alu_x), .y(alu_result)
    );
    assign result_x = (jal_x || jalr_x) ? pc_x + 32'd4 : alu_result;
    wire taken_x;
    rv32_branch control_flow (
        .a(a_x), .b(b_x), .pc(pc_x), .imm(imm_x), .f3(f3_x),
        .branch(branch_x), .jal(jal_x), .jalr(jalr_x),
        .taken(taken_x), .target(target_x)
    );
    wire [3:0] access_error;
    rv32_access check_access (
        .addr(alu_result), .f3(f3_x), .load(load_x), .store(store_x),
        .error(access_error)
    );
    wire [3:0] cause_x = (error_x != 0) ? error_x :
                         (taken_x && target_x[1:0] != 0) ? 4'd4 : access_error;
    assign stop_x = (fault != 0) || (valid_x && cause_x != 0);
    assign redirect = !reset && valid_x && taken_x && !stop_x;
    always @(posedge clk) begin
        if (reset) begin
            fault <= 0;
            fault_pc <= 0;
        end else if (fault == 0 && valid_x && cause_x != 0) begin
            fault <= cause_x;
            fault_pc <= pc_x;
        end
        valid_m <= !reset && valid_x && !stop_x;
        pc_m <= pc_x;
        result_m <= result_x;
        store_data_m <= b_x;
        rd_m <= rd_x;
        f3_m <= f3_x;
        writes_m <= writes_x;
        load_m <= load_x;
        store_m <= store_x;
    end

    rv32_memory mem (
        .clk(clk), .reset(reset), .store(valid_m && store_m),
        .f3(f3_m), .addr(result_m), .data(store_data_m),
        .switches(switches), .led_data(led_data), .word_w(word_w)
    );
    always @(posedge clk) begin
        valid_w <= !reset && valid_m;
        pc_w <= pc_m;
        result_w <= result_m;
        rd_w <= rd_m;
        f3_w <= f3_m;
        writes_w <= writes_m;
        load_w <= load_m;
    end

    rv32_writeback writeback (
        .load(load_w), .f3(f3_w), .result(result_w), .word_in(word_w), .data(data_w)
    );
    assign retire_valid = !reset && valid_w;
    assign retire_pc = pc_w;
    assign retire_rd = we_w ? rd_w : 5'b0;
    assign retire_data = we_w ? data_w : 32'b0;
endmodule

module rv_decimal(input wire [15:0] value, output wire [27:0] digits);
    function [6:0] decode_digit;
        input [31:0] d;
        begin
            case(d)
                0: decode_digit=7'h40;
                1: decode_digit=7'h79;
                2: decode_digit=7'h24;
                3: decode_digit=7'h30;
                4: decode_digit=7'h19;
                5: decode_digit=7'h12;
                6: decode_digit=7'h02;
                7: decode_digit=7'h78;
                8: decode_digit=7'h00;
                9: decode_digit=7'h10;
                default: decode_digit=7'h7f;
            endcase
        end
    endfunction
    wire [31:0] answer = {17'b0,value[14:0]};
    wire [27:0] normal = {decode_digit(answer/1000),decode_digit((answer/100)%10),
                          decode_digit((answer/10)%10),decode_digit(answer%10)};
    assign digits = !value[15] ? {4{7'h7f}} :
                    (answer > 9999) ? {4{7'h3f}} : normal;
endmodule

\TLV edge_demo(/_fpga)
   \SV_plus
      localparam [7:0] DEMO_N = 8'd20;
      localparam integer N_INT = {24'b0,DEMO_N};
      localparam integer EXPECTED = 32768 + (
          (N_INT == 0) ? 0 :
          (N_INT == 1) ? 1 :
          (N_INT == 2) ? 1 :
          (N_INT == 3) ? 2 :
          (N_INT == 4) ? 3 :
          (N_INT == 5) ? 5 :
          (N_INT == 6) ? 8 :
          (N_INT == 7) ? 13 :
          (N_INT == 8) ? 21 :
          (N_INT == 9) ? 34 :
          (N_INT == 10) ? 55 :
          (N_INT == 11) ? 89 :
          (N_INT == 12) ? 144 :
          (N_INT == 13) ? 233 :
          (N_INT == 14) ? 377 :
          (N_INT == 15) ? 610 :
          (N_INT == 16) ? 987 :
          (N_INT == 17) ? 1597 :
          (N_INT == 18) ? 2584 :
          (N_INT == 19) ? 4181 :
          (N_INT == 20) ? 6765 :
          0);
      assign slideswitch = {8'b0,DEMO_N};
      assign push = {4'b0,reset};
      rv_decimal display_driver(.value(led), .digits(rv_segments));
      assign sseg_digit_n = ~(8'b1 << cyc_cnt[1:0]);
      assign sseg_segment_n = cyc_cnt[1:0] == 0 ? rv_segments[6:0] :
                              cyc_cnt[1:0] == 1 ? rv_segments[13:7] :
                              cyc_cnt[1:0] == 2 ? rv_segments[20:14] : rv_segments[27:21];
      assign sseg_decimal_point_n = 1'b1;
      edge_top u_edge(.clk(clk),.reset_btn(reset),.sw(slideswitch[7:0]),.led(led));
      assign passed = !reset && cyc_cnt > 32'd12 && N_INT <= 20 && led == EXPECTED[15:0];
      assign failed = !reset && (N_INT > 20 || (cyc_cnt > 32'd1500 && led != EXPECTED[15:0]));
\SV
   m5_lab()
   wire [27:0] rv_segments;
\TLV
   /board
      m5+board(/board, /fpga, 2, *, , edge_demo)
      /readout
         $masks[27:0] = *rv_segments[27:0];
         \viz_js
            where: {left: 220, top: 1610, scale: 5.15},
            box: {width: 140, height: 60, fill: "#24232b", strokeWidth: 0},
            init() {
               let parts = {}
               for (let d=0; d<4; d++) {
                  for (let k=0; k<7; k++) {
                     let h = k===0 || k===3 || k===6
                     let x = h ? 10 : (k===1 || k===2 ? 25 : 4)
                     let y = h ? (k===0 ? 5 : (k===3 ? 49 : 27)) : (k===1 || k===5 ? 10 : 32)
                     parts["seg"+(7*d+k)] = new fabric.Rect({
                        left: 35*(3-d)+x, top: y, width: h ? 14 : 4,
                        height: h ? 4 : 16, rx: 1, ry: 1, strokeWidth: 0, fill: "#494854"
                     })
                  }
               }
               return parts
            },
            render() {
               let masks = '$masks'.asInt(268435455)
               let parts = this.getObjects()
               for (let k=0; k<28; k++) {
                  parts["seg"+k].set({fill: (masks & (1 << k)) ? "#494854" : "#ff4646"})
               }
            }
\SV
   endmodule
