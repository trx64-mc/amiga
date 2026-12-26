`timescale 1ns/1ps
// How much of the time amiga_mem holds the machine (amiga_ce.st_hold) under the load of a 256 colour AGA screen: eight interleaved bitplanes of 40 bytes
// fetched 64 bits at a time, a blitter that copies small masked shapes in the other bus cycles, and the CPU's fast RAM port. amiga_ce catches up at most
// 10 percent, so a machine held for more than that runs slower than its picture and its sound. The CPU must not pay for it
// with its own time: the fast RAM accesses done and the longest wait of one are printed too. SAME=1: the chip bus reads one word again and again whose line has the
// cache index of the line the CPU wants, so each throws the other's line out.
module tb_memstall;
  parameter MIGLAT=20, BLITP=70, P2P=20, FRAMES=3, BW=4, BH=16, SAME=0;
  reg clk=0, ui=0; always #15.86 clk=~clk; always #6.667 ui=~ui;
  integer cyc=0; reg flush=1, por=1;
  always @(posedge clk) begin cyc<=cyc+1; if(cyc==20) por<=0; if(cyc==2300) flush<=0; end
  reg cs=0,we=0; reg [21:0] addr=0; reg [15:0] din=0; wire [15:0] q; wire pend; wire ce28; reg [1:0] c7=2; reg en7=1;
  always @(posedge clk) if(ce28) begin c7<=c7+1; en7<=(c7==0); end
  amiga_ce ce(.clk(clk),.phase(c7),.pend(pend),.pause(1'b0),.ce28(ce28));
  wire ur,cal; wire [26:0] ca; wire [2:0] cc; wire cen; wire [127:0] cd; wire [15:0] cm; wire cw; wire [127:0] rd; wire rv,rdy,wrdy;
  mig_ui_model #(.MEM_WORDS(1<<20),.RD_LAT(MIGLAT),.CALIB(100)) ddr(.ui_clk(ui),.ui_rst(ur),.calib_done(cal),.app_addr(ca),.app_cmd(cc),
    .app_en(cen&(cc==1|wrdy)),.app_rdy(rdy),.app_wdf_data(cd),.app_wdf_mask(cm),.app_wdf_wren(cw&rdy),.app_wdf_rdy(wrdy),.app_rd_data(rd),.app_rd_data_valid(rv));
  reg p2=0,p2w=0,r0=0; reg [24:0] p2a=25'h100000; wire p2r; wire p2s=p2&&(p2r===r0);
  amiga_mem #(.BASE(0)) mem(.sys_clk(clk),.sys_rst(por),.flush(flush),.ce28(ce28),.clk7_en(en7),.cs(cs),.we(we),.addr({1'b0, addr}),.be(2'b11),.din(din),.dout(q),.pend(pend),
    .p2_sel(p2s),.p2_wr(p2w),.p2_addr(p2a),.p2_be(2'b11),.p2_din(16'd0),.p2_ready(p2r),.ui_clk(ui),.ui_rst(ur|~cal),.c_addr(ca),.c_cmd(cc),.c_en(cen),
    .c_rdy(rdy&((cc==1)|wrdy)),.c_wdf_data(cd),.c_wdf_mask(cm),.c_wdf_wren(cw),.c_wdf_rdy(wrdy),.c_rd_data(rd),.c_rd_valid(rv));
  integer sd=7; function integer rnd(input integer n); integer v; begin v=$random(sd); if(v<0)v=-v; rnd=v%n; end endfunction
  integer h=0,v=0,fr=0,half=0,p,x,k; integer bs=0,bx=0,by=0,bch=0,ba=0,bd=0; integer hold0,c0,m0,f0,r1; integer n2=0,n0=0,age=0,amax=0;
  integer b0=22'h010000;
  always @(posedge clk) if(!flush && ce28 && en7) begin
    half<=!half;
    if(half) begin cs<=0; we<=0; end else begin
      cs<=0; we<=0;
      if(SAME!=0) begin cs<=1; addr<=22'h1000; end
      else if(v<256 && h>=48 && h<208 && ((h-48)%32)<8) begin
        p=(h-48)%32; x=(h-48)/32; cs<=1; addr<=b0+v*160+p*20+x*4;                 // plane, words
      end else if(rnd(100)<BLITP) begin                                            // blitter: read the mask or source, read the destination, write it
        cs<=1;
        case(bch) 0: addr<=22'h080000+bs+by*BW+bx; 1: addr<=22'h030000+bd+by*20+bx; default: begin we<=1; din<=0; addr<=22'h030000+bd+by*20+bx; end endcase
        bch=bch+1; if(bch==3) begin bch=0; bx=bx+1; if(bx==BW) begin bx=0; by=by+1; if(by==BH*8) begin by=0; bs=rnd(65536); bd=rnd(35000); end end end
      end
      h=h+1; if(h==227) begin h=0; v=v+1; if(v==312) begin v=0; fr=fr+1;
        if(fr==1) begin hold0=ce.st_hold; c0=cyc; m0=mem.st_miss; f0=mem.st_pf; r1=mem.st_reads; n0=n2; end
        if(fr==FRAMES) begin $display("held %0.2f %%  misses/frame %0d  prefetches %0d  reads %0d  clocks/miss %0.1f  fast RAM %0d per 1000 clocks, longest wait %0d", 100.0*(ce.st_hold-hold0)/(cyc-c0),(mem.st_miss-m0)/(FRAMES-1),(mem.st_pf-f0)/(FRAMES-1),(mem.st_reads-r1)/(FRAMES-1),1.0*(ce.st_hold-hold0)/(mem.st_miss-m0),1000.0*(n2-n0)/(cyc-c0),amax); $finish; end end end
    end
  end
  always @(posedge clk) if(!flush) begin
    age<=p2?age+1:0; if(age>amax) amax<=age;
    if(p2 && p2r!==r0) begin p2<=0; n2<=n2+1; end
    else if(!p2 && rnd(100)<P2P) begin p2<=1; r0<=p2r; p2w<=(rnd(100)<25); p2a<=(SAME!=0)?25'h100000:(rnd(12)==0)?25'h100000+rnd(100000):p2a+1; end
  end
endmodule
