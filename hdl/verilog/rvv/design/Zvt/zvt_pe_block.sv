`ifndef HDL_VERILOG_RVV_DESIGN_RVV_SVH
`include "rvv_backend.svh"
`endif

module zvt_pe_block#(
  parameter int unsigned VLEN = `VLEN,
  parameter int unsigned PC_WIDTH = `PC_WIDTH,
  localparam type MULBULKTAG_t = `MULBULKTAG_t(VLEN, PC_WIDTH),
  localparam type BLKCMD_t = `BLKCMD_t(VLEN, PC_WIDTH),
  localparam type MULBULKRES_t = `MULBULKRES_t(VLEN, PC_WIDTH),
  localparam type ADDERTAG_t = `ADDERTAG_t(VLEN, PC_WIDTH),
`ifdef RVVI_ON
  localparam type PE_RTINFO_t = `PE_RTINFO_t(PC_WIDTH),
`endif

  parameter MULBULKPIPENUM  = 3,
  parameter ADDERPIPENUM    = 3,
  parameter BLKID           = 2'b00
) (
  clk,
  rst_n,
  blkCmdVld,
  blkCmd,
  blkCmdRdy,
  mulbulkTagOutVld,
  mulbulkTagOut,
  readMtIdx,
  readSubIdx,
  readData,  
`ifdef TB_SUPPORT
  readPc,
  writePc,
`endif
  writeEn,  
  writeMtIdx,
  writeSubIdx,
  writeData,  
  fpexpVld,
  fpexp,
  fpexpRdy,
  stall,
  blkRtVld,
`ifdef RVVI_ON
  blkRtInfo,
`endif
  flush,
  busy
);

// interface signals
  input  logic                                                          clk;
  input  logic                                                          rst_n;
  // Command
  input  logic                                                          blkCmdVld;
  input  BLKCMD_t                                                       blkCmd;
  output logic                                                          blkCmdRdy;
  // Tag
  output logic        [ADDERPIPENUM:1]                                  mulbulkTagOutVld;
  output MULBULKTAG_t [ADDERPIPENUM:1]                                  mulbulkTagOut;
  // MT 
  output logic [`NUM_BLKPORT(VLEN)-1:0][$clog2(`NUM_MT)-1:0]            readMtIdx;
  output logic [`NUM_BLKPORT(VLEN)-1:0][$clog2(`NUM_SUBTILE(VLEN))-1:0] readSubIdx;
  input  logic [`NUM_BLKPORT(VLEN)-1:0][`SUBTILE_SIZE*8-1:0]            readData;  
`ifdef TB_SUPPORT
  output logic [PC_WIDTH-1:0]                                           readPc;
  output logic [PC_WIDTH-1:0]                                           writePc;
`endif
  output logic [`NUM_BLKPORT(VLEN)-1:0][`SUBTILE_SIZE-1:0]              writeEn;  
  output logic [`NUM_BLKPORT(VLEN)-1:0][$clog2(`NUM_MT)-1:0]            writeMtIdx;
  output logic [`NUM_BLKPORT(VLEN)-1:0][$clog2(`NUM_SUBTILE(VLEN))-1:0] writeSubIdx;
  output logic [`NUM_BLKPORT(VLEN)-1:0][`SUBTILE_SIZE*8-1:0]            writeData;  
  // floating-point status
  output logic                                                          fpexpVld;
  output RVFEXP_t                                                       fpexp;
  input  logic                                                          fpexpRdy;
  input  logic                                                          stall;
  // retiring informaiton
  output logic                                                          blkRtVld;
`ifdef RVVI_ON
  output PE_RTINFO_t                                                    blkRtInfo;
`endif
  // control&status  
  input  logic                                                          flush;
  output logic                                                          busy;

// -------------- code start --------------------
  // mul+bulk input
  MULBULKTAG_t                                                                mulbulkTagIn;
  logic [`TE(VLEN)/2*`COMPRATIO(VLEN)-1:0][`TE(VLEN)/2-1:0][3:0]              maskIn;
  // mul+bulk Result
  logic [`TE(VLEN)/2*`COMPRATIO(VLEN)-1:0][`TE(VLEN)/2-1:0][MULBULKPIPENUM:1] mulbulkOutVld;
  logic                                                                       mulbulkResVld;
  MULBULKRES_t                                                                mulbulkRes;
  logic                                                                       mulbulkResRdy;
  logic                                                                       mulbulkShiftRdy;
  MULBULKTAG_t [MULBULKPIPENUM:1]                                             mulbulkTagPipe;
  fpnew_pkg::status_t [`TE(VLEN)/2*`COMPRATIO(VLEN)-1:0][`TE(VLEN)/2-1:0]     mulbulkResStatus;
  // mul+bulk status                                        
  logic                                                                       mulbulkBusy;

`ifdef TB_SUPPORT
  assign mulbulkTagIn.uop_pc     = blkCmd.vaInfo.uop_pc;
`endif    
  assign mulbulkTagIn.rndMode    = (blkCmd.vaInfo.op==FPMUL)&&(blkCmd.vaInfo.fsrcFmt!=fpnew_pkg::FP32) ? fpnew_pkg::ROD 
                                                                                                       : blkCmd.vaInfo.rndMode;
  assign mulbulkTagIn.op         = blkCmd.vaInfo.op;
  assign mulbulkTagIn.fdstFmt    = blkCmd.vaInfo.fdstFmt;
  assign mulbulkTagIn.idstFmt    = blkCmd.vaInfo.idstFmt;
  assign mulbulkTagIn.readMtIdx  = blkCmd.vaInfo.readMtIdx;
  assign mulbulkTagIn.readMtId   = blkCmd.vaInfo.readMtId;
  assign mulbulkTagIn.lastUopVld = blkCmd.vaInfo.lastUopVld;

  // instance mul+bulk-normalization
  //
  // Each PE block has ROWS_PER_CNT = TE/2*COMPRATIO adder rows. For tm
  // values larger than ROWS_PER_CNT, the pe_array stripmines M across cnt
  // cycles and pre-slices vaGroupLo to deliver the correct rows per cycle.
  for(genvar i=0; i<`TE(VLEN)/2*`COMPRATIO(VLEN); i++) begin: mul_bulk_row
    for(genvar j=0; j<`TE(VLEN)/2; j++) begin: mul_bulk_col
      assign maskIn[i][j] = blkCmd.vaInfo.vaMask[i]&blkCmd.vbInfo.vbMask[j];

      if ((i==0)&(j==0)) begin
        zvt_pe_mulbulk #(
          .FP_FMT_CONFIG    (5'b10001),
          `ifdef ZVTI16I32MM_ON
          .INT_FMT_CONFIG   (2'b11),
          `else
          .INT_FMT_CONFIG   (2'b01),
          `endif
          .NUM_PIPE_REGS    (MULBULKPIPENUM),
          .PIPE_CONFIG      (fpnew_pkg::DISTRIBUTED),
          .TAG_TYPE         (MULBULKTAG_t),
          .REMV_PIPE_BUBBLE (0),
          .LOCKSTEP         (1)
        ) peMulBulk (
          .clk            (clk),
          .rst_n          (rst_n),
          // Input signals
          //                          vs1                 vs2
          .operands       ({blkCmd.vbInfo.vb[j], blkCmd.vaInfo.va[i]}),
          .rnd_mode       (blkCmd.vaInfo.rndMode),
          .op             (blkCmd.vaInfo.op),
          .op_mod         (blkCmd.vaInfo.opMod),
          .fsrc_fmt       (blkCmd.vaInfo.fsrcFmt),
          .isrc_fmt       (blkCmd.vaInfo.isrcFmt),
          .fdst_fmt       (blkCmd.vaInfo.fdstFmt),
          .idst_fmt       (blkCmd.vaInfo.idstFmt),
          .in_tag         (mulbulkTagIn),
          .mask           (maskIn[i][j]),
          // Input Handshake
          .in_valid       (blkCmdVld && (|maskIn[i][j])),
          .in_ready       (blkCmdRdy),
          .flush          (flush),
          // Output signals
          .result         (mulbulkRes.res[i][j]),
          .status         (mulbulkResStatus[i][j]),
          .out_tag        (mulbulkTagPipe),
          // Output handshak
          .out_valid      (mulbulkOutVld[i][j]),
          .out_ready      (mulbulkShiftRdy),
          // Indication of valid data in flight
          .busy           (mulbulkBusy)
        );
      end else begin
        zvt_pe_mulbulk #(
        `ifdef ZVTBF16FMM_ON
          .FP_FMT_CONFIG    (5'b10001),
        `else
          .FP_FMT_CONFIG    (5'b10000),
        `endif
        `ifdef ZVTI16I32MM_ON
          .INT_FMT_CONFIG   (2'b11),
        `else
          .INT_FMT_CONFIG   (2'b01),
        `endif
          .NUM_PIPE_REGS    (MULBULKPIPENUM),
          .PIPE_CONFIG      (fpnew_pkg::DISTRIBUTED),
          .REMV_PIPE_BUBBLE (0),
          .LOCKSTEP         (1)
        ) peMulBulk (
          .clk            (clk),
          .rst_n          (rst_n),
          // Input signals
          .operands       ({blkCmd.vbInfo.vb[j], blkCmd.vaInfo.va[i]}),
          .rnd_mode       (blkCmd.vaInfo.rndMode),
          .op             (blkCmd.vaInfo.op),
          .op_mod         (blkCmd.vaInfo.opMod),
          .fsrc_fmt       (blkCmd.vaInfo.fsrcFmt),
          .isrc_fmt       (blkCmd.vaInfo.isrcFmt),
          .fdst_fmt       (blkCmd.vaInfo.fdstFmt),
          .idst_fmt       (blkCmd.vaInfo.idstFmt),
          .in_tag         ('0),
          .mask           (maskIn[i][j]),
          // Input Handshake
          .in_valid       (blkCmdVld && (|maskIn[i][j])),
          .in_ready       (),
          .flush          (flush),
          // Output signals
          .result         (mulbulkRes.res[i][j]),
          .status         (mulbulkResStatus[i][j]),
          .out_tag        (),
          // Output handshak
          .out_valid      (mulbulkOutVld[i][j]),
          .out_ready      (mulbulkShiftRdy),
          // Indication of valid data in flight
          .busy           ()
        );
      end

      assign mulbulkRes.resMask[i][j] = {4{mulbulkOutVld[i][j][MULBULKPIPENUM]}};
    end
  end

  assign mulbulkRes.tag = mulbulkTagPipe[MULBULKPIPENUM];
  assign mulbulkResVld  = mulbulkOutVld[0][0][MULBULKPIPENUM];   
  assign mulbulkShiftRdy = !stall;

  // fp status
  always_comb begin
    mulbulkRes.status = 'b0;
    for(int i=0; i<`TE(VLEN)/2*`COMPRATIO(VLEN); i++) begin
      for(int j=0; j<`TE(VLEN)/2; j++) begin
        mulbulkRes.status.OF = mulbulkRes.status.OF | mulbulkOutVld[i][j][MULBULKPIPENUM] & mulbulkResStatus[i][j].OF;
        mulbulkRes.status.NV = mulbulkRes.status.NV | mulbulkOutVld[i][j][MULBULKPIPENUM] & mulbulkResStatus[i][j].NV;
      end
    end
  end

  // output tag for RAW check
`ifndef FPGA_XILINX
  for(genvar i=1; i<=ADDERPIPENUM; i++) begin
    assign mulbulkTagOutVld[i] = mulbulkOutVld[0][0][i];
    assign mulbulkTagOut[i]    = mulbulkTagPipe[i];
  end
`endif

  // mulbulk result buffer
  logic        mulbulkCmdVld;
  MULBULKRES_t mulbulkCmd;
  logic        mulbulkCmdRdy;

  handshake_ff #(
    .T        (MULBULKRES_t)
  ) mulbulkPipe (
    .indata   (mulbulkRes),
    .invalid  (mulbulkResVld && !stall),
    .inready  (mulbulkResRdy),
    .outdata  (mulbulkCmd),
    .outvalid (mulbulkCmdVld),
    .outready (mulbulkCmdRdy),
    .c        (flush),
    .clk      (clk), 
    .rst_n    (rst_n) 
  );

// Adder
  ADDERTAG_t                                                                 adderTagIn;
  logic                                                                      adderRdy;
  logic [`TE(VLEN)/2*`COMPRATIO(VLEN)-1:0][`TE(VLEN)/2-1:0][ADDERPIPENUM:1]  adderOutVld;
  logic [`TE(VLEN)/2*`COMPRATIO(VLEN)-1:0][`TE(VLEN)/2-1:0]                  adderResVld;  
  logic                                                                      adderResRdy;
  logic                                                                      adderShiftRdy;
  logic [`TE(VLEN)/2*`COMPRATIO(VLEN)-1:0][`TE(VLEN)/2-1:0][`WORD_WIDTH-1:0] adderRes;
  fpnew_pkg::status_t [`TE(VLEN)/2*`COMPRATIO(VLEN)-1:0][`TE(VLEN)/2-1:0]    adderStatus;
  ADDERTAG_t [ADDERPIPENUM:1]                                                adderTagOut;
  ADDERTAG_t                                                                 adderResTag;
  logic                                                                      adderBusy;

  // handshake
  assign mulbulkCmdRdy = adderRdy;

  // read the operands from MT
`ifdef FPGA_XILINX
  zvt_pe_block_fpga #(.VLEN(VLEN), .PC_WIDTH(PC_WIDTH), .BLKID(BLKID)) u_pe_blk_fpga (.*);
`else
`ifdef TB_SUPPORT
  assign readPc = mulbulkCmd.tag.uop_pc;
`endif

  always_comb begin
    if(mulbulkCmdVld) begin
      for(int i=0; i<`TE(VLEN)/4*`COMPRATIO(VLEN); i++) begin: SubtileRow
        for(int j=0; j<`TE(VLEN)/8; j++) begin: SubtileCol
          readMtIdx[(`TE(VLEN)/4*i)+(2*j)  ] = {mulbulkCmd.tag.readMtIdx[3:2], BLKID[1], 1'b0};
          readMtIdx[(`TE(VLEN)/4*i)+(2*j+1)] = {mulbulkCmd.tag.readMtIdx[3:2], BLKID[1], 1'b1};
          readSubIdx[(`TE(VLEN)/4*i)+(2*j)  ] = ($clog2(`NUM_SUBTILE(VLEN)))'((`TE(VLEN)/8)*BLKID[0]+(`TE(VLEN)/4*`COMPRATIO(VLEN)*mulbulkCmd.tag.readMtId+i)*(`TE(VLEN)/4)+j); 
          readSubIdx[(`TE(VLEN)/4*i)+(2*j+1)] = ($clog2(`NUM_SUBTILE(VLEN)))'((`TE(VLEN)/8)*BLKID[0]+(`TE(VLEN)/4*`COMPRATIO(VLEN)*mulbulkCmd.tag.readMtId+i)*(`TE(VLEN)/4)+j);
        end
      end
    end else begin
      readMtIdx = 'b0;
      readSubIdx = 'b0;
    end
  end
`endif

  // reorder the operands
  logic [`TE(VLEN)/2*`COMPRATIO(VLEN)-1:0][`TE(VLEN)/2-1:0][`WORD_WIDTH-1:0]  operands;

  always_comb begin
    for(int i=0; i<`TE(VLEN)/2*`COMPRATIO(VLEN); i++) begin: blkRow
      for(int j=0; j<`TE(VLEN)/2; j++) begin: blkCol
        operands[i][j] = readData[(`TE(VLEN)/4)*(i/2)+(j/2)][`WORD_WIDTH*{i[0], j[0]} +: `WORD_WIDTH];
      end
    end
  end

`ifdef TB_SUPPORT
  assign adderTagIn.uop_pc     = mulbulkCmd.tag.uop_pc;
`endif
  assign adderTagIn.status     = mulbulkCmd.status;
  assign adderTagIn.writeMtIdx = mulbulkCmd.tag.readMtIdx;
  assign adderTagIn.writeMtId  = mulbulkCmd.tag.readMtId;
  assign adderTagIn.lastUopVld = mulbulkCmd.tag.lastUopVld;

  // adder
  for(genvar i=0; i<`TE(VLEN)/2*`COMPRATIO(VLEN); i++) begin: adderRow
    for(genvar j=0; j<`TE(VLEN)/2; j++) begin: adderCol
      if((i==0)&(j==0)) begin
        zvt_pe_adder #(
          .NUM_PIPE_REGS    (ADDERPIPENUM),
          .PIPE_CONFIG      (fpnew_pkg::DISTRIBUTED),  
          .TAG_TYPE         (ADDERTAG_t),
          .REMV_PIPE_BUBBLE (0),
          .LOCKSTEP         (1)
        ) peAdder (
          .clk              (clk),
          .rst_n            (rst_n),
          .operands         ({operands[i][j], mulbulkCmd.res[i][j]}),  
          .rnd_mode         (mulbulkCmd.tag.rndMode),  
          .op_mod           ('0), 
          .op               (mulbulkCmd.tag.op==FPMUL),         
          .in_tag           (adderTagIn),        
          .in_valid         (mulbulkCmdVld & &mulbulkCmd.resMask[i][j]),  
          .in_ready         (adderRdy),
          .flush            (flush),      
          .result           (adderRes[i][j]),   
          .status           (adderStatus[i][j]),     
          .out_tag          (adderTagOut),        
          .out_valid        (adderOutVld[i][j]),
          .out_ready        (adderShiftRdy),
          .busy             (adderBusy)
        );
      end else begin
        zvt_pe_adder #(
          .NUM_PIPE_REGS    (ADDERPIPENUM),
          .PIPE_CONFIG      (fpnew_pkg::DISTRIBUTED),
          .REMV_PIPE_BUBBLE (0),
          .LOCKSTEP         (1)
        ) peAdder (
          .clk              (clk),
          .rst_n            (rst_n),
          .operands         ({operands[i][j], mulbulkCmd.res[i][j]}),   
          .rnd_mode         (mulbulkCmd.tag.rndMode),   
          .op_mod           ('0),
          .op               (mulbulkCmd.tag.op==FPMUL),         
          .in_tag           ('0),        
          .in_valid         (mulbulkCmdVld & &mulbulkCmd.resMask[i][j]),  
          .in_ready         (),
          .flush            (flush),      
          .result           (adderRes[i][j]),   
          .status           (adderStatus[i][j]),      
          .out_tag          (),        
          .out_valid        (adderOutVld[i][j]),
          .out_ready        (adderShiftRdy),
          .busy             ()
        ); 
      end
    end
  end

  // adder output valid
  generate 
    for(genvar i=0; i<`TE(VLEN)/2*`COMPRATIO(VLEN); i++) begin: gen_res_vld_i
      for(genvar j=0; j<`TE(VLEN)/2; j++) begin: gen_res_vld_j
        assign adderResVld[i][j] = adderOutVld[i][j][ADDERPIPENUM];
      end
    end
  endgenerate

  assign adderResTag = adderTagOut[ADDERPIPENUM];

  assign adderShiftRdy = !stall;

  // fp status
  always_comb begin
    fpexp    = 'b0;
    fpexp.of = adderResVld[0][0] & adderResTag.status.OF;
    fpexp.nv = adderResVld[0][0] & adderResTag.status.NV;
    for(int i=0; i<`TE(VLEN)/2*`COMPRATIO(VLEN); i++) begin
      for(int j=0; j<`TE(VLEN)/2; j++) begin
        fpexp.of = fpexp.of | adderResVld[i][j] & adderStatus[i][j].OF;
        fpexp.nv = fpexp.nv | adderResVld[i][j] & adderStatus[i][j].NV;
      end
    end
  end

  assign fpexpVld    = |fpexp;
  assign adderResRdy = !stall;

// write Mt
  always_comb begin
  `ifdef TB_SUPPORT
    writePc     = adderResTag.uop_pc;
  `endif
    writeEn     = 'b0; 
    writeMtIdx  = 'b0;
    writeSubIdx = 'b0;
    writeData   = 'b0; 

    for(int i=0; i<`TE(VLEN)/2*`COMPRATIO(VLEN); i++) begin
      for(int j=0; j<`TE(VLEN)/2; j++) begin
        writeMtIdx[(`TE(VLEN)/4)*(i/2)+(j/2)] = {adderResTag.writeMtIdx[3:2], BLKID[1], j[1]};
        // Stripmine subIdx by writeMtId so multi-cycle (tm > TE/2*COMPRATIO)
        // dispatches land in different subtiles. The original `*+i/2`
        // collapsed to 0 for i<2 (i/2=0), so cnt=1+ would overwrite cnt=0.
        // Matches the symmetric READ formula at line ~246.
        writeSubIdx[(`TE(VLEN)/4)*(i/2)+(j/2)] = ($clog2(`NUM_SUBTILE(VLEN)))'(`TE(VLEN)/8)*BLKID[0]+
                                           (`TE(VLEN)/4)*(`TE(VLEN)/4*`COMPRATIO(VLEN)*adderResTag.writeMtId+i/2)+(j/4);
        writeEn[(`TE(VLEN)/4)*(i/2)+(j/2)][{i[0],j[0]}*4 +: 4] = {4{adderResVld[i][j]&&adderResRdy}};
        writeData[(`TE(VLEN)/4)*(i/2)+(j/2)][{i[0],j[0]}*`WORD_WIDTH +: `WORD_WIDTH] = adderRes[i][j];
      end
    end
  end

  // retire
  assign blkRtVld         = adderResVld[0][0] && adderResRdy && adderResTag.lastUopVld;
`ifdef RVVI_ON
  assign blkRtInfo.uop_pc = adderResVld[0][0] ? adderResTag.uop_pc : 'b0;
  assign blkRtInfo.mtIdx  = adderResVld[0][0] ? adderResTag.writeMtIdx : 'b0;
  assign blkRtInfo.status = (adderResVld[0][0] && adderResRdy) ? fpexp : 'b0;
`endif

  // busy
  assign busy = mulbulkBusy || mulbulkCmdVld || adderBusy;

endmodule
