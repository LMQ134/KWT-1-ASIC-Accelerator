// E203 ICB slave, one outstanding transaction; byte addresses are local offsets.
module ffn_icb_nice #(parameter CACHE_X=1, parameter DOUBLE_BUFFER=1, parameter TILE_ROWS=4, parameter FAST_BUS=1, parameter LANES=4, parameter PAIR=0, parameter WDBUF=0, parameter WSTREAM=0, parameter MEM_ARB=0, parameter INPUT_PIPE=0) (
 input wire clk,rst_n,
 input wire cmd_valid, output wire cmd_ready,
 input wire [31:0] cmd_addr, input wire cmd_read,
 input wire [31:0] cmd_wdata, input wire [3:0] cmd_wmask,
 output reg rsp_valid, input wire rsp_ready,
 output wire [31:0] rsp_rdata, output reg rsp_err,
 output wire irq, output wire [9:0] stream_vectors, output wire engine_busy,engine_done,engine_error, output wire [31:0] engine_cycles
);
 // PAIR needs the tiled engine: it widens region 1/2 writes and region 4 reads
 // so one 32-bit host word moves two consecutive int16 elements.
 localparam PAIR_EFF=(TILE_ROWS==4) ? PAIR : 0;
 wire busy,core_done;
// rows_done is the core's committed-output-row watermark; region 4 below it may be read while busy
wire [9:0] rows_done_core;
localparam [15:0] Y_WORDS_PER_ROW = PAIR_EFF ? 16'd128 : 16'd256;
// WSTREAM commits Y one column slice at a time, so the watermark counts
// committed vectors (16 host words each) instead of committed rows.
localparam LG=$clog2(LANES), GROUPS=256/LANES;
localparam [15:0] YV_WORDS = WSTREAM ? 16'd16 : Y_WORDS_PER_ROW;
localparam [3:0] GROUPS4 = GROUPS;
 wire [31:0] cycles,mem_rdata;
 wire [31:0] x_reads,w_reads,cache_reads,cache_writes;
 reg done_sticky,error_sticky;
 reg [4:0] shift;
 // W bank pointer. wsel is the bank the host fills and the next launch reads;
 // launch copies it to wbuf_act and flips wsel, so the host's next fill lands
 // in the other bank while the core streams this task's weights.
 reg wsel,wbuf_act;
 // WSTREAM: weight elements committed to the live bank since the last task
 // finished. Slice g is 64 vectors = 64*LANES elements, exactly what the core
 // needs before it may start column slice g.
 reg [14:0] w_elem_cnt;
 wire [4:0] wslice_cnt=w_elem_cnt>>(6+LG);
 wire [3:0] wslice_ready=(wslice_cnt>=GROUPS) ? GROUPS4 : wslice_cnt[3:0];
 reg pending,pending_mem,pending_err;
 reg [31:0] pending_data;
 reg [2:0] region;
 reg [14:0] index;
 reg is_mem,legal;
 reg [31:0] reg_data;
 wire fire=cmd_valid && cmd_ready;
 // ---- pair packing: 4-deep element FIFO feeding the core write port ----
 // A packed host write deposits both halves of cmd_wdata as consecutive element
 // writes. The core accepts exactly one element per cycle, so the FIFO drains
 // 1/cycle while a push inserts 2; with two spare slots the three-cycle host
 // pacing never stalls. Reads and register accesses wait for the FIFO to empty,
 // which also gives launch its read-after-write ordering for free.
 reg [1:0] pw_head;
 reg [2:0] pw_occ;
 reg [2:0] pw_region[0:3];
 reg [14:0] pw_addr[0:3];
 reg [15:0] pw_data[0:3];
 wire pw_push=PAIR_EFF && fire && legal && is_mem && !cmd_read && (region==1 || region==2);
 wire core_hready;
 wire pw_pop=pw_occ!=3'd0 && core_hready;
 wire pw_room=pw_occ<=3'd2;
 wire [1:0] pw_w0=pw_head+pw_occ[1:0];
 wire [1:0] pw_w1=pw_head+pw_occ[1:0]+2'd1;
 wire host_rd=fire && legal && is_mem && cmd_read;
 // region 3 (bias) is inherently 32-bit and bypasses the pair FIFO
 wire direct_wr=fire && legal && is_mem && !cmd_read && !(region==1 || region==2);
 wire pair_wr=PAIR_EFF && is_mem && !cmd_read && (region==1 || region==2) && legal;
 wire [14:0] pair_index={index[13:0],1'b0};
 wire [14:0] lane_index=(region==4) ? pair_index : index;
 wire core_en=PAIR_EFF ? (pw_pop || host_rd || direct_wr) : (fire && legal && is_mem);
 wire core_we=PAIR_EFF ? (pw_pop || direct_wr) : !cmd_read;
 // Present a stalled FIFO head independently of its pop/enable event.
 wire [2:0] core_region=PAIR_EFF ? (pw_occ!=0 ? pw_region[pw_head] : region) : region;
 wire [14:0] core_index=PAIR_EFF ? (pw_occ!=0 ? pw_addr[pw_head] : lane_index) : index;
 wire [31:0] core_wdata=PAIR_EFF ? (pw_occ!=0 ? {16'b0,pw_data[pw_head]} : cmd_wdata) : cmd_wdata;
 assign cmd_ready=rst_n && (!PAIR_EFF || (pair_wr ? pw_room : pw_occ==3'd0))
   && (pair_wr || core_hready)
   && (FAST_BUS ? (!rsp_valid || rsp_ready) : (!pending && !rsp_valid));
 assign irq=done_sticky;
 assign stream_vectors=rows_done_core;assign engine_busy=busy;assign engine_done=done_sticky;assign engine_error=error_sticky;assign engine_cycles=cycles;
 always @* begin
   region=0; index=0; is_mem=0; legal=1; reg_data=0;
   if(cmd_addr>=32'h10000 && cmd_addr<32'h16300) begin region=1; index=(cmd_addr-32'h10000)>>2; is_mem=1; end
   else if(cmd_addr>=32'h20000 && cmd_addr<32'h30000) begin region=2; index=(cmd_addr-32'h20000)>>2; is_mem=1; end
   else if(cmd_addr>=32'h30000 && cmd_addr<32'h30400) begin region=3; index=(cmd_addr-32'h30000)>>2; is_mem=1; end
   else if(cmd_addr>=32'h40000 && cmd_addr<32'h58c00) begin region=4; index=(cmd_addr-32'h40000)>>2; is_mem=1; end
   else case(cmd_addr)
     0: reg_data=0;
     4: reg_data={29'b0,error_sticky,done_sticky,busy};
     8: reg_data={27'b0,shift};
     12: begin reg_data=cycles; if(!cmd_read) legal=0; end
     16: begin reg_data=32'h4b575431; if(!cmd_read) legal=0; end
     20: begin reg_data=x_reads; if(!cmd_read) legal=0; end
     24: begin reg_data=w_reads; if(!cmd_read) legal=0; end
     28: begin reg_data=cache_reads; if(!cmd_read) legal=0; end
     32: begin reg_data=cache_writes; if(!cmd_read) legal=0; end
     36: begin reg_data=1+((CACHE_X || TILE_ROWS==4) ? 2 : 0)+(((CACHE_X || TILE_ROWS==4) && DOUBLE_BUFFER) ? 4 : 0)+(TILE_ROWS==4 ? 8 : 0)+(FAST_BUS ? 16 : 0)+(LANES==8 ? 32 : 0)+(PAIR_EFF ? 64 : 0)+(TILE_ROWS==4 ? 128 : 0)+(WDBUF ? 256 : 0)+(WSTREAM ? 512 : 0); if(!cmd_read) legal=0; end
    40: begin reg_data={22'b0,rows_done_core}; if(!cmd_read) legal=0; end
    44: begin reg_data={31'b0,wsel}; if(!cmd_read) legal=0; end
     default: legal=0;
   endcase
   if(cmd_addr[1:0]!=0) legal=0;
   if(is_mem) begin
     // While busy, only region-4 reads below the watermark used to be legal.
   // With the weight double buffer the host must also be able to fill the
   // inactive bank (region 2) so the next launch is already resident.
   if(busy && !(cmd_read && region==4 && index < rows_done_core*YV_WORDS)
           && !((WDBUF||WSTREAM) && !cmd_read && region==2)) legal=0;
    if(!cmd_read && region==4) legal=0;
     if(!cmd_read && (region==3 ? cmd_wmask!=4'hf : cmd_wmask[1:0]!=2'b11)) legal=0;
   end else if(!cmd_read) begin
     if(cmd_wmask!=4'hf) legal=0;
     if(cmd_addr==0 && (cmd_wdata!=1 || busy)) legal=0;
     if(cmd_addr==8 && (busy || cmd_wdata>31)) legal=0;
     if(cmd_addr==44 && (busy || cmd_wdata>1)) legal=0;
   end
 end
 wire launch=fire && legal && !cmd_read && cmd_addr==0;
 generate if(TILE_ROWS==4) begin: tile_engine
   ffn_core_tiled #(.DOUBLE_BUFFER(DOUBLE_BUFFER),.LANES(LANES),.PAIR(PAIR_EFF),.WDBUF(WDBUF),.WSTREAM(WSTREAM),.MEM_ARB(MEM_ARB),.INPUT_PIPE(INPUT_PIPE)) core(clk,rst_n,launch,shift,busy,core_done,cycles,
     core_en,core_we,core_region,core_index,core_wdata,mem_rdata,x_reads,w_reads,cache_reads,cache_writes,rows_done_core,wbuf_act,wsel,wslice_ready,core_hready);
 end else begin: row_engine
   ffn_core #(.CACHE_X(CACHE_X),.DOUBLE_BUFFER(DOUBLE_BUFFER)) core(clk,rst_n,launch,shift,busy,core_done,cycles,
     fire && legal && is_mem,!cmd_read,region,index,cmd_wdata,mem_rdata,x_reads,w_reads,cache_reads,cache_writes);
  assign rows_done_core=7'd0;
  assign core_hready=1'b1;
 end endgenerate
 reg response_mem;
 reg [31:0] response_data;
 assign rsp_rdata=FAST_BUS ? (response_mem ? mem_rdata : response_data) : response_data;
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin
     pending<=0; pending_mem<=0; pending_err<=0; pending_data<=0;
     rsp_valid<=0; response_mem<=0; response_data<=0; rsp_err<=0; shift<=0; done_sticky<=0; error_sticky<=0;
     wsel<=0; wbuf_act<=0; w_elem_cnt<=0;
   end else begin
     if(rsp_valid && rsp_ready) rsp_valid<=0;
     if(!FAST_BUS && pending) begin
       pending<=0; rsp_valid<=1; rsp_err<=pending_err;
       response_data<=pending_mem ? mem_rdata : pending_data;
     end
     if(fire) begin
       if(FAST_BUS) begin
         rsp_valid<=1; rsp_err<=!legal; response_mem<=legal && is_mem; response_data<=reg_data;
       end else begin
         pending<=1; pending_mem<=legal && is_mem; pending_err<=!legal; pending_data<=reg_data;
       end
       if(!legal) error_sticky<=1;
       if(legal && !cmd_read && !is_mem) case(cmd_addr)
         0: done_sticky<=0;
         4: begin if(cmd_wdata[1]) done_sticky<=0; if(cmd_wdata[2]) error_sticky<=0; end
         8: shift<=cmd_wdata[4:0];
        44: wsel<=cmd_wdata[0];
         default: begin end
       endcase
     end
     // A launch swaps the banks: the core starts reading the bank just filled.
     if(launch) begin wbuf_act<=wsel; wsel<=WDBUF ? ~wsel : 1'b0; end
     if(core_done) done_sticky<=1;
     // WSTREAM restarts the fill counter with each task, so slice 0 of the next
     // task is counted from zero.
     if(core_done) w_elem_cnt<=0;
     else if(core_en && core_we && core_region==2) w_elem_cnt<=w_elem_cnt+1;
   end
 end
always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin pw_head<=0; pw_occ<=0; end
   else begin
     if(pw_push && pw_room) begin
       pw_region[pw_w0]<=region;      pw_addr[pw_w0]<=pair_index;        pw_data[pw_w0]<=cmd_wdata[15:0];
       pw_region[pw_w1]<=region;      pw_addr[pw_w1]<=pair_index+15'd1;  pw_data[pw_w1]<=cmd_wdata[31:16];
     end
     if(pw_pop) pw_head<=pw_head+2'd1;
     case({pw_push && pw_room,pw_pop})
       2'b10: pw_occ<=pw_occ+3'd2;
       2'b01: pw_occ<=pw_occ-3'd1;
       2'b11: pw_occ<=pw_occ+3'd1;
       default: pw_occ<=pw_occ;
     endcase
   end
 end
endmodule
