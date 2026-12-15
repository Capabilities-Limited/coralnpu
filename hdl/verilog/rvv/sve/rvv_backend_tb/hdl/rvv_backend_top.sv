`ifndef RVV_TOP__SV
`define RVV_TOP__SV

// Testbench-wide design parameters, visible to the DUT instance and to the
// interfaces/classes pulled in below (their macros take VLEN/XLEN/PC_WIDTH).
localparam int unsigned VLEN     = `VLEN;
localparam int unsigned XLEN     = `XLEN;
localparam int unsigned PC_WIDTH = `PC_WIDTH;

`include "rvv_backend_poke.svh"
`include "rvv_backend_tb_mod.sv"
module rvv_backend_top();

// clock & reset -----------------------------------------------------
  logic clk;
  logic rst_n;

  // Clock Generation
  parameter sim_cycle = 10;
  
  // Reset Delay Parameter
  parameter rst_delay = 5;

  always 
    begin
      #(sim_cycle/2) clk = ~clk;
    end

  //Driver reset depending on rst_delay
  initial begin
      clk = 0;
      rst_n = 0;
      repeat (rst_delay) @(posedge clk);
      rst_n = 1'b1;
      @(clk);
  end

// Instatiation ------------------------------------------------------
  rvs_interface rvs_if(clk,rst_n);
  lsu_interface lsu_if(clk,rst_n);
  vrf_interface vrf_if(clk,rst_n);

  rvv_intern_interface rvv_intern_if(clk,rst_n);
`ifdef ZVT_ON
  vme_interface vme_if(clk,rst_n);
`endif
`ifdef ZVT_ON
  // the matrix unit's floating-point flags on their way to fcsr (zvt_pe_array -> retire -> rt2fcsr)
  assign vme_if.zvt_fpexp_fire = DUT.zvtFpexpVld & DUT.zvtFpexpRdy;
  assign vme_if.zvt_fpexp      = DUT.zvtFpexp;
`ifdef TB_SUPPORT
  assign vme_if.zvt_fpexp_blk_vld = DUT.vme.zvtPeArray.fpexpBlkVld;
  assign vme_if.zvt_fpexp_blk     = DUT.vme.zvtPeArray.fpexpBlk;
  assign vme_if.zvt_fpexp_blk_pc  = DUT.vme.zvtPeArray.writePc;
`endif
`endif
  
  rvv_backend_tb_mod test(); 
  
  rvv_backend#(
    .N(`ISSUE_LANE),
    .VLEN(`VLEN),
    .RegDataT(logic [31:0]),
    .PC_WIDTH(PC_WIDTH)
  ) DUT (
    .clk(clk),
    .rst_n(rst_n),
    
    .insts_valid_rvs2cq       (rvs_if.insts_valid_rvs2cq    ),
    .insts_rvs2cq             (rvs_if.insts_rvs2cq          ),
    .insts_ready_cq2rvs       (rvs_if.insts_ready_cq2rvs    ),
    .remaining_count_cq2rvs   (),
    
    .rt_rvs_rvv2rvs           (rvs_if.rt_xrf_rvv2rvs        ),
    .rt_xrf_valid_rvv2rvs     (rvs_if.rt_xrf_valid_rvv2rvs  ),
    .rt_rvs_ready_rvs2rvv     (rvs_if.rt_xrf_ready_rvs2rvv  ),

    .uop_lsu_valid_rvv2lsu    (lsu_if.uop_lsu_valid_rvv2lsu ),
    .uop_lsu_rvv2lsu          (lsu_if.uop_lsu_rvv2lsu       ),
    .uop_lsu_ready_lsu2rvv    (lsu_if.uop_lsu_ready_lsu2rvv ),

    .uop_lsu_valid_lsu2rvv    (lsu_if.uop_lsu_valid_lsu2rvv ),
    .uop_lsu_lsu2rvv          (lsu_if.uop_lsu_lsu2rvv       ),
    .uop_lsu_ready_rvv2lsu    (lsu_if.uop_lsu_ready_rvv2lsu ),

`ifdef ZVT_ON
    // Zvt (VME) side: tile store data out, tile load data in, retire information
    .uop_vme2lsu_vld          (vme_if.uop_vme2lsu_vld       ),
    .uop_vme2lsu              (vme_if.uop_vme2lsu           ),
    .uop_vme2lsu_rdy          (vme_if.uop_vme2lsu_rdy       ),

    .uop_lsu2vme_vld          (vme_if.uop_lsu2vme_vld       ),
    .uop_lsu2vme              (vme_if.uop_lsu2vme           ),
    .uop_lsu2vme_rdy          (vme_if.uop_lsu2vme_rdy       ),
    .vme_lsuflush_vld         (vme_if.vme_lsuflush_vld      ),
    .vme_lsuflush_rdy         (vme_if.vme_lsuflush_rdy      ),

    .vmeRtVld                 (vme_if.vmeRtVld              ),
    .vmeRt                    (vme_if.vmeRt                 ),
    .vmeRtRdy                 (vme_if.vmeRtRdy              ),
`endif

    
    .trap_valid_rvs2rvv       (lsu_if.trap_valid_rvs2rvv    ),
    .trap_ready_rvv2rvs       (lsu_if.trap_ready_rvv2rvs    ), 

    .wr_vxsat_valid           (), // use internal signal   
    .wr_vxsat                 (), // use internal signal   
    .wr_vxsat_ready           (rvs_if.wr_vxsat_ready),

`ifdef ZVE32F_ON
    .async_frd_valid          (rvs_if.async_frd_valid       ),
  `ifdef TB_SUPPORT
    .async_frd_pc             (                             ),
  `endif
    .async_frd_rob_tag        (                             ),
    .async_frd_addr           (rvs_if.async_frd_addr        ),
    .async_frd_data           (rvs_if.async_frd_data        ),
    .async_frd_ready          (rvs_if.async_frd_ready       ),

    .rt2fcsr_write_valid      (rvs_if.rt2fcsr_write_valid   ),
    .rt2fcsr_write_data       (rvs_if.rt2fcsr_write_data    ),
    .fcsr2rt_write_ready      (rvs_if.fcsr2rt_write_ready   ),
`endif

    .vcsr_valid               (rvs_if.vcsr_valid            ),
    .vector_csr               (rvs_if.vector_csr            ),
    .vcsr_ready               (rvs_if.vcsr_ready            ),
    .rvv_idle                 (rvs_if.rvv_idle              ) 
  );

  logic [`NUM_RT_UOP-1:0] rt_uop;
  logic [`NUM_RT_UOP-1:0] rt_last_uop;
  always_comb begin
    for (int i=0; i<`NUM_RT_UOP; i++) begin
      rt_last_uop[i] = `ROB_PATH.rd_valid_rob2rt[i] & `ROB_PATH.rd_ready_rt2rob[i] & `ROB_PATH.uop_rob2rt[i].last_uop_valid;
    end
    rt_uop = `ROB_PATH.rd_valid_rob2rt & `ROB_PATH.rd_ready_rt2rob;
  end

// rvs interface -----------------------------------------------------
  assign rvs_if.rt_uop      = rt_uop;
  assign rvs_if.rt_last_uop = rt_last_uop;
  
  generate 
    genvar gv_i;
    for(gv_i=0; gv_i<`NUM_DE_INST; gv_i++) begin
      // DE1 pops the CQ; a legal command goes to the LCQ, a reserved/nop
      // instruction (lcmd_valid==0) is retired directly (de2rt).
      assign rvs_if.inst_correct[gv_i] = `DECODE_PATH.pop_de2cq[gv_i] &&  `DECODE_PATH.lcmd_valid_de2lcq[gv_i];
      assign rvs_if.inst_discard[gv_i] = `DECODE_PATH.pop_de2cq[gv_i] && !`DECODE_PATH.lcmd_valid_de2lcq[gv_i];
    end
  endgenerate
  assign rvs_if.inst_pkg_cq2de = `DECODE_PATH.inst_cq2de;
  
  // ROB dataout 
  assign rvs_if.rd_valid_rob2rt = DUT.rd_valid_rob2rt;
  assign rvs_if.rd_rob2rt       = DUT.rd_rob2rt      ;
  assign rvs_if.rd_ready_rt2rob = DUT.rd_ready_rt2rob;


  // VRF retire, observed per instruction (before the retire stage's WAW merge).
  // When two instructions retiring in the same cycle write the same register,
  // the DUT masks the earlier lane in rt2vrf_write_valid/data (~hit_waw) and
  // carries the merged result on the later lane. The reference model, and so the
  // scoreboard, counts one write per instruction, so use the pre-merge signals.
  always_comb begin
    for(int i=0; i<`NUM_RT_UOP; i++) begin
      rvs_if.rt_vrf_valid_rob2rt[i] = `RT_VRF_PATH.w_vrf_valid[i] & `RT_VRF_PATH.rt2rob_write_ready[i];
`ifdef TB_SUPPORT
      rvs_if.rt_vrf_data_rob2rt[i].uop_pc   = `RT_VRF_PATH.rob2rt_write_data[i].uop_pc;
`endif
      rvs_if.rt_vrf_data_rob2rt[i].rt_data  = `RT_VRF_PATH.w_data[i];
      rvs_if.rt_vrf_data_rob2rt[i].rt_index = `RT_VRF_PATH.w_addr[i];
    end
  end
  assign rvs_if.rt_vrf_data_rob2rt[0].rt_strobe  = `RT_VRF_PATH.w_strobe[0];
  assign rvs_if.rt_vrf_data_rob2rt[1].rt_strobe  = `RT_VRF_PATH.w_strobe[1];
  assign rvs_if.rt_vrf_data_rob2rt[2].rt_strobe  = `RT_VRF_PATH.w_strobe[2];
  assign rvs_if.rt_vrf_data_rob2rt[3].rt_strobe  = `RT_VRF_PATH.w_strobe[3];

  assign rvs_if.wr_vxsat_valid[0] = `RT_VXSAT_PATH.w_valid_chkTrap[0] & `RT_VXSAT_PATH.w_vxsat[0];
  assign rvs_if.wr_vxsat_valid[1] = `RT_VXSAT_PATH.w_valid_chkTrap[1] & `RT_VXSAT_PATH.w_vxsat[1];
  assign rvs_if.wr_vxsat_valid[2] = `RT_VXSAT_PATH.w_valid_chkTrap[2] & `RT_VXSAT_PATH.w_vxsat[2];
  assign rvs_if.wr_vxsat_valid[3] = `RT_VXSAT_PATH.w_valid_chkTrap[3] & `RT_VXSAT_PATH.w_vxsat[3];

  assign rvs_if.wr_vxsat[0] = `RT_VXSAT_PATH.w_vxsat[0];
  assign rvs_if.wr_vxsat[1] = `RT_VXSAT_PATH.w_vxsat[1];
  assign rvs_if.wr_vxsat[2] = `RT_VXSAT_PATH.w_vxsat[2];
  assign rvs_if.wr_vxsat[3] = `RT_VXSAT_PATH.w_vxsat[3];
    
`ifdef ZVE32F_ON
  // fflags of each retiring uop: only the active elements contribute (retire masks the others)
  always_comb begin
    for(int i=0; i<`NUM_RT_UOP; i++) begin
      rvs_if.rt_fflags_valid[i] = `RT_VXSAT_PATH.w_valid_chkTrap[i] & `RT_VXSAT_PATH.w_fpexp_vld[i];
      rvs_if.rt_fflags[i]       = `RT_VXSAT_PATH.w_fpexp[i];
    end
  end
`endif
    
// lsu interface -----------------------------------------------------
  // trap pc tracer
  logic             [31:0]        trap_pc;
  logic             [2:0]         trap_uop_index;
  assign trap_pc        = lsu_if.trap_pc;
  assign trap_uop_index = lsu_if.trap_uop_index;


// vrf interface -----------------------------------------------------
  // For VRF value check, we need to delay a cycle to wait for writeback finished.
  always_ff @(posedge clk or negedge rst_n) begin
    if(~rst_n) begin
      vrf_if.rt_uop      <= '0;
      vrf_if.rt_last_uop <= '0;
    end else begin
      vrf_if.rt_uop      <= rt_uop;
      vrf_if.rt_last_uop <= rt_last_uop;
    end
  end

  always_comb begin: vrf_connect
    for(int i=0; i<32; i++) begin
      vrf_if.vreg[i] = `VRF_PATH.vrf_rd_data_full[i];
    end
    for(int i=0; i<32; i++) begin
      for(int j=0; j<`VLENB(VLEN); j++) begin
        vrf_if.vrf_wr_wenb_full[i][j*`BYTE_WIDTH +: `BYTE_WIDTH] = {`BYTE_WIDTH{`VRF_PATH.vrf_wr_wen_full[i][j]}};
      end
    end
    vrf_if.vrf_wr_data_full = `VRF_PATH.vrf_wr_data_full;
    vrf_if.vrf_rd_data_full = `VRF_PATH.vrf_rd_data_full;
  end: vrf_connect

// Internal Signals connection ---------------------------------------
  // CMD queue push
  assign rvv_intern_if.cmdq_push = DUT.u_command_queue.push;

  // ROB to Retire
  assign rvv_intern_if.rob2rt_write_valid = DUT.u_retire.rob2rt_write_valid;
  assign rvv_intern_if.rob2rt_write_data  = DUT.u_retire.rob2rt_write_data;
  assign rvv_intern_if.rt2rob_write_ready = DUT.u_retire.rt2rob_write_ready;

  // Decode to UOPs queue
  assign rvv_intern_if.uop_valid_de2uq  = DUT.u_decode_de2.de_uop_valid;
  
  // Disptach to each rs
  /* Dispatch unit to ALU reservation station */
  assign rvv_intern_if.rs_valid_dp2alu = DUT.u_dispatch.rs_valid_dp2alu;
  assign rvv_intern_if.rs_ready_alu2dp = DUT.u_dispatch.rs_ready_alu2dp;

  /* Dispatch unit to PMT+RDT reservation station */
  assign rvv_intern_if.rs_valid_dp2pmtrdt = DUT.u_dispatch.rs_valid_dp2pmtrdt;
  assign rvv_intern_if.rs_ready_pmtrdt2dp = DUT.u_dispatch.rs_ready_pmtrdt2dp;

  /* Dispatch unit to MUL reservation station */
  assign rvv_intern_if.rs_valid_dp2mul = DUT.u_dispatch.rs_valid_dp2mul;
  assign rvv_intern_if.rs_ready_mul2dp = DUT.u_dispatch.rs_ready_mul2dp;

  /* Dispatch unit to DIV reservation station */
  assign rvv_intern_if.rs_valid_dp2div = DUT.u_dispatch.rs_valid_dp2div;
  assign rvv_intern_if.rs_ready_div2dp = DUT.u_dispatch.rs_ready_div2dp;

  /* Dispatch unit to LSU reservation station */
  assign rvv_intern_if.rs_valid_dp2lsu = DUT.u_dispatch.rs_valid_dp2lsu;
  assign rvv_intern_if.rs_ready_lsu2dp = DUT.u_dispatch.rs_ready_lsu2dp;

  // FIFO empty/full signals
  /* CMD queue */
  assign rvv_intern_if.cmd_q_full  = DUT.u_command_queue.full;
  assign rvv_intern_if.cmd_q_empty = DUT.u_command_queue.empty;
  assign rvv_intern_if.lcmd_q_empty = DUT.fifo_empty_lcq2de;

  /* UOPs queue */
  assign rvv_intern_if.uop_q_full  = DUT.u_uop_queue.full;
  assign rvv_intern_if.uop_q_empty = DUT.u_uop_queue.empty;

  /* RS */
  assign rvv_intern_if.alu_rs_full  = DUT.u_alu_rs.full;
  assign rvv_intern_if.alu_rs_empty = DUT.u_alu_rs.empty;
  assign rvv_intern_if.mul_rs_full  = DUT.u_mul_rs.full;
  assign rvv_intern_if.mul_rs_empty = DUT.u_mul_rs.empty;
  assign rvv_intern_if.div_rs_full  = DUT.u_div_rs.full;
  assign rvv_intern_if.div_rs_empty = DUT.u_div_rs.empty;
  assign rvv_intern_if.pmtrdt_rs_full  = DUT.u_pmtrdt_rs.full;
  assign rvv_intern_if.pmtrdt_rs_empty = DUT.u_pmtrdt_rs.empty;
  assign rvv_intern_if.lsu_rs_full  = DUT.u_lsu_rs.full;
  assign rvv_intern_if.lsu_rs_empty = DUT.u_lsu_rs.empty;

  /* ROB */
  assign rvv_intern_if.rob_empty = DUT.u_rob.u_uop_valid_fifo.empty;

  /* vrf */
  always_comb begin
    for(int i=0; i<32; i++) begin
      for(int j=0; j<`VLENB(VLEN); j++) begin
        rvv_intern_if.vrf_wr_wenb_full[i][j*`BYTE_WIDTH +: `BYTE_WIDTH] = {`BYTE_WIDTH{`VRF_PATH.vrf_wr_wen_full[i][j]}};
      end
    end
  end

  // Trap
  assign rvv_intern_if.trap_valid_rvs2rvv = DUT.trap_valid_rvs2rvv;
  assign rvv_intern_if.trap_ready_rvv2rvs = DUT.trap_ready_rvv2rvs;  
  assign rvv_intern_if.vcsr_valid         = DUT.vcsr_valid;        
  assign rvv_intern_if.vcsr_ready         = DUT.vcsr_ready;        
  
  
// Interface Coverage Collection ----------------------------------------
  rvv_interface_cov rvv_interface_cov(
    .clk(clk), 
    .rst_n(rst_n), 
    .rvv_intern_if(rvv_intern_if),
    .rvs_if(rvs_if)
  );

`ifdef TRACE_ON
  // Opt-in waveform of the DUT only (build with `make TRACE=1`).
  initial begin
    $dumpfile("waves.fst");
    $dumpvars(0, DUT);
  end
`endif


endmodule: rvv_backend_top

`endif // RVV_TOP__SV
