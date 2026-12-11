`timescale 1ns/1ps
module tb_task;
 reg clk=0;always #3.333 clk=~clk;
 reg rst_n=0,v=0,rr=0;reg [31:0] inst=0,a=0,b=0;
 wire ready,rv,err,active,hold_mem;wire [31:0] rdata,addr,wd;wire read_cmd,cv,sready;wire [1:0] size;
 reg cr=0,svalid=0,serr=0;reg [31:0] sd=0;
 nice32_top dut(clk,rst_n,active,hold_mem,v,ready,inst,a,b,rv,rr,rdata,err,cv,cr,addr,read_cmd,wd,size,svalid,sready,sd,serr);
 reg [31:0] mem[0:131071];reg [15:0] xv[0:6335],wv[0:16383],yv[0:25343];reg [31:0] bv[0:255],sh[0:0];
 integer i,task_id,cyc=0,begin_cycle,reads=0,writes=0,errors,seed=194,stall,count=1,reset_mode=0,fault=0;
 string prefix,filebase;
`ifndef NICE_MAPPED
 integer phase_cycles[0:8],phase_i;
 initial for(phase_i=0;phase_i<9;phase_i=phase_i+1)phase_cycles[phase_i]=0;
 always @(posedge clk)if(rst_n && dut.dma_engine.dma.phase!=0)
  phase_cycles[dut.dma_engine.dma.phase]=phase_cycles[dut.dma_engine.dma.phase]+1;
 final for(phase_i=0;phase_i<9;phase_i=phase_i+1)$display("NICE_PHASE phase=%0d cycles=%0d",phase_i,phase_cycles[phase_i]);
`endif
 reg was_blocked=0;reg [66:0] held_cmd;
 always @(posedge clk)begin
  if(!rst_n)was_blocked<=0;
  else begin
   if(was_blocked && (!cv || {addr,read_cmd,wd,size}!==held_cmd))$fatal(1,"DMA_COMMAND_CHANGED_UNDER_BACKPRESSURE");
   was_blocked<=cv && !cr;held_cmd<={addr,read_cmd,wd,size};
  end
 end
 always @(negedge clk)if(rst_n)cr=(!svalid||sready) && (!stall || (($random(seed)&3)!=0));
 always @(posedge clk)begin
  if(!rst_n)svalid<=0;
  else begin
   cyc<=cyc+1;
   if(svalid && sready)svalid<=0;
   if(cv && cr)begin
    if(addr>=524288 || addr[1:0]!=0)$fatal(1,"DMA_SYSTEM_ADDRESS");
    svalid<=1;serr<=fault && reads+writes==50;sd<=read_cmd ? mem[addr>>2] : 0;
    if(read_cmd)reads<=reads+1;else begin writes<=writes+1;mem[addr>>2]<=wd;end
   end
   if(cyc>3000000)$fatal(1,"DMA_TASK_TIMEOUT phase=%0d mi=%0d mr=%0d li=%0d lr=%0d",dut.dma_engine.dma.phase,dut.dma_engine.dma.mi,dut.dma_engine.dma.mr,dut.dma_engine.dma.li,dut.dma_engine.dma.lr);
  end
 end
 task command(input integer op,input [31:0] rs1,input [31:0] rs2);
 begin
  @(negedge clk);inst=(op<<25)|(7<<12)|32'h7b;a=rs1;b=rs2;v=1;
  do @(posedge clk);while(!ready);
  @(negedge clk);v=0;rr=1;
  do @(posedge clk);while(!rv);
  if(err !== (fault!=0 && op==2))$fatal(1,"NICE_COMMAND_ERROR op=%0d expected=%0d actual=%0d",op,fault!=0 && op==2,err);
  @(negedge clk);rr=0;
 end endtask
 initial begin
  if(!$value$plusargs("VECTORS=%s",prefix))prefix="build/real_validation";
  if(!$value$plusargs("COUNT=%d",count))count=1;
  if(!$value$plusargs("STALL=%d",stall))stall=0;
  if(!$value$plusargs("RESET=%d",reset_mode))reset_mode=0;
  if(!$value$plusargs("ERROR=%d",fault))fault=0;
  repeat(4)@(negedge clk);rst_n=1;
  for(task_id=0;task_id<count;task_id=task_id+1)begin
   filebase=$sformatf("%s/%0d",prefix,task_id);
   $readmemh({filebase,"_x.hex"},xv);$readmemh({filebase,"_w.hex"},wv);$readmemh({filebase,"_b.hex"},bv);$readmemh({filebase,"_y.hex"},yv);$readmemh({filebase,"_shift.hex"},sh);
   for(i=0;i<3168;i=i+1)mem[i]={xv[2*i+1],xv[2*i]};
   for(i=0;i<8192;i=i+1)mem[16384+i]={wv[2*i+1],wv[2*i]};
   for(i=0;i<256;i=i+1)mem[32768+i]=bv[i];
   for(i=0;i<12672;i=i+1)mem[49152+i]=32'hdeadbeef;
   if(reset_mode!=0 && task_id==0)begin
    command(0,0,32'h10000);command(1,32'h20000,32'h30000);
    @(negedge clk);inst=(2<<25)|(7<<12)|32'h7b;a=sh[0];b=0;v=1;
    do @(posedge clk);while(!ready);
    @(negedge clk);v=0;
    if(reset_mode==1)repeat(100)@(negedge clk);
    else wait(dut.dma_engine.dma.phase==8 && dut.dma_engine.dma.mi>32);
    @(negedge clk);rst_n=0;rr=0;repeat(4)@(negedge clk);rst_n=1;
    $display("NICE_ACTIVE_RESET mode=%0d",reset_mode);
   end
   reads=0;writes=0;begin_cycle=cyc;
   command(0,0,32'h10000);command(1,32'h20000,32'h30000);command(2,sh[0],0);
   errors=0;
   for(i=0;i<25344;i=i+1)if(((mem[49152+i/2]>>((i%2)*16))&65535)!=={16'd0,yv[i]})begin
    if(errors<4)$display("BAD output=%0d got=%h expected=%h",i,mem[49152+i/2],yv[i]);errors=errors+1;
   end
   if(errors || reads!=11616 || writes!=12672)$fatal(1,"DMA_COMPARE errors=%0d reads=%0d writes=%0d",errors,reads,writes);
   $display("NICE_TASK_PASS task=%0d cycles=%0d outputs=25344 reads=%0d writes=%0d",task_id,cyc-begin_cycle,reads,writes);
  end
  $display("NICE_ALL_PASS tasks=%0d",count);$finish;
 end
endmodule
