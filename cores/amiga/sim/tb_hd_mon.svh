    // T370: BOOT + IDE: what the CPU does at the two IDE ports, into hd_trace.txt: every register write, status reads as (value x count), data words counted, always with the place
    // of the CPU (the last program fetch); every 100 ms a line with the engine's state. The Amiga ends the run with a word to SERDAT ($DFF030, tests/hd/hdtest.c).
    integer hm_f = 0, hm_n = 0, hm_i;
    reg [23:0] hm_a = 0, hm_pc = 0, hm_rpc = 0; reg [15:0] hm_d = 0; reg hm_as = 1, hm_w = 0; reg [1:0] hm_st = 0;
    reg [4:0] hm_k = 0; reg [7:0] hm_v = 0; reg hm_done = 0;
    reg [15:0] hm_r [0:511];
    task hm_flush;
        begin
            if (hm_n != 0) begin
                if (hm_k[2:0] == 0) $fwrite(hm_f, "%0d us %06x  %s data x%0d\n", $time / 1000, hm_rpc, hm_k[4] ? "ch1" : "ch0", hm_n);
                else $fwrite(hm_f, "%0d us %06x  %s read %0d = %02x x%0d\n", $time / 1000, hm_rpc, hm_k[4] ? "ch1" : "ch0", hm_k[2:0], hm_v, hm_n);
            end
            hm_n = 0;
        end
    endtask
    generate if (BOOT && IDE) begin : hd_mon
        initial hm_f = $fopen("hd_trace.txt", "w");
        always @(posedge sys_clk) begin
            if (!core.nm.cpu_wrapper.as_o) begin
                hm_a = core.nm.cpu_wrapper.cpu_addr[23:0]; hm_w = !core.nm.cpu_wrapper.wr; hm_st = core.nm.cpu_wrapper.cpustate;
                hm_d = hm_w ? core.nm.cpu_wrapper.cpu_dout : core.nm.cpu_wrapper.cpu_din;
            end else if (!hm_as) begin
                if (hm_st == 2'd0) hm_pc = hm_a;
                else if (hm_a[23:13] == 11'b1101_1010_000) begin
                    if (hm_w && hm_a[4:2] != 0) begin
                        hm_flush; $fwrite(hm_f, "%0d us %06x  %s write %0d = %02x\n", $time / 1000, hm_pc, hm_a[12] ? "ch1" : "ch0", hm_a[4:2], hm_d[15:8]);
                    end else begin
                        if (hm_n != 0 && (hm_k != {hm_a[12], hm_w, hm_a[4:2]} || (hm_a[4:2] != 0 && hm_v != hm_d[15:8]))) hm_flush;
                        hm_k = {hm_a[12], hm_w, hm_a[4:2]}; hm_v = hm_d[15:8]; hm_rpc = hm_pc; hm_n = hm_n + 1;
                    end
                end else if (hm_w && hm_a == 24'hDFF030 && hm_d == 16'hD0E5) hm_done = 1;
            end
            hm_as = core.nm.cpu_wrapper.as_o;
            if (cyc % 3152780 == 0 && cyc > 0) begin
                hm_flush;
                $fwrite(hm_f, "%0d us %06x  engine exec %0d busy %0d cmd %02x status %02x cnt %0d open %0d request %02x drives %0d%0d%0d; sectors read %0d written %0d\n", $time / 1000, hm_pc, core.nm.ide_exec, core.nm.ide_busy,
                        core.nm.ide_cmd, core.nm.ide_status, core.nm.ide_sector_cnt, core.nm.ide_open, core.nm.ide_request, core.nm.ide_drv_state[0], core.nm.ide_drv_state[1], core.nm.ide_drv_state[2], hdf_reads, hdf_writes);
                $fflush(hm_f);
            end
        end
    end endgenerate
