`timescale 1ns/1ps
`ifdef LEGACY_TB
 `define CORE_PATH dut.core
`elsif TILED_TB
 `define CORE_PATH dut.tile_engine.core
`else
 `define CORE_PATH dut.row_engine.core
`endif
module tb_ffn #(parameter CACHE_X=1, parameter DOUBLE_BUFFER=1, parameter FAST_BUS=1, parameter LANES=4, parameter PAIR=0, parameter WDBUF=0, parameter WSTREAM=0, parameter MEM_ARB=0, parameter INPUT_PIPE=0, parameter ACC_PIPE=0);
 reg clk=0; always #3.333333 clk=~clk;
 reg rst_n=0,valid=0,read_cmd=0,rsp_ready=0;
 reg [31:0] addr=0,wdata=0;
 reg [3:0] wmask=15;
 wire ready,rsp_valid,rsp_err,irq;
 wire [31:0] rdata;
 wire cache_read0,cache_read1,cache_write0,cache_write1;
 reg [31:0] measured_x=0,measured_w=0,measured_cr=0,measured_cw=0;
 wire [LANES-1:0] weight_enable;
 genvar wl;
 generate for(wl=0;wl<LANES;wl=wl+1) begin: weight_watch
`ifdef TILED_TB
   // The wrapper already lane-decodes b_en and drives exactly one internal
   // bank, so the port itself is the faithful write event at every lane count.
   assign weight_enable[wl]=`CORE_PATH.lane[wl].wm.b_en;
`else
   assign weight_enable[wl]=`CORE_PATH.lane[wl].wm.b_en;
`endif
 end endgenerate
 integer wi;
 reg [31:0] weight_count;
 always @* begin
   weight_count=0;
   for(wi=0;wi<LANES;wi=wi+1) weight_count=weight_count+weight_enable[wi];
 end
 reg [25343:0] written;
 always @(posedge clk) if(!rst_n || dut.launch) written<=0;
 genvar yl,yb;
 generate for(yl=0;yl<LANES;yl=yl+1) begin: watch_lane
   for(yb=0;yb<((LANES>=8)?1:(8/LANES));yb=yb+1) begin: watch_bank
     wire en=`CORE_PATH.lane[yl].ybank[yb].ym.b_en;
     wire [14:0] index=yb*4096*LANES+`CORE_PATH.lane[yl].ybank[yb].ym.b_addr*LANES+yl;
     always @(posedge clk) if(rst_n && !dut.launch && en) begin
       if(index>=25344) $fatal(1,"output write outside valid matrix");
       if(written[index]) $fatal(1,"duplicate output write index=%0d",index);
       written[index]<=1;
     end
   end
 end endgenerate
`ifdef LEGACY_TB
 localparam EXPECT_CYCLES=830016;
 localparam EXPECT_W=1622016;
 ffn_icb dut(clk,rst_n,valid,ready,addr,read_cmd,wdata,wmask,rsp_valid,rsp_ready,rdata,rsp_err,irq);
 assign cache_read0=0; assign cache_read1=0; assign cache_write0=0; assign cache_write1=0;
`else
`ifdef TILED_TB
 localparam EXPECT_CYCLES=(256/LANES)*(4*25+65*99)+(DOUBLE_BUFFER ? 258+24 : 6336+50)+(INPUT_PIPE ? 25*(256/LANES) : 0);
 localparam EXPECT_W=409600;
 localparam ROW_TILE=4;
`else
 localparam EXPECT_CYCLES=99*64*69+(CACHE_X ? (DOUBLE_BUFFER ? 66+98 : 66*99) : 0);
 localparam EXPECT_W=1622016;
 localparam ROW_TILE=1;
`endif
 ffn_icb #(.CACHE_X(CACHE_X),.DOUBLE_BUFFER(DOUBLE_BUFFER),.TILE_ROWS(ROW_TILE),.FAST_BUS(FAST_BUS),.LANES(LANES),.PAIR(PAIR),.WDBUF(WDBUF),.WSTREAM(WSTREAM),.MEM_ARB(MEM_ARB),.INPUT_PIPE(INPUT_PIPE),.ACC_PIPE(ACC_PIPE)) dut(clk,rst_n,valid,ready,addr,read_cmd,wdata,wmask,rsp_valid,rsp_ready,rdata,rsp_err,irq);
`ifdef WDBG
 integer st_row=0,st_w=0,st_feed=0,st_bf=0;
 always @(posedge clk) if(rst_n && dut.tile_engine.core.state!=0) begin
   if(dut.tile_engine.core.state==1) st_row=st_row+1;
   if(dut.tile_engine.core.state==1 && dut.tile_engine.core.group_col>=dut.wslice_ready) st_w=st_w+1;
   if(dut.tile_engine.core.state==2) st_bf=st_bf+1;
   if(dut.tile_engine.core.state==4) st_feed=st_feed+1;
 end
`endif
`ifdef TILED_TB
 generate if(WSTREAM) begin: no_rowcache
 assign cache_read0=0; assign cache_read1=0; assign cache_write0=0; assign cache_write1=0;
 end else begin: has_rowcache
 assign cache_read0=`CORE_PATH.rowcache[0].part[0].present.cm.b_en | `CORE_PATH.rowcache[0].part[1].present.cm.b_en;
 assign cache_write0=`CORE_PATH.rowcache[0].part[0].present.cm.a_en | `CORE_PATH.rowcache[0].part[1].present.cm.a_en;
 if(DOUBLE_BUFFER) begin
   assign cache_read1=`CORE_PATH.rowcache[1].part[0].present.cm.b_en | `CORE_PATH.rowcache[1].part[1].present.cm.b_en;
   assign cache_write1=`CORE_PATH.rowcache[1].part[0].present.cm.a_en | `CORE_PATH.rowcache[1].part[1].present.cm.a_en;
 end else begin
   assign cache_read1=0; assign cache_write1=0;
 end
 end endgenerate
`else
 generate if(CACHE_X) begin
   assign cache_read0=`CORE_PATH.rowcache[0].present.cm.b_en;
   assign cache_write0=`CORE_PATH.rowcache[0].present.cm.a_en;
   if(DOUBLE_BUFFER) begin
     assign cache_read1=`CORE_PATH.rowcache[1].present.cm.b_en;
     assign cache_write1=`CORE_PATH.rowcache[1].present.cm.a_en;
   end else begin
     assign cache_read1=0; assign cache_write1=0;
   end
 end else begin
   assign cache_read0=0; assign cache_read1=0; assign cache_write0=0; assign cache_write1=0;
 end endgenerate
`endif
 always @(posedge clk) if(rst_n) begin
   if(`CORE_PATH.fill_start && (`CORE_PATH.fill_active || `CORE_PATH.fill_valid)) $fatal(1,"overlapping prefetch jobs");
   if(CACHE_X && `CORE_PATH.fill_valid && `CORE_PATH.state==4 && `CORE_PATH.fill_buf==`CORE_PATH.active_buf) $fatal(1,"cache read/write ownership collision");
 end
`endif
 always @(posedge clk) begin
   if(!rst_n || dut.launch) begin measured_x<=0; measured_w<=0; measured_cr<=0; measured_cw<=0; end
   else begin
     measured_x<=measured_x+`CORE_PATH.xbank[0].xm.b_en+`CORE_PATH.xbank[1].xm.b_en;
     measured_w<=measured_w+weight_count;
     measured_cr<=measured_cr+cache_read0+cache_read1;
     measured_cw<=measured_cw+cache_write0+cache_write1;
   end
 end
 reg [15:0] xv[0:6335],wv[0:16383],yv[0:25343];
 // host2: ICB 0-wait-state command rate, one 32-bit command every two clocks.
 reg host2=0;
 integer ncall=0;
 // +WPF: software pipeline. While a task runs, the host streams the next
 // layer's weights into the idle W bank; the next launch reads that bank.
 reg [15:0] wvn[0:16383];
 reg wpref[0:255];
 integer wnext,i2,wpf=0;
 reg [31:0] bv[0:255],sv[0:0];
 integer i,layer,count=12,hold_cycles=0;
 // WSTREAM bookkeeping: wslot counts packed weight words already handed over.
 integer wslot=0,wsv=0,v2,g2,r2,j2,base;
 localparam GROUPS=256/LANES, ROWS=99;
 integer ny,avail,yovl=0;
 reg [31:0] value,compute_cycles;
 reg [31:0] held_data;
 reg held_err;
 string path,vector_dir;
 longint cycle=0,begin_cycle;
 always @(posedge clk) cycle<=cycle+1;
 task automatic transaction(input bit rd,input reg [31:0] a,d,input reg [3:0] mask,input bit expected_error,output reg [31:0] result);
   reg hold_stable;
   integer g;
   begin
     hold_stable=0;
     @(negedge clk); valid=1; addr=a; read_cmd=rd; wdata=d; wmask=mask; ncall=ncall+1;
     if(host2) rsp_ready=1;
     // Sample acceptance at the active edge after command signals settle.
     // Ready may depend on the address and may fall after a successful fire.
     g=0;
     @(posedge clk);
     while(!ready && g<200000) begin @(posedge clk); g=g+1; end
     if(g>=200000) $fatal(1,"bus ready timeout addr=%h rd=%0d",a,rd);
     @(negedge clk); valid=0;
     g=0; while(!rsp_valid && g<200000) begin @(negedge clk); g=g+1; end
     if(g>=200000) begin
       $display("HANG addr=%h rd=%0d call=%0d",a,rd,ncall);
       $display("HANG ready=%b valid=%b rsp_valid=%b pw_occ=%0d fire=%b legal=%b busy=%b rsp_ready=%b",
                ready,valid,dut.rsp_valid,dut.pw_occ,dut.fire,dut.legal,dut.busy,dut.rsp_ready);
       $fatal(1,"bus response timeout addr=%h rd=%0d call=%0d t=%0t",a,rd,ncall,$time);
     end
     held_data=rdata; held_err=rsp_err;
     // Exercise response backpressure and require a stable response.
     // In the 0-wait host model the response is retired in the accept cycle
     // instead, so the link runs at one command per two clocks.
     if(!host2) repeat(hold_cycles) begin
       @(negedge clk);
       if(!rsp_valid || rdata!==held_data || rsp_err!==held_err || ready) $fatal(1,"response unstable");
     end
     if(rsp_err!==expected_error) $fatal(1,"unexpected bus error addr=%h",a);
     result=rdata;
     if(!host2) begin
       rsp_ready=1;
       @(negedge clk); rsp_ready=0;
     end
   end
 endtask
 task automatic reset_dut;
   begin @(negedge clk); rst_n=0; valid=0; rsp_ready=host2; repeat(3) @(negedge clk); rst_n=1; end
 endtask
 // WSTREAM host model: one weight vector (k*GROUPS+g) is LANES/2 packed words.
 task automatic wvec(input integer g,input integer kk);
   integer v,jj;
   begin
     v=kk*GROUPS+g;
     for(jj=0;jj<LANES/2;jj=jj+1)
       transaction(0,32'h20000+4*(v*(LANES/2)+jj),{wv[v*LANES+2*jj+1],wv[v*LANES+2*jj]},15,0,value);
   end
 endtask
 // Element index of committed Y word n in the slice-major layout.
 function automatic integer yword_base(input integer n);
   integer vv;
   begin
     vv=n/(LANES/2); yword_base=(vv%ROWS)*256+(vv/ROWS)*LANES+2*(n%(LANES/2));
   end
 endfunction
 initial begin
   if($test$plusargs("HOST2")) host2=1;
   if(WSTREAM && (!PAIR || WDBUF)) $fatal(1,"WSTREAM needs PAIR and a single weight bank");
   if(!$value$plusargs("VECTORS=%s",vector_dir)) vector_dir="build/vectors";
   if($value$plusargs("COUNT=%d",count)) begin end
   if($value$plusargs("YOVL=%d",yovl)) begin end
   if($value$plusargs("WPF=%d",wpf)) begin end
   for(i=0;i<256;i=i+1) wpref[i]=0;
   if($test$plusargs("VCD")) begin $dumpfile("build/ffn.vcd"); $dumpvars(0,tb_ffn); end
   reset_dut();
   transaction(1,16,0,15,0,value); if(value!==32'h4b575431) $fatal(1,"ID mismatch");
   transaction(1,32'hfffffffc,0,15,1,value);
   transaction(0,8,32,15,1,value);
   transaction(0,32'h10000,0,1,1,value);
   transaction(1,32'h10001,0,15,1,value);
   transaction(0,32'h40000,0,15,1,value);
   transaction(1,4,0,15,0,value); if(value!==4) $fatal(1,"error flag missing");
   transaction(0,4,6,15,0,value);
   // Abort an active task by reset. Memory need not be cleared by reset.
   transaction(0,0,1,15,0,value); repeat(20) @(negedge clk); reset_dut();
   transaction(1,4,0,15,0,value); if(value!==0) $fatal(1,"reset failed");
   transaction(0,0,1,15,0,value); repeat(400) @(negedge clk); reset_dut();
   transaction(1,4,0,15,0,value); if(value!==0) $fatal(1,"pipeline reset failed");
   for(layer=0;layer<count;layer=layer+1) begin
     path=$sformatf("%s/%0d_x.hex",vector_dir,layer); $readmemh(path,xv);
     path=$sformatf("%s/%0d_w.hex",vector_dir,layer); $readmemh(path,wv);
     path=$sformatf("%s/%0d_b.hex",vector_dir,layer); $readmemh(path,bv);
     path=$sformatf("%s/%0d_y.hex",vector_dir,layer); $readmemh(path,yv);
     path=$sformatf("%s/%0d_shift.hex",vector_dir,layer); $readmemh(path,sv);
     if(wpf && layer+1<count) begin
       path=$sformatf("%s/%0d_w.hex",vector_dir,layer+1); $readmemh(path,wvn);
     end
     begin_cycle=cycle;
     if(PAIR) begin
       for(i=0;i<6336;i=i+2) transaction(0,32'h10000+2*i,{xv[i+1],xv[i]},15,0,value);
       if(WSTREAM) begin
         // Slice 0 must be resident before launch; slices 1..GROUPS-1 stream in
         // while the core is still working on the slices before them.
         for(wsv=0;wsv<64;wsv=wsv+1) wvec(0,wsv);
         wslot=64;
       end else if(!wpref[layer]) for(i=0;i<16384;i=i+2) transaction(0,32'h20000+2*i,{wv[i+1],wv[i]},15,0,value);
     end else begin
       for(i=0;i<6336;i=i+1) transaction(0,32'h10000+4*i,{16'b0,xv[i]},15,0,value);
       if(!wpref[layer]) for(i=0;i<16384;i=i+1) transaction(0,32'h20000+4*i,{16'b0,wv[i]},15,0,value);
     end
     for(i=0;i<256;i=i+1) transaction(0,32'h30000+4*i,bv[i],15,0,value);
     // A streaming launch without resident W only waits. Exercise reset after
     // actual multiply/accumulate traffic, then reload the complete cold task.
     if(layer==0 && WSTREAM && $test$plusargs("RESET_FEED")) begin
       transaction(0,8,sv[0],15,0,value);
       transaction(0,0,1,15,0,value);
       repeat(50) @(negedge clk);
       transaction(1,24,0,15,0,value);
       if(value==0) $fatal(1,"reset test did not enter compute");
       reset_dut();
       transaction(1,4,0,15,0,value);
       if(value!==0) $fatal(1,"status after active reset");
       for(i=0;i<6336;i=i+2) transaction(0,32'h10000+2*i,{xv[i+1],xv[i]},15,0,value);
       for(wsv=0;wsv<64;wsv=wsv+1) wvec(0,wsv);
       for(i=0;i<256;i=i+1) transaction(0,32'h30000+4*i,bv[i],15,0,value);
       $display("PASS reset_during_compute reload=complete"); $fflush();
     end
     hold_cycles=3;
     transaction(1,32'h10000+4*6335,0,15,0,value); if(value[15:0]!==xv[6335]) $fatal(1,"X readback");
     if(WSTREAM) begin
       transaction(1,32'h20000,0,15,0,value); if(value[15:0]!==wv[0]) $fatal(1,"W readback");
     end else begin
       transaction(1,32'h20000+4*16383,0,15,0,value); if(value[15:0]!==wv[16383]) $fatal(1,"W readback");
     end
     transaction(1,32'h30000+4*255,0,15,0,value); if(value!==bv[255]) $fatal(1,"bias readback");
     hold_cycles=0;
     transaction(0,8,sv[0],15,0,value);
     transaction(0,0,1,15,0,value);
     transaction(0,0,1,15,1,value); // second start while busy
     transaction(0,32'h10000,123,15,1,value); // no corruption while busy
     transaction(1,32'h40000,0,15,1,value);
     transaction(0,8,0,15,1,value);
     transaction(0,4,4,15,0,value);
     ny=0; wnext=0;
     if(yovl) begin
       // stream committed output rows while the core is still busy
       i=0;
       while(!irq && i<900000) begin
         if(WSTREAM) begin
           // Weights first: they gate the core's next column slice.
           for(i2=0;i2<4 && wslot<64*GROUPS;i2=i2+1) begin
             wvec(wslot/64,wslot%64); wslot=wslot+1;
           end
         end
         transaction(1,40,0,15,0,value);
         avail=WSTREAM ? value*16 : value*128;
        `ifdef TILED_TB
         if($test$plusargs("DBG") && (i%20000)==0)
           $display("DBG i=%0d wslot=%0d ny=%0d avail=%0d state=%0d g=%0d row=%0d wcnt=%0d ready=%0d fbuf=%0d rr=%0d",i,wslot,ny,avail,dut.tile_engine.core.state,dut.tile_engine.core.group_col,dut.tile_engine.core.row,dut.w_elem_cnt,dut.wslice_ready,dut.tile_engine.core.fill_buf,dut.tile_engine.core.row_ready);
        `endif
         while(ny<avail && ny<12672) begin
           transaction(1,32'h40000+4*ny,0,15,0,value);
           base=WSTREAM ? yword_base(ny) : 2*ny;
           if(value!=={yv[base+1],yv[base]}) $fatal(1,"overlap y word %0d actual=%h expected=%h",ny,value,{yv[base+1],yv[base]});
           ny=ny+1;
         end
         // spend the rest of this poll on the next layer's weight prefetch
         if(wpf && layer+1<count) begin
           for(i2=0;i2<16 && wnext<16384;i2=i2+1) begin
             if(PAIR) begin transaction(0,32'h20000+2*wnext,{wvn[wnext+1],wvn[wnext]},15,0,value); wnext=wnext+2; end
             else begin transaction(0,32'h20000+4*wnext,{16'b0,wvn[wnext]},15,0,value); wnext=wnext+1; end
           end
         end
         i=i+1;
       end
     end else begin
       i=0;
       while(!irq && i<900000) begin @(negedge clk); i=i+1; end
     end
     if(!irq) $fatal(1,"compute timed out");
     if((&written)!==1'b1) $fatal(1,"missing output writes");
     transaction(1,12,0,15,0,compute_cycles);
     if(!WSTREAM && compute_cycles!==EXPECT_CYCLES) $fatal(1,"unexpected cycle count %0d expected %0d",compute_cycles,EXPECT_CYCLES);
     transaction(1,4,0,15,0,value); if(value!==2) $fatal(1,"completion status %h",value);
     // finish the prefetch the poll loop could not fit, then mark the bank ready
     if(wpf && layer+1<count) begin
       while(wnext<16384) begin
         if(PAIR) begin transaction(0,32'h20000+2*wnext,{wvn[wnext+1],wvn[wnext]},15,0,value); wnext=wnext+2; end
         else begin transaction(0,32'h20000+4*wnext,{16'b0,wvn[wnext]},15,0,value); wnext=wnext+1; end
       end
       wpref[layer+1]=1;
     end
     if(WSTREAM) begin
       for(i=ny;i<12672;i=i+1) begin
         transaction(1,32'h40000+4*i,0,15,0,value);
         base=yword_base(i);
         if(value!=={yv[base+1],yv[base]}) $fatal(1,"layer %0d word %0d actual=%h expected=%h",layer,i,value,{yv[base+1],yv[base]});
       end
     end else if(PAIR) begin
       for(i=ny*2;i<25344;i=i+2) begin
         transaction(1,32'h40000+2*i,0,15,0,value);
         if(value!=={yv[i+1],yv[i]}) $fatal(1,"layer %0d output %0d actual=%h expected=%h",layer,i,value,{yv[i+1],yv[i]});
       end
     end else begin
     for(i=0;i<25344;i=i+1) begin
       transaction(1,32'h40000+4*i,0,15,0,value);
       if(value!=={16'b0,yv[i]}) $fatal(1,"layer %0d output %0d actual=%h expected=%h",layer,i,value,yv[i]);
     end
     end
     $display("PASS task=%0d outputs=25344 compute_cycles=%0d interface_window_cycles=%0d",layer,compute_cycles,cycle-begin_cycle);
     $fflush();
     $display("ACCESS task=%0d x_reads=%0d w_reads=%0d cache_reads=%0d cache_writes=%0d",layer,measured_x,measured_w,measured_cr,measured_cw);
`ifdef WDBG
     $display("STALL task=%0d wait_row=%0d wait_w=%0d bfetch=%0d feed=%0d",layer,st_row,st_w,st_bf,st_feed);
`endif
     if(measured_w!==EXPECT_W) $fatal(1,"measured weight reads");
     transaction(0,4,2,15,0,value);
     if(irq) $fatal(1,"W1C failed");
`ifndef LEGACY_TB
     transaction(1,20,0,15,0,value);
     if(value!==(CACHE_X ? (WSTREAM ? (1622016/LANES) : 6336) : 405504)) $fatal(1,"X source read count %0d",value);
     if(value!==measured_x) $fatal(1,"X counter does not match SRAM enables");
     $display("COUNTERS task=%0d x_reads=%0d",layer,value);
     transaction(1,24,0,15,0,value); if(value!==EXPECT_W) $fatal(1,"weight reads %0d",value);
     transaction(1,28,0,15,0,value); if(value!==(CACHE_X && !WSTREAM ? (1622016/LANES) : 0)) $fatal(1,"cache reads %0d",value);
     if(value!==measured_cr) $fatal(1,"cache read counter mismatch");
     transaction(1,32,0,15,0,value); if(value!==(CACHE_X && !WSTREAM ? 6336 : 0)) $fatal(1,"cache writes %0d",value);
     if(value!==measured_cw) $fatal(1,"cache write counter mismatch");
     transaction(1,36,0,15,0,value); if(value!==(1+(CACHE_X?2:0)+((CACHE_X && DOUBLE_BUFFER)?4:0)+(ROW_TILE==4?8:0)+(FAST_BUS?16:0)+(LANES==8?32:0)+(PAIR?64:0)+(ROW_TILE==4?128:0)+(WDBUF?256:0)+(WSTREAM?512:0))) $fatal(1,"capabilities");
`endif
   end
   $fflush();
   $display("ALL PASS tasks=%0d",count); $finish;
 end
 initial begin #1500000000; $fatal(1,"global timeout"); end
endmodule
