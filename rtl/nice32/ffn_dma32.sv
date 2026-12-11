// Hardware memory-to-local-SRAM streaming. See ../DESIGN.md.
module ffn_dma32(
 input wire clk,rst_n,start,input wire [31:0] x_base,w_base,b_base,y_base,input wire [4:0] shift,
 output reg done,error,output reg [31:0] cycles,output wire [31:0] core_cycles,
 output wire cmd_valid,input wire cmd_ready,output wire [31:0] cmd_addr,
 output wire cmd_read,output wire [31:0] cmd_wdata,
 input wire rsp_valid,output wire rsp_ready,input wire [31:0] rsp_rdata,input wire rsp_err
);
 localparam IDLE=0,CLEAR=1,XIN=2,BIN=3,W0=4,SHIFT=5,LAUNCH=6,WREST=7,YOUT=8;
 reg [3:0] phase;
 reg [31:0] xq,wq,bq,yq;reg [4:0] sq;
 reg [14:0] mi,mr,li,lr;
 reg [31:0] fifo[0:3];reg ctrl_sent;
 wire input_phase=phase==XIN || phase==BIN || phase==W0 || phase==WREST;
 wire output_phase=phase==YOUT;
 wire ctrl_phase=phase==CLEAR || phase==SHIFT || phase==LAUNCH;
 wire [14:0] limit=phase==XIN ? 15'd3168 : phase==BIN ? 15'd256 : phase==W0 ? 15'd1024 : phase==WREST ? 15'd7168 : 15'd12672;
 wire [2:0] mg=(mi>>10)+(phase==WREST ? 3'd1 : 3'd0);
 wire [2:0] lg=(li>>10)+(phase==WREST ? 3'd1 : 3'd0);
 wire [31:0] mwoff=({26'd0,mi[9:4]}<<9)+({29'd0,mg}<<6)+({28'd0,mi[3:0]}<<2);
 wire [31:0] lwoff=({26'd0,li[9:4]}<<9)+({29'd0,lg}<<6)+({28'd0,li[3:0]}<<2);
 // Output vector/row/group counters avoid division/modulo in synthesized RTL.
 reg [6:0] y_row;reg [2:0] y_group;reg [3:0] y_pair;
 wire [31:0] yoff=({25'd0,y_row}<<9)+({29'd0,y_group}<<6)+({28'd0,y_pair}<<2);
 assign cmd_valid=input_phase ? (mi<limit && mi-li<4) : output_phase && mi<mr;
 assign cmd_read=input_phase;
 assign cmd_addr=input_phase ? (phase==XIN ? xq+({17'd0,mi}<<2) : phase==BIN ? bq+({17'd0,mi}<<2) : wq+mwoff) : yq+yoff;
 assign cmd_wdata=fifo[mi[1:0]];
 assign rsp_ready=input_phase || output_phase;
 wire mfire=cmd_valid && cmd_ready,mret=rsp_valid && rsp_ready;
 wire lv,lready,lread,lrv,lerr;wire [31:0] la,ld,lrd;
 wire [9:0] vectors;wire cbusy,cdone,cerror;
 assign lv=input_phase ? li<mr : output_phase ? (li<15'd12672 && {1'b0,li}<({6'd0,vectors}<<4) && li-mi<4) : ctrl_phase && !ctrl_sent;
 assign lread=output_phase;
 assign la=input_phase ? (phase==XIN ? 32'h10000+({17'd0,li}<<2) : phase==BIN ? 32'h30000+({17'd0,li}<<2) : 32'h20000+lwoff) : output_phase ? 32'h40000+({17'd0,li}<<2) : phase==CLEAR ? 4 : phase==SHIFT ? 8 : 0;
 assign ld=input_phase ? fifo[li[1:0]] : phase==CLEAR ? 6 : phase==SHIFT ? {27'd0,sq} : 1;
 wire lfire=lv && lready;
 ffn_icb_nice #(.LANES(32),.PAIR(1),.WSTREAM(1),.WDBUF(0),.MEM_ARB(1),.INPUT_PIPE(1)) local_engine(
 .clk(clk),.rst_n(rst_n),.cmd_valid(lv),.cmd_ready(lready),.cmd_addr(la),.cmd_read(lread),.cmd_wdata(ld),.cmd_wmask(4'hf),
 .rsp_valid(lrv),.rsp_ready(1'b1),.rsp_rdata(lrd),.rsp_err(lerr),.irq(),
 .stream_vectors(vectors),.engine_busy(cbusy),.engine_done(cdone),.engine_error(cerror),.engine_cycles(core_cycles));
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin phase<=IDLE;done<=0;error<=0;cycles<=0;mi<=0;mr<=0;li<=0;lr<=0;ctrl_sent<=0;xq<=0;wq<=0;bq<=0;yq<=0;sq<=0;y_row<=0;y_group<=0;y_pair<=0;end
  else begin
   done<=0;
   if(start)begin
    phase<=CLEAR;error<=0;cycles<=0;xq<=x_base;wq<=w_base;bq<=b_base;yq<=y_base;sq<=shift;
    mi<=0;mr<=0;li<=0;lr<=0;ctrl_sent<=0;y_row<=0;y_group<=0;y_pair<=0;
   end else if(phase!=IDLE)begin
    cycles<=cycles+1;
    if(mfire)begin
     mi<=mi+1;
     if(output_phase)begin
      y_pair<=y_pair+1;
      if(y_pair==15)begin y_row<=y_row==98 ? 0 : y_row+1;if(y_row==98)y_group<=y_group+1;end
     end
    end
    if(mret)begin
     error<=error|rsp_err; // Responses cannot be canceled, drain before completion.
     if(input_phase)begin fifo[mr[1:0]]<=rsp_rdata;mr<=mr+1;end
     else lr<=lr+1;
    end
    if(lfire)begin
     if(ctrl_phase)ctrl_sent<=1;
     else li<=li+1;
    end
    if(lrv)begin
     if(lerr)error<=1;
     if(ctrl_phase)begin
      ctrl_sent<=0;mi<=0;mr<=0;li<=0;lr<=0;
      case(phase)CLEAR:phase<=XIN;SHIFT:phase<=LAUNCH;LAUNCH:phase<=WREST;endcase
     end else if(input_phase)lr<=lr+1;
     else if(output_phase)begin fifo[mr[1:0]]<=lrd;mr<=mr+1;end
    end
    if(input_phase && lr==limit)begin
     mi<=0;mr<=0;li<=0;lr<=0;
     case(phase)XIN:phase<=BIN;BIN:phase<=W0;W0:phase<=SHIFT;WREST:phase<=YOUT;endcase
    end
    if(output_phase && lr==15'd12672)begin phase<=IDLE;done<=1;error<=error|cerror;end
   end
  end
 end
`ifndef SYNTHESIS
 integer mreads=0,mwrites=0,lx=0,lw=0,lb=0,ly=0;
 always @(posedge clk)if(rst_n)begin
  if(start)begin mreads<=0;mwrites<=0;lx<=0;lw<=0;lb<=0;ly<=0;end
  else begin
   if(mfire)begin if(cmd_read)mreads<=mreads+1;else mwrites<=mwrites+1;end
   if(lfire && input_phase)begin if(phase==XIN)lx<=lx+1;else if(phase==BIN)lb<=lb+1;else lw<=lw+1;end
   if(lfire && output_phase)ly<=ly+1;
  end
  if(input_phase && (mi-li>4 || mr>mi || li>mr))$fatal(1,"DMA_INPUT_CREDIT");
  if(output_phase && (li-mi>4 || mr>li || mi>mr || lr>mi))$fatal(1,"DMA_OUTPUT_CREDIT");
  if(done)begin
   if(cbusy || !cdone)$fatal(1,"DMA_EARLY_DONE");
   $display("NICE_TASK reads=%0d writes=%0d X=%0d W=%0d B=%0d Y=%0d cycles=%0d core=%0d error=%0d",mreads,mwrites,lx,lw,lb,ly,cycles,core_cycles,error);
  end
 end
`endif
endmodule
