`timescale 1ns/1ps
// Ordered response scoreboard: checks returned data, errors and stalled payloads.
// The former burst test checked final SRAM contents, not every read response.
module tb_stream;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,cv=0,rd=0,rr=1;
 reg [31:0] addr=0,wd=0;reg [3:0] mask=15;
 wire cr,rv,err;wire [31:0] data;
 shared_sram512_icb dut(clk,rst_n,cv,cr,addr,rd,wd,mask,rv,rr,data,err);
 reg [31:0] reference[0:255],expected[0:4095];
 reg expected_error[0:4095];
 integer issued=0,retired=0,cc=0,i,j,idx,seed=81617;
 integer burst_start=0,burst_end=0;
 reg stall_mode=0,held=0;reg [32:0] held_payload;
 reg [31:0] next_data;reg next_error;
 wire address_ok=addr>=32'ha0000000 && addr<32'ha0080000 && addr[1:0]==0;
 function [31:0] location(input integer n);
  location=32'ha0000000+(n/8)*16384+((n%8)<4 ? (n%4)*4:16368+(n%4)*4);
 endfunction
 always @(negedge clk)begin
  // Deterministic abrupt pauses as well as random stalls.
  rr= !stall_mode || ((cc%13)<2 ? 1'b1:(cc%13)<5 ? 1'b0:($random(seed)&1));
 end
 always @(posedge clk)begin
  cc=cc+1;
  if(!rst_n)begin held=0;issued=0;retired=0;end
  else begin
   if(held && (!rv || {err,data}!==held_payload))$fatal(1,"STREAM_RESPONSE_NOT_HELD");
   held=rv && !rr;held_payload={err,data};
   if(cv && cr)begin
    idx=((addr-32'ha0000000)>>14)*8+((addr[13:2]>=4092)?4:0)+addr[3:2];
    next_error=!address_ok;
    next_data=0;
    if(address_ok)begin
     if(rd)next_data=reference[idx];
     else for(j=0;j<4;j=j+1)if(mask[j])reference[idx][j*8+:8]=wd[j*8+:8];
    end
    expected[issued]=next_data;expected_error[issued]=next_error;issued=issued+1;
   end
   if(rv && rr)begin
    if(retired>=issued)$fatal(1,"UNSOLICITED_RESPONSE");
    if({err,data}!=={expected_error[retired],expected[retired]})
     $fatal(1,"STREAM_RESPONSE_MISMATCH item=%0d got=%b_%h expected=%b_%h",retired,err,data,expected_error[retired],expected[retired]);
    retired=retired+1;
   end
  end
 end
 task send(input [31:0] a,input bit r,input [31:0] d,input [3:0] m);
  begin
   @(negedge clk);cv=1;addr=a;rd=r;wd=d;mask=m;
   do @(posedge clk);while(!cr);
  end
 endtask
 initial begin
  for(i=0;i<256;i=i+1)reference[i]=0;
  repeat(4)@(negedge clk);rst_n=1;
  burst_start=cc;
  for(i=0;i<256;i=i+1)send(location(i),0,32'hcf000000+i,15);
  for(i=0;i<256;i=i+1)send(location(i),1,0,0);
  @(negedge clk);cv=0;wait(retired==issued);@(negedge clk);burst_end=cc;
  $display("STREAM_NO_STALL commands=512 cycles=%0d",burst_end-burst_start);
  stall_mode=1;
  for(i=0;i<2048;i=i+1)begin
   if(i%29==0)send(32'h90000000,1,0,0);
   else if(i%31==0)send(32'ha0000002,0,32'hdeadbeef,15);
   else send(location(($random(seed)&255)),(i%3)!=0,$random(seed),$random(seed));
  end
  @(negedge clk);cv=0;wait(retired==issued);@(negedge clk);stall_mode=0;
  for(i=0;i<256;i=i+1)send(location(i),1,0,0);
  @(negedge clk);cv=0;wait(retired==issued);@(negedge clk);
  $display("SHARED_STREAM_PASS commands=%0d responses=%0d banks=32 byte_masks=PASS errors=PASS response_hold=PASS",issued,retired);
  $finish;
 end
 initial begin #1000000;$fatal(1,"STREAM_TIMEOUT");end
endmodule
