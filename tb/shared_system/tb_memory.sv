`timescale 1ns/1ps
module tb_memory;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,v=0,rd=0,rr=0;reg [31:0] addr=0,wd=0;reg [3:0] mask=15;
 wire cr,rv,err;wire [31:0] data;
 shared_sram512_icb dut(clk,rst_n,v,cr,addr,rd,wd,mask,rv,rr,data,err);
 integer g,k;reg [31:0] got;
 task transaction(input [31:0] a,input bit read_cmd,input [31:0] w,input [3:0] wm,input bit expected_error,output [31:0] q);
  reg [32:0] held;
  begin
   @(negedge clk);v=1;addr=a;rd=read_cmd;wd=w;mask=wm;rr=0;
   do @(posedge clk);while(!cr);
   @(negedge clk);v=0;
   wait(rv);@(negedge clk);held={err,data};
   repeat(4)begin @(posedge clk);if(!rv || {err,data}!==held || cr)$fatal(1,"RESPONSE_NOT_HELD");end
   if(err!==expected_error)$fatal(1,"ERROR_STATUS");
   q=data;@(negedge clk);rr=1;@(posedge clk);@(negedge clk);rr=0;
  end
 endtask
 initial begin
  repeat(4)@(negedge clk);rst_n=1;
  for(g=0;g<32;g=g+1)begin
   transaction(32'ha0000000+g*16384,0,32'h12345600+g,15,0,got);
   transaction(32'ha0000000+g*16384+16380,0,32'hfedcba00+g,15,0,got);
  end
  for(g=0;g<32;g=g+1)begin
   transaction(32'ha0000000+g*16384,1,0,0,0,got);if(got!==32'h12345600+g)$fatal(1,"BANK_START_ALIAS");
   transaction(32'ha0000000+g*16384+16380,1,0,0,0,got);if(got!==32'hfedcba00+g)$fatal(1,"BANK_END_ALIAS");
  end
  transaction(32'ha0000000,0,32'h11223344,15,0,got);
  transaction(32'ha0000000,0,32'haabbccdd,4'b0101,0,got);
  transaction(32'ha0000000,1,0,0,0,got);if(got!==32'h11bb33dd)$fatal(1,"BYTE_MASK");
  transaction(32'ha0000000,0,0,0,0,got);
  transaction(32'ha0000000,1,0,0,0,got);if(got!==32'h11bb33dd)$fatal(1,"ZERO_MASK");
  transaction(32'h90000000,0,0,15,1,got);
  transaction(32'ha0080000,1,0,15,1,got);
  transaction(32'ha0000002,0,0,15,1,got);
  transaction(32'ha0000000,1,0,0,0,got);if(got!==32'h11bb33dd)$fatal(1,"ERROR_CORRUPTED_MEMORY");
  @(negedge clk);v=1;rd=1;addr=32'ha0000000;
  @(posedge clk);@(negedge clk);v=0;rst_n=0;
  repeat(3)@(negedge clk);if(rv)$fatal(1,"STALE_RESET_RESPONSE");rst_n=1;
  transaction(32'ha0000000,1,0,0,0,got);if(got!==32'h11bb33dd)$fatal(1,"RESET_MEMORY_LOSS");
  $display("SHARED_MEMORY_UNIT_PASS banks=32 boundaries=64 byte_mask=PASS errors=PASS reset=PASS response_stall=PASS");$finish;
 end
 initial begin #1000000;$fatal(1,"UNIT_TIMEOUT");end
endmodule
