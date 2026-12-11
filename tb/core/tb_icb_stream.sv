`timescale 1ns/1ps
module tb_icb_stream #(parameter FAST_BUS=1, parameter LANES=4);
 reg clk=0; always #3.333333 clk=~clk;
 reg rst_n=0,valid=0,rd=0,rsp_ready=0;
 reg [31:0] addr=0,wdata=0;
 reg [3:0] mask=15;
 wire ready,rsp_valid,err,irq;
 wire [31:0] rdata;
 ffn_icb #(.FAST_BUS(FAST_BUS),.LANES(LANES)) dut(clk,rst_n,valid,ready,addr,rd,wdata,mask,rsp_valid,rsp_ready,rdata,err,irq);
 reg [31:0] addrs[0:8191],data[0:8191],flags[0:8191],expected[0:8191];
 integer count,sent=0,received=0,stall=0;
 reg monitor=0,previous_stall=0;
 reg [31:0] previous_data,random_state=32'h20399;
 reg previous_err;
 longint cycle=0,first_cycle=0,elapsed;
 always @(posedge clk) begin
   cycle<=cycle+1;
   if(rst_n && monitor) begin
     if(previous_stall && (!rsp_valid || rdata!==previous_data || err!==previous_err)) $fatal(1,"stalled response changed");
     previous_stall<=rsp_valid && !rsp_ready;
     previous_data<=rdata; previous_err<=err;
     if(valid && ready) begin
       if(sent==0) first_cycle<=cycle;
       sent<=sent+1;
     end
     if(rsp_valid && rsp_ready) begin
       if(received>=sent) $fatal(1,"unsolicited response");
       if(err!==flags[received][5]) $fatal(1,"error mismatch transaction=%0d",received);
       if(flags[received][6] && rdata!==expected[received]) $fatal(1,"data mismatch transaction=%0d addr=%h got=%h expected=%h",received,addrs[received],rdata,expected[received]);
       if(received==count-1) elapsed<=cycle-first_cycle+1;
       received<=received+1;
     end
   end
 end
 initial begin
   if(!$value$plusargs("COUNT=%d",count)) $fatal(1,"missing count");
   if($value$plusargs("STALL=%d",stall)) begin end
   $readmemh("build/bus_addr.hex",addrs,0,count-1);
   $readmemh("build/bus_data.hex",data,0,count-1);
   $readmemh("build/bus_flags.hex",flags,0,count-1);
   $readmemh("build/bus_expected.hex",expected,0,count-1);
   repeat(3) @(negedge clk); rst_n=1; monitor=1;
   while(received<count) begin
     @(negedge clk);
     valid=sent<count;
     if(sent<count) begin addr=addrs[sent]; wdata=data[sent]; mask=flags[sent][3:0]; rd=flags[sent][4]; end
     random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
     rsp_ready=!stall || random_state[2:0]!=0;
   end
   @(negedge clk); valid=0; monitor=0; rsp_ready=0;
   if(!stall && elapsed!==(FAST_BUS ? count+1 : 3*count)) $fatal(1,"unexpected streaming cycles %0d",elapsed);
   $display("PASS stream fast=%0d stall=%0d transactions=%0d cycles=%0d",FAST_BUS,stall,count,elapsed);
   // Reset while an accepted response is stalled, then reject stale response.
   valid=1; rd=1; addr=16; mask=15;
   while(!ready) @(negedge clk);
   @(negedge clk); valid=0;
   while(!rsp_valid) @(negedge clk);
   rst_n=0; repeat(3) @(negedge clk);
   rst_n=1; rsp_ready=1;
   repeat(4) begin @(negedge clk); if(rsp_valid) $fatal(1,"response survived reset"); end
   // Confirm a fresh post-reset request still completes.
   valid=1; rd=1; addr=16;
   while(!ready) @(negedge clk);
   @(negedge clk); valid=0;
   while(!rsp_valid) @(negedge clk);
   if(err || rdata!==32'h4b575431) $fatal(1,"post-reset read failed");
   $display("PASS stream_reset fast=%0d",FAST_BUS); $finish;
 end
 initial begin #2000000; $fatal(1,"stream timeout"); end
endmodule
