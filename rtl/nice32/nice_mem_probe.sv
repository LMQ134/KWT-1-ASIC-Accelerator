// Governing contract: ../DESIGN.md. Pure memory-stream probe, no CPU word loop.
module nice_mem_probe #(parameter MAX_OUTSTANDING=4)(
 input wire clk,rst_n,start,input wire [1:0] mode,
 input wire [31:0] base,words,
 output reg done,error,output reg [31:0] result,cycles,
 output wire cmd_valid,input wire cmd_ready,
 output wire [31:0] cmd_addr,output wire cmd_read,output wire [31:0] cmd_wdata,
 input wire rsp_valid,output wire rsp_ready,input wire [31:0] rsp_rdata,input wire rsp_err
);
 reg active;reg [1:0] mode_q;reg [31:0] base_q,total,issued,received;
 wire issue=cmd_valid && cmd_ready,retire=rsp_valid && rsp_ready;
 wire [31:0] index=mode_q==2 ? issued>>1 : issued;
 assign cmd_valid=active && issued<total && issued-received<MAX_OUTSTANDING;
 assign cmd_read=mode_q==0 || (mode_q==2 && !issued[0]);
 assign cmd_addr=base_q+(index<<2)+((mode_q==2 && issued[0]) ? 32'h4000 : 0);
 assign cmd_wdata=32'h13579bdf ^ index;
 assign rsp_ready=active;
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n)begin active<=0;done<=0;error<=0;result<=0;cycles<=0;issued<=0;received<=0;mode_q<=0;base_q<=0;total<=0;end
  else begin
   done<=0;
   if(start)begin
    mode_q<=mode;base_q<=base;total<=mode==2 ? words<<1 : words;
    issued<=0;received<=0;result<=0;cycles<=0;error<=0;active<=words!=0;
    if(words==0)done<=1;
   end else if(active)begin
    cycles<=cycles+1;
    if(issue)issued<=issued+1;
    if(retire)begin
     received<=received+1;error<=error|rsp_err;
     if(mode_q==0 || (mode_q==2 && !received[0]))result<=result+rsp_rdata;
     if(received+1==total)begin active<=0;done<=1;end
    end
   end
  end
 end
`ifndef SYNTHESIS
 always @(posedge clk)if(rst_n)begin
  if(start && active)$fatal(1,"PROBE_RESTART_ACTIVE");
  if(retire && received>=issued && !issue)$fatal(1,"PROBE_UNOWNED_RESPONSE");
  if(issued-received>MAX_OUTSTANDING)$fatal(1,"PROBE_CREDIT_OVERFLOW");
 end
`endif
endmodule
