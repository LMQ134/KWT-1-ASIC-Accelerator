`timescale 1ns/1ps
// Local subsystem test only: loader/control are bus drivers, not an E203 CPU.
module tb_full;
 reg clk=0;always #3.333 clk=~clk;
 reg rst_n=0,nv=0,nrr=0;reg [31:0] inst=0,a=0,b=0;
 wire nr,nrv,ne,act,hold_mem;wire [31:0] nd,da,dw;wire dr,dcv,dcr,dsr,dsv,de;wire [31:0] dd;wire [1:0] size;
 nice32_top engine(clk,rst_n,act,hold_mem,nv,nr,inst,a,b,nrv,nrr,nd,ne,dcv,dcr,da,dr,dw,size,dsv,dsr,dd,de);
 reg mode=0,lv=0,lr=0,lrr=0;reg [31:0] la=0,lw=0;
 wire cr,sv,se;wire [31:0] sd;
 reg allow=1;integer stall=0,seed=191,cc=0,begin_cc,loaded_cc,i,t,task_count=1;
 wire sr=mode ? dsr&&allow : lrr;
 assign dcr=mode&&cr;assign dsv=mode&&sv&&allow;assign dd=sd;assign de=se;
 shared_sram512_icb memory(clk,rst_n,mode?dcv:lv,cr,mode?da:la,mode?dr:lr,mode?dw:lw,4'hf,sv,sr,sd,se);
 reg [15:0] xv[0:6335],wv[0:16383],yv[0:25343];reg [31:0] bv[0:255],sh[0:0],got;
 string prefix,filebase;
 always @(negedge clk)allow=(!stall || (($random(seed)&3)!=0));
 always @(posedge clk)begin cc<=cc+1;if(cc%10000==0)begin $display("LOCAL_PROGRESS cycles=%0d loader=%0d phase=%0d",cc,!mode,engine.dma_engine.dma.phase);$fflush();end if(cc>4000000)$fatal(1,"FULL_TIMEOUT");end
 task bus(input [31:0] addr,input bit rd,input [31:0] data,output [31:0] q);
 begin
  @(negedge clk);lv=1;la=addr;lr=rd;lw=data;lrr=0;
  do @(posedge clk);while(!cr);
  @(negedge clk);lv=0;lrr=1;
  do @(posedge clk);while(!sv);
  if(se)$fatal(1,"LOADER_ERROR");q=sd;
  @(negedge clk);lrr=0;
 end endtask
 task command(input integer op,input [31:0] rs1,input [31:0] rs2);
 begin
  @(negedge clk);inst=(op<<25)|(7<<12)|32'h7b;a=rs1;b=rs2;nv=1;
  do @(posedge clk);while(!nr);
  @(negedge clk);nv=0;nrr=1;
  do @(posedge clk);while(!nrv);
  if(ne)$fatal(1,"NICE_ERROR");
  @(negedge clk);nrr=0;
 end endtask
 initial begin
  if(!$value$plusargs("VECTORS=%s",prefix))$fatal(1,"Missing vectors");
  if(!$value$plusargs("COUNT=%d",task_count))task_count=1;
  if(!$value$plusargs("STALL=%d",stall))stall=0;
  repeat(4)@(negedge clk);rst_n=1;
  for(t=0;t<task_count;t=t+1)begin
   filebase=$sformatf("%s/%0d",prefix,t);
   $readmemh({filebase,"_x.hex"},xv);$readmemh({filebase,"_w.hex"},wv);$readmemh({filebase,"_b.hex"},bv);$readmemh({filebase,"_y.hex"},yv);$readmemh({filebase,"_shift.hex"},sh);
   mode=0;begin_cc=cc;
   for(i=0;i<3168;i=i+1)bus(32'ha0000000+4*i,0,{xv[2*i+1],xv[2*i]},got);
   for(i=0;i<8192;i=i+1)bus(32'ha0004000+4*i,0,{wv[2*i+1],wv[2*i]},got);
   for(i=0;i<256;i=i+1)bus(32'ha000c000+4*i,0,bv[i],got);
   loaded_cc=cc;mode=1;
   command(0,32'ha0000000,32'ha0004000);command(1,32'ha000c000,32'ha0010000);command(2,sh[0],0);
   $display("SHARED_SUBSYSTEM_WINDOW task=%0d total=%0d load=%0d run=%0d",t,cc-begin_cc,loaded_cc-begin_cc,cc-loaded_cc);
   mode=0;
   for(i=0;i<12672;i=i+1)begin
    bus(32'ha0010000+4*i,1,0,got);
    if(got!=={yv[2*i+1],yv[2*i]})$fatal(1,"FULL_MISMATCH task=%0d word=%0d got=%h expected=%h",t,i,got,{yv[2*i+1],yv[2*i]});
   end
   $display("SHARED_SUBSYSTEM_TASK_PASS task=%0d outputs=25344",t);$fflush();
  end
  $display("SHARED_SUBSYSTEM_ALL_PASS tasks=%0d stall=%0d",task_count,stall);$finish;
 end
endmodule
