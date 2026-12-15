`ifndef HDL_VERILOG_RVV_DESIGN_RVV_SVH
`include "rvv_backend.svh"
`endif

// TODO: tail process.

module zvt_pe_array#(
  parameter int unsigned VLEN = `VLEN,
  parameter int unsigned PC_WIDTH = `PC_WIDTH,
  localparam type ZVT_RS_t = `ZVT_RS_t(VLEN, PC_WIDTH),
  localparam type PEVAINFO_t = `PEVAINFO_t(VLEN, PC_WIDTH),
  localparam type PEVBINFO_t = `PEVBINFO_t(VLEN),
  localparam type BLKCMD_t = `BLKCMD_t(VLEN, PC_WIDTH),
`ifdef RVVI_ON
  localparam type PE_RTINFO_t = `PE_RTINFO_t(PC_WIDTH),
`endif
  localparam type MULBULKTAG_t = `MULBULKTAG_t(VLEN, PC_WIDTH),

  parameter MULBULKPIPENUM = 32'd3,
  parameter ADDERPIPENUM   = 32'd3
) (
  clk,
  rst_n,
  peCmdVld,
  peCmd,
  peCmdRdy,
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
  peRtVld,
`ifdef RVVI_ON
  peRtInfo,
`endif
  flush,
  busy
);

// interface signals
  input  logic                              clk;
  input  logic                              rst_n;
  // Command
  input  logic    [`ZVT_LMUL(VLEN)-1:0]     peCmdVld;
  input  ZVT_RS_t [`ZVT_LMUL(VLEN)-1:0]     peCmd;
  output logic    [`ZVT_LMUL(VLEN)-1:0]     peCmdRdy;
  // MT accessing
  output logic [`NUM_BLK-1:0][`NUM_BLKPORT(VLEN)-1:0][$clog2(`NUM_MT)-1:0]            readMtIdx;
  output logic [`NUM_BLK-1:0][`NUM_BLKPORT(VLEN)-1:0][$clog2(`NUM_SUBTILE(VLEN))-1:0] readSubIdx;
  input  logic [`NUM_BLK-1:0][`NUM_BLKPORT(VLEN)-1:0][`SUBTILE_SIZE*8-1:0]            readData;  
`ifdef TB_SUPPORT
  output logic [`NUM_BLK-1:0][PC_WIDTH-1:0]                                           readPc;
  output logic [`NUM_BLK-1:0][PC_WIDTH-1:0]                                           writePc;
`endif
  output logic [`NUM_BLK-1:0][`NUM_BLKPORT(VLEN)-1:0][`SUBTILE_SIZE-1:0]              writeEn;  
  output logic [`NUM_BLK-1:0][`NUM_BLKPORT(VLEN)-1:0][$clog2(`NUM_MT)-1:0]            writeMtIdx;
  output logic [`NUM_BLK-1:0][`NUM_BLKPORT(VLEN)-1:0][$clog2(`NUM_SUBTILE(VLEN))-1:0] writeSubIdx;
  output logic [`NUM_BLK-1:0][`NUM_BLKPORT(VLEN)-1:0][`SUBTILE_SIZE*8-1:0]            writeData;  
  // floating-point status
  output logic                              fpexpVld;
  output RVFEXP_t                           fpexp;
  input  logic                              fpexpRdy;
  // retiring informaiton
  output logic [`NUM_BLK-1:0]               peRtVld;
`ifdef RVVI_ON
  output PE_RTINFO_t [`NUM_BLK-1:0]         peRtInfo;
`endif
  // control&status  
  input  logic                              flush;
  output logic                              busy;

// -------------- code start --------------------
  // source operands
  logic [`TE(VLEN)-1:0]                    tailTm, tailTmTmp;
  logic [`TE(VLEN)-1:0]                    tailTn, tailTnTmp;
  logic [`TE(VLEN)/2-1:0][`WORD_WIDTH-1:0] vaGroupLo, vaGroupHi;
  logic [`TE(VLEN)/2-1:0][3:0]             vaMaskLo, vaMaskHi;  
  logic [`TE(VLEN)/2-1:0][`WORD_WIDTH-1:0] vbGroupLo, vbGroupHi;
  logic [`TE(VLEN)/2-1:0][3:0]             vbMaskLo, vbMaskHi; 

  barrel_shifter #(.DATA_WIDTH(`TE(VLEN)))
    tm_tail (.din((`TE(VLEN))'('1)), .shift_amount(peCmd[0].tm[$clog2(`TE(VLEN))-1:0]), .shift_mode(2'b00), .dout(tailTmTmp));
  barrel_shifter #(.DATA_WIDTH(`TE(VLEN)))
    tn_tail (.din((`TE(VLEN))'('1)), .shift_amount(peCmd[0].vl[$clog2(`TE(VLEN))-1:0]), .shift_mode(2'b00), .dout(tailTnTmp));

  assign tailTm = {`TE(VLEN){!peCmd[0].tm[$clog2(`TE(VLEN))]}} & tailTmTmp;
  assign tailTn = {`TE(VLEN){!peCmd[0].vl[$clog2(`TE(VLEN))]}} & tailTnTmp;

  always_comb begin
    for(int i=0; i<`TE(VLEN)/2; i++) begin
      vaMaskLo[i] = {4{!tailTm[i]}};
      vbMaskLo[i] = {4{!tailTn[i]}};
      vaMaskHi[i] = {4{!tailTm[i+`TE(VLEN)/2]}};
      vbMaskHi[i] = {4{!tailTn[i+`TE(VLEN)/2]}};

      case(peCmd[0].sew)
        SEW16: begin
          if(peCmd[0].tk==3'd1) begin
            vaMaskLo[i] = {2'b0, {2{!tailTm[i]}}};
            vbMaskLo[i] = {2'b0, {2{!tailTn[i]}}};
            vaMaskHi[i] = {2'b0, {2{!tailTm[i+`TE(VLEN)/2]}}};
            vbMaskHi[i] = {2'b0, {2{!tailTn[i+`TE(VLEN)/2]}}};
          end
        end
        SEW8: begin
          if(peCmd[0].tk==3'd1) begin
            vaMaskLo[i] = {3'b0, {!tailTm[i]}};
            vbMaskLo[i] = {3'b0, {!tailTn[i]}};
            vaMaskHi[i] = {3'b0, {!tailTm[i+`TE(VLEN)/2]}};
            vbMaskHi[i] = {3'b0, {!tailTn[i+`TE(VLEN)/2]}};
          end
          else if(peCmd[0].tk==3'd2) begin
            vaMaskLo[i] = {2'b0, {2{!tailTm[i]}}};
            vbMaskLo[i] = {2'b0, {2{!tailTn[i]}}};
            vaMaskHi[i] = {2'b0, {2{!tailTm[i+`TE(VLEN)/2]}}};
            vbMaskHi[i] = {2'b0, {2{!tailTn[i+`TE(VLEN)/2]}}};
          end
          else if(peCmd[0].tk==3'd3) begin
            vaMaskLo[i] = {1'b0, {3{!tailTm[i]}}};
            vbMaskLo[i] = {1'b0, {3{!tailTn[i]}}};
            vaMaskHi[i] = {1'b0, {3{!tailTm[i+`TE(VLEN)/2]}}};
            vbMaskHi[i] = {1'b0, {3{!tailTn[i+`TE(VLEN)/2]}}};
          end
        end
      endcase
    end
  end

  always_comb begin
    case(peCmd[0].sew)
      SEW8: begin
        for(int i=0; i<`TE(VLEN)/2; i++) begin
          vaGroupLo[i] = {peCmd[3].vs2_data[i*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[2].vs2_data[i*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[1].vs2_data[i*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[0].vs2_data[i*`BYTE_WIDTH+:`BYTE_WIDTH]};
          vbGroupLo[i] = {peCmd[3].vs1_data[i*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[2].vs1_data[i*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[1].vs1_data[i*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[0].vs1_data[i*`BYTE_WIDTH+:`BYTE_WIDTH]};

          vaGroupHi[i] = {peCmd[3].vs2_data[(i+`TE(VLEN)/2)*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[2].vs2_data[(i+`TE(VLEN)/2)*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[1].vs2_data[(i+`TE(VLEN)/2)*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[0].vs2_data[(i+`TE(VLEN)/2)*`BYTE_WIDTH+:`BYTE_WIDTH]};
          vbGroupHi[i] = {peCmd[3].vs1_data[(i+`TE(VLEN)/2)*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[2].vs1_data[(i+`TE(VLEN)/2)*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[1].vs1_data[(i+`TE(VLEN)/2)*`BYTE_WIDTH+:`BYTE_WIDTH],
                          peCmd[0].vs1_data[(i+`TE(VLEN)/2)*`BYTE_WIDTH+:`BYTE_WIDTH]};
        end
      end
      SEW16: begin
        for(int i=0; i<`TE(VLEN)/2; i++) begin
          vaGroupLo[i] = {peCmd[2].vs2_data[i*`HWORD_WIDTH+:`HWORD_WIDTH],
                          peCmd[0].vs2_data[i*`HWORD_WIDTH+:`HWORD_WIDTH]};
          vbGroupLo[i] = {peCmd[2].vs1_data[i*`HWORD_WIDTH+:`HWORD_WIDTH],
                          peCmd[0].vs1_data[i*`HWORD_WIDTH+:`HWORD_WIDTH]};

          vaGroupHi[i] = {peCmd[3].vs2_data[i*`HWORD_WIDTH+:`HWORD_WIDTH],
                          peCmd[1].vs2_data[i*`HWORD_WIDTH+:`HWORD_WIDTH]};
          vbGroupHi[i] = {peCmd[3].vs1_data[i*`HWORD_WIDTH+:`HWORD_WIDTH],
                          peCmd[1].vs1_data[i*`HWORD_WIDTH+:`HWORD_WIDTH]};            
        end         
      end
      // SEW32
      default: begin    
        vaGroupHi = {peCmd[3].vs2_data,
                     peCmd[2].vs2_data};
        vaGroupLo = {peCmd[1].vs2_data,
                     peCmd[0].vs2_data};

        vbGroupHi = {peCmd[3].vs1_data,
                     peCmd[2].vs1_data};
        vbGroupLo = {peCmd[1].vs1_data,
                     peCmd[0].vs1_data};
      end
    endcase
  end
  
  // control logic
  logic        [`NUM_BLK-1:0][ADDERPIPENUM:1] mulbulkTagOutVld;
  MULBULKTAG_t [`NUM_BLK-1:0][ADDERPIPENUM:1] mulbulkTagOut;
  logic                                       hitRaw; 
  logic                                       canStart;
  logic [$clog2(`TE(VLEN)):0]                 tmsub1, tnsub1;
  logic [$clog2(`PROCESS_DELAY(VLEN))-1:0]    cnt, cntMax00, cntMax10;
  logic                                       cntEn, cntCr;
  logic                                       gstall;
  logic                                       vaHiActive, vbHiActive;
  logic                                       pipeLaEn, pipeHa0En, pipeHa1En, pipeLbEn, pipeHb0En, pipeHb1En;
  logic                                       pipeLaVld, pipeHa0Vld, pipeHa1Vld, pipeLbVld, pipeHb0Vld, pipeHb1Vld;
  // information
  PEVAINFO_t                                  vaInfoLo, vaInfoHi, vaInfoLoD1, vaInfoHiD1, vaInfoHiD2;
  PEVBINFO_t                                  vbInfoLo, vbInfoHi, vbInfoLoD1, vbInfoHiD1, vbInfoHiD2;
  logic     [`NUM_BLK-1:0]                    blkCmdVld;
  BLKCMD_t  [`NUM_BLK-1:0]                    blkCmd;
  logic     [`NUM_BLK-1:0]                    blkCmdRdy;

  // check RAW
  always_comb begin
    hitRaw = 'b0;
    for (int i=1;i<=ADDERPIPENUM;i++) begin
      hitRaw = hitRaw ||(cnt == 'b0) && 
                         mulbulkTagOutVld[0][i] &&
                        (mulbulkTagOut[0][i].readMtIdx == peCmd[0].dst_index[4:1]) &&
                        (mulbulkTagOut[0][i].readMtId == 'b0);
    end
  end

  // ready to start up. 
  assign canStart = &peCmdVld[3:0] && peCmd[0].first_uop_valid && peCmd[3].last_uop_valid & !hitRaw;
  assign peCmdRdy = {4{canStart && cntCr && blkCmdRdy[0]}};

  // counter
  cdffr #(.T(logic [$clog2(`PROCESS_DELAY(VLEN))-1:0]))
  counter (.q(cnt), .clk(clk), .rst_n(rst_n), .e(cntEn), .c(cntCr && cntEn), .d(cnt+($clog2(`PROCESS_DELAY(VLEN)))'('d1)));
  
  assign tmsub1   = peCmd[0].tm - 'd1;
  assign tnsub1   = peCmd[0].vl - 'd1;
  assign cntMax00 = tmsub1[$clog2(`TE(VLEN))-1] ? ($clog2(`PROCESS_DELAY(VLEN)))'(`PROCESS_DELAY(VLEN)-1) : tmsub1[$clog2(`TE(VLEN)/2)-1:$clog2(`TE(VLEN)/2*`COMPRATIO(VLEN))];
  assign cntCr    = cnt == cntMax00;
  assign cntEn    = canStart && blkCmdRdy[0];

  // block 1
  assign vbHiActive = tnsub1[$clog2(`TE(VLEN))-1];
  assign pipeLaEn   = cntEn & vbHiActive;
  assign pipeHb0En  = cntEn & vbHiActive;
  // block 2
  assign vaHiActive = tmsub1[$clog2(`TE(VLEN))-1];
  assign cntMax10   = tmsub1[$clog2(`TE(VLEN)/2)-1:$clog2(`TE(VLEN)/2*`COMPRATIO(VLEN))];
  assign pipeHa0En  = cntEn & vaHiActive & (cnt<=cntMax10);
  assign pipeLbEn   = cntEn & vaHiActive;
  // block 3
  assign pipeHa1En  = pipeHa0Vld & pipeHb0Vld;
  assign pipeHb1En  = pipeHa0Vld & pipeHb0Vld;

`ifdef TB_SUPPORT
  assign vaInfoLo.uop_pc     = peCmd[0].uop_pc;
  assign vaInfoHi.uop_pc     = peCmd[0].uop_pc;
`endif 
  assign vaInfoLo.rndMode    = peCmd[0].rndMode;
  assign vaInfoHi.rndMode    = peCmd[0].rndMode;
  assign vaInfoLo.readMtIdx  = peCmd[0].dst_index[4:1];
  assign vaInfoHi.readMtIdx  = peCmd[0].dst_index[4:1];
  assign vaInfoLo.readMtId   = cnt;
  assign vaInfoHi.readMtId   = cnt;
  assign vaInfoLo.lastUopVld = cntCr;
  assign vaInfoHi.lastUopVld = (cnt == cntMax10);

  always_comb begin
    vaInfoLo.op      = INTMUL;
    vaInfoHi.op      = INTMUL;
    vaInfoLo.opMod   = 'b0;
    vaInfoHi.opMod   = 'b0;
    vaInfoLo.fsrcFmt = fpnew_pkg::FP32;
    vaInfoHi.fsrcFmt = fpnew_pkg::FP32;
    vaInfoLo.isrcFmt = fpnew_pkg::INT32;
    vaInfoHi.isrcFmt = fpnew_pkg::INT32;
    vaInfoLo.fdstFmt = fpnew_pkg::FP32;
    vaInfoHi.fdstFmt = fpnew_pkg::FP32;
    vaInfoLo.idstFmt = fpnew_pkg::INT32;
    vaInfoHi.idstFmt = fpnew_pkg::INT32;

    case(peCmd[0].uop_funct3)
      OPIVV: begin
        vaInfoLo.op      = peCmd[0].dst_index[0] ? INTMUL : UINTMUL;
        vaInfoHi.op      = peCmd[0].dst_index[0] ? INTMUL : UINTMUL;
        vaInfoLo.opMod   = peCmd[0].altfmt;
        vaInfoHi.opMod   = peCmd[0].altfmt;
      `ifdef ZVTI16I32MM_ON
        vaInfoLo.isrcFmt = peCmd[0].sew==SEW16 ? fpnew_pkg::INT16 : fpnew_pkg::INT8;
        vaInfoHi.isrcFmt = peCmd[0].sew==SEW16 ? fpnew_pkg::INT16 : fpnew_pkg::INT8;
      `else
        vaInfoLo.isrcFmt = fpnew_pkg::INT8;
        vaInfoHi.isrcFmt = fpnew_pkg::INT8;
      `endif
        vaInfoLo.idstFmt = fpnew_pkg::INT32;
        vaInfoHi.idstFmt = fpnew_pkg::INT32;        
      end
      OPFVV: begin
        vaInfoLo.op      = FPMUL;
        vaInfoHi.op      = FPMUL;
      `ifdef ZVTBF16FMM_ON
        vaInfoLo.fsrcFmt = peCmd[0].sew==SEW16 ? fpnew_pkg::FP16ALT : fpnew_pkg::FP32;
        vaInfoHi.fsrcFmt = peCmd[0].sew==SEW16 ? fpnew_pkg::FP16ALT : fpnew_pkg::FP32;
      `else
        vaInfoLo.fsrcFmt = fpnew_pkg::FP32;
        vaInfoHi.fsrcFmt = fpnew_pkg::FP32;
      `endif
        vaInfoLo.fdstFmt = fpnew_pkg::FP32;
        vaInfoHi.fdstFmt = fpnew_pkg::FP32;
      end
    endcase
  end
  
  // M-direction stripmining: vaInfo.va only carries ROWS_PER_CNT = TE/2*COMPRATIO
  // rows per cycle. The pe_array advances cnt to walk through tm rows in
  // ROWS_PER_CNT-sized chunks; this mux picks the correct chunk of vaGroup{Lo,Hi}
  // for the current cnt. Without this slice, every cnt cycle re-multiplied
  // rows 0..ROWS_PER_CNT-1.
  localparam ROWS_PER_CNT = `TE(VLEN)/2*`COMPRATIO(VLEN);
  always_comb begin
    for (int k = 0; k < ROWS_PER_CNT; k++) begin
      vaInfoLo.va[k]     = vaGroupLo[k + ROWS_PER_CNT * cnt];
      vaInfoLo.vaMask[k] = vaMaskLo[ k + ROWS_PER_CNT * cnt];
      vaInfoHi.va[k]     = vaGroupHi[k + ROWS_PER_CNT * cnt];
      vaInfoHi.vaMask[k] = vaMaskHi[ k + ROWS_PER_CNT * cnt];
    end
  end
  assign vbInfoLo.vb     = vbGroupLo;
  assign vbInfoLo.vbMask = vbMaskLo;
  assign vbInfoHi.vb     = vbGroupHi;
  assign vbInfoHi.vbMask = vbMaskHi;
  
  // systolic pipeline register
  edff regLaVld  (.q(pipeLaVld), .clk(clk), .rst_n(rst_n), .e(!gstall), .d(pipeLaEn));
  edff regHa0Vld (.q(pipeHa0Vld), .clk(clk), .rst_n(rst_n), .e(!gstall), .d(pipeHa0En));
  edff regHa1Vld (.q(pipeHa1Vld), .clk(clk), .rst_n(rst_n), .e(!gstall), .d(pipeHa1En));
  edff regLbVld  (.q(pipeLbVld), .clk(clk), .rst_n(rst_n), .e(!gstall), .d(pipeLbEn));
  edff regHb0Vld (.q(pipeHb0Vld), .clk(clk), .rst_n(rst_n), .e(!gstall), .d(pipeHb0En));
  edff regHb1Vld (.q(pipeHb1Vld), .clk(clk), .rst_n(rst_n), .e(!gstall), .d(pipeHb1En));

  edff #(.T(PEVAINFO_t)) regLaData  (.q(vaInfoLoD1), .clk(clk), .rst_n(rst_n), .e(pipeLaEn  && !gstall), .d(vaInfoLo));
  edff #(.T(PEVAINFO_t)) regHa0Data (.q(vaInfoHiD1), .clk(clk), .rst_n(rst_n), .e(pipeHa0En && !gstall), .d(vaInfoHi));
  edff #(.T(PEVAINFO_t)) regHa1Data (.q(vaInfoHiD2), .clk(clk), .rst_n(rst_n), .e(pipeHa1En && !gstall), .d(vaInfoHiD1));
  edff #(.T(PEVBINFO_t)) regLbData  (.q(vbInfoLoD1), .clk(clk), .rst_n(rst_n), .e(pipeLbEn  && (cnt=='d0) && !gstall), .d(vbInfoLo));
  edff #(.T(PEVBINFO_t)) regHb0Data (.q(vbInfoHiD1), .clk(clk), .rst_n(rst_n), .e(pipeHb0En && (cnt=='d0) && !gstall), .d(vbInfoHi));
  edff #(.T(PEVBINFO_t)) regHb1Data (.q(vbInfoHiD2), .clk(clk), .rst_n(rst_n), .e(pipeHb1En && (cnt=='d1) && !gstall), .d(vbInfoHiD1));

  // Block Command
  assign blkCmdVld[0] = canStart   && blkCmdRdy[0];
  assign blkCmdVld[1] = pipeLaVld  && pipeHb0Vld && blkCmdRdy[1];
  assign blkCmdVld[2] = pipeHa0Vld && pipeLbVld  && blkCmdRdy[2];
  assign blkCmdVld[3] = pipeHa1Vld && pipeHb1Vld && blkCmdRdy[3];

  assign blkCmd[0].vaInfo = vaInfoLo;
  assign blkCmd[0].vbInfo = vbInfoLo;
  assign blkCmd[1].vaInfo = vaInfoLoD1;
  assign blkCmd[1].vbInfo = vbInfoHiD1;
  assign blkCmd[2].vaInfo = vaInfoHiD1;
  assign blkCmd[2].vbInfo = vbInfoLoD1;
  assign blkCmd[3].vaInfo = vaInfoHiD2;
  assign blkCmd[3].vbInfo = vbInfoHiD2;

// pe block
  logic    [`NUM_BLK-1:0] fpexpBlkVld;
  RVFEXP_t [`NUM_BLK-1:0] fpexpBlk;
  logic    [`NUM_BLK-1:0] blkBusy;

// Per-block retire: one in-order completion pulse per instruction per block; a block
// that does not take part in an instruction completes it at the head of its queue.
  typedef struct packed {
    logic                       act;
    logic [$clog2(`NUM_MT)-1:0] mtIdx;
  `ifdef TB_SUPPORT
    logic [PC_WIDTH-1:0]        pc;
  `endif
  } RTACT_t;

  logic   [`NUM_BLK-1:0]       blkRtVldRaw;
  logic   [`NUM_BLK-1:0]       rtActEmpty;
  logic   [`NUM_BLK-1:0]       rtActSynth;
  RTACT_t [`NUM_BLK-1:0]       rtActHead;
  RTACT_t                      rtActIn [`NUM_BLK-1:0];
`ifdef RVVI_ON
  PE_RTINFO_t [`NUM_BLK-1:0]   blkRtInfoRaw;
`endif
  logic                        instAccept;
  assign instAccept = canStart && cntCr && blkCmdRdy[0];

  for(genvar i=0; i<`NUM_BLK; i++) begin: rtTrack
    always_comb begin
      rtActIn[i].act   = (i==0) ? 1'b1 : (i==1) ? vbHiActive : (i==2) ? vaHiActive : (vaHiActive && vbHiActive);
      rtActIn[i].mtIdx = peCmd[0].dst_index[4:1];
    `ifdef TB_SUPPORT
      rtActIn[i].pc    = peCmd[0].uop_pc;
    `endif
    end

    multi_fifo #(
      .T            (RTACT_t),
      .M            (1),
      .N            (1),
      .DEPTH        (8),
      .ASYNC_RSTN   (1'b1)
    ) rtActQ (
      .clk          (clk),
      .rst_n        (rst_n),
      .push         (instAccept),
      .datain       (rtActIn[i]),
      .pushRdy      (),
      .pop          (peRtVld[i]),
      .dataout      (rtActHead[i]),
      .full         (),
      .almost_full  (),
      .empty        (),
      .almost_empty (rtActEmpty[i]),
      .fifo_data    (),
      .wptr         (),
      .rptr         (),
      .entry_count  (),
      .clear        (flush)
    );

    assign rtActSynth[i] = !rtActEmpty[i] && !rtActHead[i].act;
    assign peRtVld[i]    = rtActSynth[i] | blkRtVldRaw[i];
  `ifdef RVVI_ON
    always_comb begin
      peRtInfo[i] = blkRtInfoRaw[i];
      if(rtActSynth[i]) begin
      `ifdef TB_SUPPORT
        peRtInfo[i].uop_pc = rtActHead[i].pc;
      `endif
        peRtInfo[i].mtIdx  = rtActHead[i].mtIdx;
        peRtInfo[i].status = 'b0;
      end
    end
  `endif
  end


  for(genvar i=0; i<`NUM_BLK; i++) begin: peBlkID
    zvt_pe_block #(
      .VLEN             (VLEN),
      .PC_WIDTH         (PC_WIDTH),
      .MULBULKPIPENUM   (MULBULKPIPENUM),
      .ADDERPIPENUM     (ADDERPIPENUM),
      .BLKID            (2'(i))
    ) peBlock (
      .clk              (clk),
      .rst_n            (rst_n),
      .blkCmdVld        (blkCmdVld[i]),
      .blkCmd           (blkCmd[i]),
      .blkCmdRdy        (blkCmdRdy[i]),
      .mulbulkTagOutVld (mulbulkTagOutVld[i]),
      .mulbulkTagOut    (mulbulkTagOut[i]),
      .readMtIdx        (readMtIdx[i]),
      .readSubIdx       (readSubIdx[i]),
      .readData         (readData[i]),  
    `ifdef TB_SUPPORT
      .readPc           (readPc[i]),
      .writePc          (writePc[i]),
    `endif
      .writeEn          (writeEn[i]),  
      .writeMtIdx       (writeMtIdx[i]),
      .writeSubIdx      (writeSubIdx[i]),
      .writeData        (writeData[i]),  
      .fpexpVld         (fpexpBlkVld[i]),
      .fpexp            (fpexpBlk[i]),
      .fpexpRdy         (fpexpRdy),
      .stall            (gstall),
      .blkRtVld         (blkRtVldRaw[i]),
    `ifdef RVVI_ON
      .blkRtInfo        (blkRtInfoRaw[i]),
    `endif
      .flush            (flush),
      .busy             (blkBusy[i])
    );
  end

// floating-point exceptions.
  assign gstall = fpexpVld && !fpexpRdy;

  always_comb begin
    fpexpVld = |fpexpBlkVld;
    fpexp    = 'b0;

    for(int i=0; i<`NUM_BLK; i++) begin
      fpexp.of = fpexp.of | (fpexpBlkVld[i] && fpexpBlk[i].of);
      fpexp.nv = fpexp.nv | (fpexpBlkVld[i] && fpexpBlk[i].nv);
    end
  end

// busy
  assign busy = |blkBusy;

endmodule
