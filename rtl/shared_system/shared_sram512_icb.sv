// One existing System Bus slave port. No loader or DMA bypass port.
// One-cycle synchronous-SRAM response, up to one transfer per cycle.
// SRAM Q itself holds the read data; the response registers hold its bank/tag.
// A stalled response blocks all new SRAM accesses, so Q and the tag stay stable.
// No second in-flight response can overwrite the occupied response slot.
module shared_sram512_icb #(parameter [31:0] BASE=32'ha0000000)(
 input wire clk,rst_n,
 input wire cmd_valid,output wire cmd_ready,
 input wire [31:0] cmd_addr,input wire cmd_read,
 input wire [31:0] cmd_wdata,input wire [3:0] cmd_wmask,
 output wire rsp_valid,input wire rsp_ready,
 output wire [31:0] rsp_rdata,output wire rsp_err
);
 wire address_ok=(cmd_addr>=BASE && cmd_addr<BASE+32'h80000 && cmd_addr[1:0]==0);
 wire [31:0] offset=cmd_addr-BASE;
 // The macro samples the command at the handshake edge and updates Q afterwards.
 // Return that Q with the metadata captured at the same edge. Avoid an extra
 // data-register stage: its latency cannot be hidden by the reference LSU.
 wire fire=cmd_valid && cmd_ready;
 reg pend;
 assign cmd_ready=rst_n && (!pend || rsp_ready);
 wire [31:0] bank_data[0:31];
 reg [4:0] bank_q;
 reg read_q,error_q;
 assign rsp_valid=pend;
 assign rsp_rdata=(read_q && !error_q) ? bank_data[bank_q] : 32'd0;
 assign rsp_err=error_q;
wire [15:0] wen_lo=cmd_read ? 16'hFFFF : {{8{~cmd_wmask[1]}},{8{~cmd_wmask[0]}}};
 wire [15:0] wen_hi=cmd_read ? 16'hFFFF : {{8{~cmd_wmask[3]}},{8{~cmd_wmask[2]}}};
 genvar g;
 generate for(g=0;g<32;g=g+1)begin:bank
  wire enable=fire && address_ok && offset[18:14]==g;
  RAMSP4096X16 lo(.Q(bank_data[g][15:0]),.CLK(clk),.CEN(!enable),
   .GWEN(cmd_read),.WEN(wen_lo),
   .A(offset[13:2]),.D(cmd_wdata[15:0]),.EMA(3'b010),.EMAW(2'b00),.RET1N(1'b1));
  RAMSP4096X16 hi(.Q(bank_data[g][31:16]),.CLK(clk),.CEN(!enable),
   .GWEN(cmd_read),.WEN(wen_hi),
   .A(offset[13:2]),.D(cmd_wdata[31:16]),.EMA(3'b010),.EMAW(2'b00),.RET1N(1'b1));
 end endgenerate
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin bank_q<=0;read_q<=0;error_q<=0;pend<=0;end
  else begin
   if(rsp_valid && rsp_ready)pend<=0;
   if(fire)begin
    bank_q<=offset[18:14];read_q<=cmd_read;error_q<=!address_ok;pend<=1;
   end
  end
 end
endmodule
