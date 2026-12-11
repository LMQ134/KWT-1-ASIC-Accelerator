`timescale 1ns/1ps
module tb_probe;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,v=0,rr=0;reg [31:0] inst=0,a=0,b=0;
 wire ready,rv,err,active,hold_mem;wire [31:0] rdata,addr,wd;wire read_cmd,cv,sready;wire [1:0] size;
 reg cr=0,svalid=0,serr=0;reg [31:0] sd=0;
 nice32_top #(.ENABLE_DMA(0)) dut(clk,rst_n,active,hold_mem,v,ready,inst,a,b,rv,rr,rdata,err,cv,cr,addr,read_cmd,wd,size,svalid,sready,sd,serr);
 reg [31:0] mem[0:8191],qdata[0:4095];reg qerr[0:4095];
 integer head=0,tail=0,cycles=0,accepted=0,replied=0,fault=-1,seed=223;
 integer i,j;reg [31:0] expect_sum,held;
 always @(negedge clk)begin
  if(!rst_n)begin cr=0;svalid=0;head=0;tail=0;end
  else begin
   cr=($random(seed)&3)!=0;
   svalid=head<tail && (($random(seed)&3)!=0);
   if(head<tail)begin sd=qdata[head];serr=qerr[head];end
  end
 end
 always @(posedge clk)if(rst_n)begin
  cycles=cycles+1;
  if(cv && cr)begin
   if(addr[1:0]!=0 || addr>=32768)$fatal(1,"PROBE_BAD_ADDRESS");
   qdata[tail]=read_cmd ? mem[addr>>2] : 0;qerr[tail]=(accepted==fault);
   if(!read_cmd)mem[addr>>2]=wd;
   tail=tail+1;accepted=accepted+1;
  end
  if(svalid && sready)begin head=head+1;replied=replied+1;end
  if(cycles>30000)$fatal(1,"PROBE_TIMEOUT");
 end
 task command(input integer op,input integer n,input integer error_expected);
 begin
  @(negedge clk);inst=(op<<25)|(7<<12)|32'h7b;a=0;b=n;v=1;
  do @(posedge clk);while(!ready);
  @(negedge clk);v=0;
  wait(rv);held=rdata;
  repeat(5)begin @(negedge clk);if(!rv || rdata!==held || err!==error_expected[0])$fatal(1,"NICE_RESPONSE_CHANGED");end
  rr=1;@(posedge clk);@(negedge clk);rr=0;
 end endtask
 initial begin
  for(i=0;i<8192;i=i+1)mem[i]=32'h12340000+i*19;
  repeat(4)@(negedge clk);rst_n=1;
  expect_sum=0;for(i=0;i<17;i=i+1)expect_sum=expect_sum+mem[i];
  command(3,17,0);if(held!==expect_sum)$fatal(1,"READ_SUM");
  command(4,33,0);for(i=0;i<33;i=i+1)if(mem[i]!== (32'h13579bdf^i))$fatal(1,"WRITE_DATA");
  command(5,31,0);for(i=0;i<31;i=i+1)if(mem[4096+i]!== (32'h13579bdf^i))$fatal(1,"MIXED_DATA");
  j=accepted;command(3,0,0);if(held!=0 || accepted!=j)$fatal(1,"ZERO_LENGTH");
  fault=accepted+5;command(3,21,1);fault=-1;
  command(3,1024,0);if(accepted!=replied)$fatal(1,"UNDRAINED_REQUESTS");
  $display("NICE_PROBE_UNIT_PASS requests=%0d cycles=%0d",accepted,cycles);$finish;
 end
endmodule
