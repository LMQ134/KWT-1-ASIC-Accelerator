// Test-only single-port model with separate held logical read outputs.
module sram16_sp_native #(parameter DEPTH=4096,parameter AW=$clog2(DEPTH)) (
 input wire clk,a_en,a_we,input wire [AW-1:0] a_addr,
 input wire [15:0] a_wdata,output reg [15:0] a_rdata,
 input wire b_en,b_we,input wire [AW-1:0] b_addr,
 input wire [15:0] b_wdata,output reg [15:0] b_rdata
);
 reg [15:0] mem[0:DEPTH-1];
 always @(posedge clk) begin
   if(a_en&&b_en) $fatal(1,"Physical SP bank conflict");
   if(a_en) begin
     if(a_we) mem[a_addr]<=a_wdata;
     else a_rdata<=mem[a_addr];
   end
   if(b_en) begin
     if(b_we) mem[b_addr]<=b_wdata;
     else b_rdata<=mem[b_addr];
   end
 end
endmodule
