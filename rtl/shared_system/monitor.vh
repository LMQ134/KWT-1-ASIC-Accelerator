// Observe the existing System Bus, never write SRAM through a testbench port.
`define SH u_e203_soc_top
`define ACC `CPU_TOP.u_e203_cpu.u_e203_nice_core.u_accel
reg [15:0] expected[0:25343];
reg [31:0] captured[0:12671];
reg [12671:0] seen;
string expected_path;
integer cc=0,start_cc=-1,end_cc=-1,loads=0,reads_shared=0,outputs=0,acks_y=0;
reg pending_y=0;
integer j,errors,word_index;
initial begin
 seen=0;
 if(!$value$plusargs("EXPECTED=%s",expected_path))$fatal(1,"Missing EXPECTED");
 $readmemh(expected_path,expected);
end
always @(posedge `SH.shared_bus_clk)begin
 if(!`SH.shared_bus_rst_n)begin cc<=0;start_cc<=-1;end_cc<=-1;loads<=0;reads_shared<=0;outputs<=0;acks_y<=0;pending_y<=0;seen<=0;end
 else begin
  cc<=cc+1;
  if(`SH.sysmem_icb_cmd_valid && `SH.sysmem_icb_cmd_ready)begin
   if(`SH.sysmem_icb_cmd_addr<32'ha0000000 || `SH.sysmem_icb_cmd_addr>=32'ha0080000)$fatal(1,"NOT_SHARED_ADDRESS");
   pending_y<=!`SH.sysmem_icb_cmd_read && `SH.sysmem_icb_cmd_addr>=32'ha0010000 && `SH.sysmem_icb_cmd_addr<32'ha001c600;
   if(!`SH.sysmem_icb_cmd_read)begin
    if(start_cc<0)start_cc<=cc;
    if(`SH.sysmem_icb_cmd_wmask!=15)$fatal(1,"PARTIAL_TASK_WORD");
    if(`SH.sysmem_icb_cmd_addr>=32'ha0010000 && `SH.sysmem_icb_cmd_addr<32'ha001c600)begin
     word_index=(`SH.sysmem_icb_cmd_addr-32'ha0010000)/4;
     if(seen[word_index])$fatal(1,"DUPLICATE_OUTPUT_ADDRESS");
     seen[word_index]<=1;captured[word_index]<=`SH.sysmem_icb_cmd_wdata;outputs<=outputs+1;
    end else loads<=loads+1;
   end else if(end_cc<0)reads_shared<=reads_shared+1;
  end
  if(`SH.sysmem_icb_rsp_valid && `SH.sysmem_icb_rsp_ready)begin
   if(`SH.sysmem_icb_rsp_err)$fatal(1,"SHARED_BUS_ERROR");
   if(pending_y)begin
    acks_y<=acks_y+1;
    if(acks_y==12671)end_cc<=cc;
   end
   pending_y<=0;
  end
  if(cc>12000000)$fatal(1,"SHARED_TASK_TIMEOUT");
 end
end
// Assert accelerator address provenance directly at the NICE memory interface.
always @(posedge `SH.shared_bus_clk)if(`SH.shared_bus_rst_n)begin
 if(`ACC.nice_icb_cmd_valid && `ACC.nice_icb_cmd_ready)begin
  if(`ACC.nice_icb_cmd_addr<32'ha0000000 || `ACC.nice_icb_cmd_addr>=32'ha0080000)$fatal(1,"ACCELERATOR_TCM_OR_BYPASS_ADDRESS");
 end
end
final begin
 for(j=0;j<12;j=j+1)begin
  if(j%2==0)$display("CPU_REPORT index=%0d value=%08h",j,`ITCM.mem_r[32256+j/2][31:0]);
  else $display("CPU_REPORT index=%0d value=%08h",j,`ITCM.mem_r[32256+j/2][63:32]);
 end
 errors=0;
 for(j=0;j<12672;j=j+1)
  if(!seen[j] || captured[j]!=={expected[2*j+1],expected[2*j]})errors=errors+1;
 $display("SHARED_COMPARE outputs=%0d mismatches=%0d load_writes=%0d reads=%0d write_acks=%0d window_cycles=%0d",outputs,errors,loads,reads_shared,acks_y,end_cc-start_cc+1);
end
