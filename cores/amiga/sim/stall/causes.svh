    // Why amiga_mem holds the machine in this clock, read off its request machine (st, r_src); the same names in both cores' amiga_mem.
    integer why; reg fill_cpu = 0;                 // the fill under way was started by the CPU's port
    always @(posedge sys_clk) if (core.mem.st == 3'd1 && !core.mem.r_we && !core.mem.fill_inflight) fill_cpu <= core.mem.r_src & ~core.mem.hit;
        else if (!core.mem.fill_inflight) fill_cpu <= 0;
    always @(*) begin
        why = 8;
        if (core.mem.q_valid) begin                // the chip request waits for the CPU's
            if (core.mem.st == 3'd1 && core.mem.r_we && core.mem.cf_full) why = 6;
            else if (core.mem.st == 3'd4 || (core.mem.st == 3'd1 && !core.mem.r_we && !core.mem.hit)) why = 4;
            else why = 3;
        end else if (core.mem.r_src) why = 8;
        else if (core.mem.st == 3'd4) why = 0;
        else if (core.mem.st == 3'd1 && core.mem.r_we) why = 5;
        else if (core.mem.st == 3'd1 && !core.mem.hit) why = !core.mem.fill_inflight ? 0 : (fill_cpu ? 2 : 1);
        else why = 7;
    end
