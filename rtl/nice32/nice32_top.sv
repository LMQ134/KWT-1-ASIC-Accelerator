module nice32_top #(parameter ENABLE_DMA=1)(
 input wire nice_clk,nice_rst_n,output wire nice_active,nice_mem_holdup,
 input wire nice_req_valid,output wire nice_req_ready,
 input wire [31:0] nice_req_inst,nice_req_rs1,nice_req_rs2,
 output wire nice_rsp_valid,input wire nice_rsp_ready,
 output wire [31:0] nice_rsp_rdat,output wire nice_rsp_err,
 output wire nice_icb_cmd_valid,input wire nice_icb_cmd_ready,
 output wire [31:0] nice_icb_cmd_addr,output wire nice_icb_cmd_read,
 output wire [31:0] nice_icb_cmd_wdata,output wire [1:0] nice_icb_cmd_size,
 input wire nice_icb_rsp_valid,output wire nice_icb_rsp_ready,
 input wire [31:0] nice_icb_rsp_rdata,input wire nice_icb_rsp_err
);
 localparam IDLE=0,PROBE=1,RESP=2,RUN=3;
 reg [1:0] state;reg [31:0] rsp_data;reg rsp_error;
 reg [31:0] x_base,w_base,b_base,y_base;
 wire [6:0] op=nice_req_inst[31:25];
 wire accepted=nice_req_valid && nice_req_ready;
 wire legal=nice_req_inst[6:0]==7'h7b && nice_req_inst[14:12]==7;
 wire probe_start=accepted && legal && op>=3 && op<=5;
 wire probe_done,probe_error;wire [31:0] probe_result,probe_cycles;
 wire pcv,pcr,psr;wire [31:0] pca,pcd;
 wire dcv,dcr,dsr,ddone,derr;wire [31:0] dca,dcd,dcycles,ccycles;
 wire dma_start=accepted && legal && op==2 && ENABLE_DMA && nice_req_rs1<=31 && (x_base[1:0]|w_base[1:0]|b_base[1:0]|y_base[1:0])==0;
 assign nice_req_ready=state==IDLE;
 assign nice_rsp_valid=state==RESP;
 assign nice_rsp_rdat=rsp_data;assign nice_rsp_err=rsp_error;
 assign nice_active=state!=IDLE || nice_req_valid;
 assign nice_mem_holdup=state==PROBE || state==RUN;
 assign nice_icb_cmd_size=2;
 assign nice_icb_cmd_valid=state==RUN ? dcv : state==PROBE && pcv;
 assign nice_icb_cmd_addr=state==RUN ? dca : pca;
 assign nice_icb_cmd_read=state==RUN ? dcr : pcr;
 assign nice_icb_cmd_wdata=state==RUN ? dcd : pcd;
 assign nice_icb_rsp_ready=state==RUN ? dsr : state==PROBE && psr;
 nice_mem_probe probe(nice_clk,nice_rst_n,probe_start,op[1:0]-2'd3,nice_req_rs1,nice_req_rs2,
  probe_done,probe_error,probe_result,probe_cycles,
  pcv,nice_icb_cmd_ready && state==PROBE,pca,pcr,pcd,
  nice_icb_rsp_valid && state==PROBE,psr,nice_icb_rsp_rdata,nice_icb_rsp_err);
 generate if(ENABLE_DMA)begin:dma_engine
  ffn_dma32 dma(nice_clk,nice_rst_n,dma_start,x_base,w_base,b_base,y_base,nice_req_rs1[4:0],
   ddone,derr,dcycles,ccycles,dcv,nice_icb_cmd_ready && state==RUN,dca,dcr,dcd,
   nice_icb_rsp_valid && state==RUN,dsr,nice_icb_rsp_rdata,nice_icb_rsp_err);
 end else begin
  assign ddone=0;assign derr=0;assign dcycles=0;assign ccycles=0;
  assign dcv=0;assign dca=0;assign dcr=0;assign dcd=0;assign dsr=0;
 end endgenerate
 always @(posedge nice_clk or negedge nice_rst_n) begin
  if(!nice_rst_n)begin state<=IDLE;rsp_data<=0;rsp_error<=0;x_base<=0;w_base<=0;b_base<=0;y_base<=0;end
  else case(state)
   IDLE:if(accepted)begin
    rsp_data<=0;rsp_error<=0;
    if(nice_req_inst[6:0]!=7'h7b || nice_req_inst[14:12]!=7)begin rsp_error<=1;state<=RESP;end
    else if(op==0)begin x_base<=nice_req_rs1;w_base<=nice_req_rs2;state<=RESP;end
    else if(op==1)begin b_base<=nice_req_rs1;y_base<=nice_req_rs2;state<=RESP;end
    else if(op==2 && dma_start)state<=RUN;
    else if(op>=3 && op<=5)state<=PROBE;
    else if(op==6)begin rsp_data<=ccycles;state<=RESP;end
    else if(op==7)begin rsp_data<=dcycles;state<=RESP;end
    else if(op==8)begin rsp_data<=32'h4b575431;state<=RESP;end
    else if(op==9)begin rsp_data<=32'd735;state<=RESP;end
    else begin rsp_error<=1;state<=RESP;end
   end
   PROBE:if(probe_done)begin rsp_data<=probe_result;rsp_error<=probe_error;state<=RESP;end
   RUN:if(ddone)begin rsp_data<=0;rsp_error<=derr;state<=RESP;end
   RESP:if(nice_rsp_ready)state<=IDLE;
  endcase
 end
`ifndef SYNTHESIS
 integer reqs=0,rsps=0,stamp=0,blocked=0,clk_count=0;
 always @(posedge nice_clk)begin
  clk_count<=clk_count+1;
  if(probe_start)begin reqs<=0;rsps<=0;blocked<=0;stamp<=clk_count;end
  else begin
   if(nice_icb_cmd_valid && nice_icb_cmd_ready)reqs<=reqs+1;
   if(nice_icb_rsp_valid && nice_icb_rsp_ready)rsps<=rsps+1;
   if(nice_icb_cmd_valid && !nice_icb_cmd_ready)blocked<=blocked+1;
  end
  if(probe_done)$display("NICE_PROBE requests=%0d responses=%0d cycles=%0d backpressure=%0d error=%0d",reqs,rsps,probe_cycles,blocked,probe_error);
 end
`endif
endmodule
