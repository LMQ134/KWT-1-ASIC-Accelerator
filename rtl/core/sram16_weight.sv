// Maintain one-cycle read and hold semantics using only allowed SRAM sizes.
module sram16_weight #(parameter LANES=4, parameter WDBUF=0) (
 input wire clk,a_en,a_we, input wire [11:0] a_addr,
 input wire [15:0] a_wdata, output wire [15:0] a_rdata,
 input wire b_en,b_we, input wire [11:0] b_addr,
 input wire [15:0] b_wdata, output wire [15:0] b_rdata
);
 genvar g;
 // Per-lane capacity is 16384/LANES elements; WDBUF doubles it so the host can
 // fill the next task's weights while the core streams the current task's.
 localparam WPW=$clog2(16384/LANES);
 generate if(LANES<=4) begin: wide
   sram16_dp mem(clk,a_en,a_we,a_addr,a_wdata,a_rdata,b_en,b_we,b_addr,b_wdata,b_rdata);
 end else if(LANES>=16) begin: single
   // One macro of exactly 16384/LANES*(1+WDBUF) elements; the two-bank form
   // below would waste half (16 lanes) or three quarters (32 lanes) of it.
   localparam AW=WPW+WDBUF;
   sram16_dp #(.DEPTH(32'd1<<AW)) mem(clk,a_en,a_we,a_addr[AW-1:0],a_wdata,a_rdata,
     b_en,b_we,b_addr[AW-1:0],b_wdata,b_rdata);
 end else begin: narrow
   wire [15:0] aq[0:1],bq[0:1];
   reg abank,bbank;
   always @(posedge clk) begin
     if(a_en) abank<=a_addr[10];
     if(b_en) bbank<=b_addr[10];
   end
   assign a_rdata=aq[abank]; assign b_rdata=bq[bbank];
   for(g=0;g<2;g=g+1) begin: bank
     sram16_dp #(.DEPTH(1024)) mem(clk,a_en && a_addr[10]==g,a_we,a_addr[9:0],a_wdata,aq[g],
       b_en && b_addr[10]==g,b_we,b_addr[9:0],b_wdata,bq[g]);
   end
 end endgenerate
endmodule
