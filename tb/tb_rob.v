//==============================================================================
// Testbench do ROB
//
// O despacho (despacha), os caminhos (writeback), o Load Buffer (lrid,
// lb_done, lb_dado) e o banco (vb*) são simulados aqui. dst: 000 banco,
// 010 Load, 100 Store.
//
// Testes:
//    1-3. alocação de 3, 2 e 1 instruções (rob_tail)
//    4.   três prontas commitam juntas, em ordem, com o resultado
//    5.   pronta fora de ordem espera a mais antiga; depois as duas commitam
//    6.   Load: o wb traz o endereço (para o Load Buffer), o commit espera o
//         lb_done e sai com o dado
//    7.   reset esvazia o ROB
//    8-9. stop com 30 ocupadas; com stop nada é alocado
//    10.  depois dos commits o stop cai e a alocação volta
//    11.  recuperação: tail volta para B+1, mais novas limpas, alocação do
//         ciclo ignorada, resultados atrasados ignorados, flush de desvio
//         descartado ignorado
//    12.  wb no mesmo ciclo do flush
//    13.  flush com volta do head (31 -> 0)
//    14.  commit e flush no mesmo ciclo
//    15.  consulta de operandos: produtor mais recente, rs = 0, banco, Store
//         não produz, Load só com o dado, commit
//    16.  bypass do wb na consulta (portas 1 a 3; Load não)
//
// Para gerar formas de onda: vvp ... +vcd (grava rob.vcd).
//==============================================================================
module tb_rob();

reg clk, rst;

reg [2:0]  v;
reg [2:0]  dst1, dst2, dst3;
reg [4:0]  rd1, rd2, rd3;

reg [2:0]  wb;
reg [4:0]  rid1, rid2, rid3;
reg [31:0] r1, r2, r3;

// Dummy — Load Buffer
reg  [4:0]  lrid_dummy;
wire        lready;
wire [31:0] laddr;
reg         lb_done;
reg  [4:0]  lb_rid;
reg  [31:0] lb_dado;

// Saídas do ROB
wire [2:0]  cdst1, cdst2, cdst3;
wire [4:0]  crid1, crid2, crid3;
wire [31:0] cr1, cr2, cr3;
wire        stop;
wire [4:0]  rob_tail;

// Consulta de operandos
reg  [4:0]  qrid1, qrid2, qrid3;
reg  [4:0]  qrs1_1, qrs1_2, qrs1_3, qrs2_1, qrs2_2, qrs2_3;
reg  [31:0] vb1_1, vb1_2, vb1_3, vb2_1, vb2_2, vb2_3;
wire        espera1_1, espera1_2, espera1_3, espera2_1, espera2_2, espera2_3;
wire [31:0] op1_1, op1_2, op1_3, op2_1, op2_2, op2_3;

// Recuperação
reg         flush;
reg  [4:0]  flush_rob_id;
wire        flush_ok;
integer     erros = 0;
integer     k;

rob U_rob (
    .clk(clk), .rst(rst),
    .v(v),
    .dst1(dst1), .dst2(dst2), .dst3(dst3),
    .rd1(rd1), .rd2(rd2), .rd3(rd3),
    .wb(wb),
    .rid1(rid1), .rid2(rid2), .rid3(rid3),
    .r1(r1), .r2(r2), .r3(r3),
    .cdst1(cdst1), .cdst2(cdst2), .cdst3(cdst3),
    .crid1(crid1), .crid2(crid2), .crid3(crid3),
    .cr1(cr1), .cr2(cr2), .cr3(cr3),
    .lrid(lrid_dummy), .lready(lready), .laddr(laddr),
    .lb_done(lb_done), .lb_rid(lb_rid), .lb_dado(lb_dado),
    .qrid1(qrid1), .qrid2(qrid2), .qrid3(qrid3),
    .qrs1_1(qrs1_1), .qrs1_2(qrs1_2), .qrs1_3(qrs1_3),
    .qrs2_1(qrs2_1), .qrs2_2(qrs2_2), .qrs2_3(qrs2_3),
    .vb1_1(vb1_1), .vb1_2(vb1_2), .vb1_3(vb1_3),
    .vb2_1(vb2_1), .vb2_2(vb2_2), .vb2_3(vb2_3),
    .espera1_1(espera1_1), .espera1_2(espera1_2), .espera1_3(espera1_3),
    .espera2_1(espera2_1), .espera2_2(espera2_2), .espera2_3(espera2_3),
    .op1_1(op1_1), .op1_2(op1_2), .op1_3(op1_3),
    .op2_1(op2_1), .op2_2(op2_2), .op2_3(op2_3),
    .stop(stop),
    .rob_tail(rob_tail),
    .flush(flush), .flush_rob_id(flush_rob_id), .flush_ok(flush_ok)
);

always #5 clk = ~clk;

// ─── Tasks ───────────────────────────────────────────────

task despacha;
    input [2:0]  _v;
    input [2:0]  _dst1, _dst2, _dst3;
    input [4:0]  _rd1, _rd2, _rd3;
    begin
        v = _v;
        dst1 = _dst1; dst2 = _dst2; dst3 = _dst3;
        rd1 = _rd1; rd2 = _rd2; rd3 = _rd3;
        @(posedge clk); #1;
        v = 3'b0;
    end
endtask

task despacha_safe;
    input [2:0]  _v;
    input [2:0]  _dst1, _dst2, _dst3;
    input [4:0]  _rd1, _rd2, _rd3;
    begin
        if(stop) begin
            $display("  [BLOQUEADO] stop=1, mandando validos=0");
            v = 3'b0;
            @(posedge clk); #1;
        end else begin
            v = _v;
            dst1 = _dst1; dst2 = _dst2; dst3 = _dst3;
            rd1 = _rd1; rd2 = _rd2; rd3 = _rd3;
            @(posedge clk); #1;
            v = 3'b0;
        end
    end
endtask

task writeback;
    input [2:0]  _wb;
    input [4:0]  _rid1, _rid2, _rid3;
    input [31:0] _r1, _r2, _r3;
    begin
        wb = _wb;
        rid1 = _rid1; rid2 = _rid2; rid3 = _rid3;
        r1 = _r1; r2 = _r2; r3 = _r3;
        @(posedge clk); #1;
        wb = 3'b0;
    end
endtask

task mostra_estado;
    begin
        $display("  tail=%0d head=%0d ocupacao=%0d stop=%b rob_tail=%0d",
            U_rob.tail, U_rob.head,
            U_rob.tail - U_rob.head, stop, rob_tail);
        $display("  cdst1=%03b cdst2=%03b cdst3=%03b",
            cdst1, cdst2, cdst3);
        $display("  cr1=%0d cr2=%0d cr3=%0d", cr1, cr2, cr3);
    end
endtask

task checa;
    input cond;
    input [8*48-1:0] nome;
    begin
        if (cond !== 1'b1) begin
            $display("FALHOU: %0s", nome);
            erros = erros + 1;
        end else begin
            $display("PASSOU: %0s", nome);
        end
    end
endtask

// ─── Testes ──────────────────────────────────────────────

initial begin
    if ($test$plusargs("vcd")) begin
        $dumpfile("rob.vcd");
        $dumpvars(0, tb_rob);
    end

    clk = 0; rst = 1;
    v = 3'b0;
    {dst1,dst2,dst3} = 9'b0;
    {rd1,rd2,rd3}    = 15'b0;
    wb = 3'b0;
    {rid1,rid2,rid3} = 15'b0;
    {r1,r2,r3}       = 96'b0;
    lb_done = 0; lb_rid = 5'b0; lb_dado = 32'b0;
    lrid_dummy = 5'b0;
    flush = 0; flush_rob_id = 5'd0;
    {qrid1, qrid2, qrid3} = 15'b0;
    {qrs1_1, qrs1_2, qrs1_3, qrs2_1, qrs2_2, qrs2_3} = 30'b0;
    vb1_1 = 32'd1001; vb2_1 = 32'd1002; vb1_2 = 32'd1003;
    vb2_2 = 32'd1004; vb1_3 = 32'd1005; vb2_3 = 32'd1006;
    @(posedge clk); #1;
    rst = 0;

    // dst: 000 banco, 010 Load, 100 Store

    $display("\n=== TESTE 1: Despacha 3 instrucoes ===");
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd1,5'd2,5'd3);
    mostra_estado;
    checa(rob_tail === 5'd3, "3 alocadas: rob_tail = 3");

    $display("\n=== TESTE 2: Despacha 2 instrucoes ===");
    despacha(3'b011, 3'b000,3'b000,3'b000, 5'd4,5'd5,5'd0);
    mostra_estado;
    checa(rob_tail === 5'd5, "2 alocadas: rob_tail = 5");

    $display("\n=== TESTE 3: Despacha 1 instrucao (Load) ===");
    despacha(3'b001, 3'b010,3'b000,3'b000, 5'd0,5'd0,5'd0);
    mostra_estado;
    checa(rob_tail === 5'd6, "1 alocada: rob_tail = 6");

    $display("\n=== TESTE 4: Writeback em ordem (rob 0,1,2) ===");
    writeback(3'b111, 5'd0,5'd1,5'd2, 32'd100,32'd200,32'd300);
    #2; mostra_estado;
    checa(U_rob.committed === 6'd3 && cr1 === 32'd100 && cr2 === 32'd200 && cr3 === 32'd300,
          "rob 0, 1 e 2 commitam juntos, em ordem");
    checa(crid1 === 5'd1 && crid2 === 5'd2 && crid3 === 5'd3, "commit com o rd de cada um");

    $display("\n=== TESTE 5: Writeback fora de ordem ===");
    $display("  Escreve rob 4 antes do rob 3 — head nao deve avancar");
    writeback(3'b001, 5'd4,5'd0,5'd0, 32'd400,32'd0,32'd0);
    #2; mostra_estado;
    checa(U_rob.head === 6'd3 && U_rob.committed === 6'd0, "rob 4 pronto espera o rob 3");

    $display("\n  Agora escreve rob 3 — head deve avancar 2");
    writeback(3'b001, 5'd3,5'd0,5'd0, 32'd300,32'd0,32'd0);
    #2; mostra_estado;
    checa(U_rob.committed === 6'd2 && cr1 === 32'd300 && cr2 === 32'd400,
          "rob 3 e 4 commitam, nessa ordem");

    $display("\n=== TESTE 6: Writeback Load — seta addr_ready, nao ready ===");
    writeback(3'b001, 5'd5,5'd0,5'd0, 32'd999,32'd0,32'd0);
    #2; mostra_estado;
    lrid_dummy = 5'd5; #1;
    checa(lready === 1'b1 && laddr === 32'd999, "Load: endereco disponivel ao LB");
    checa(U_rob.ready[5] === 1'b0, "Load: so o endereco nao basta para commitar");
    $display("  Load Buffer sinaliza lb_done...");
    lb_done = 1; lb_rid = 5'd5; lb_dado = 32'd555;
    @(posedge clk); #1;
    lb_done = 0;
    checa(cdst1 === 3'b010 && cr1 === 32'd555, "Load: commit sai com o dado, nao o endereco");
    #2; mostra_estado;

    $display("\n=== TESTE 7: Reset ===");
    rst = 1;
    @(posedge clk); #1;
    rst = 0;
    mostra_estado;
    checa(U_rob.head === 6'd0 && U_rob.tail === 6'd0 && stop === 1'b0, "reset esvazia o ROB");

    $display("\n=== TESTE 8: Enchendo buffer ate stop ===");
    repeat(10) begin
        despacha_safe(3'b111, 3'b000,3'b000,3'b000, 5'd0,5'd0,5'd0);
        $display("  tail=%0d head=%0d ocupacao=%0d stop=%b",
            U_rob.tail, U_rob.head,
            U_rob.tail - U_rob.head, stop);
    end
    checa(U_rob.tail === 6'd30 && stop === 1'b1, "30 ocupadas: stop");

    $display("\n=== TESTE 9: Tenta despachar com buffer cheio ===");
    repeat(3) begin
        despacha_safe(3'b111, 3'b000,3'b010,3'b100, 5'd10,5'd11,5'd12);
        $display("  tail=%0d head=%0d ocupacao=%0d stop=%b",
            U_rob.tail, U_rob.head,
            U_rob.tail - U_rob.head, stop);
    end
    checa(U_rob.tail === 6'd30 && stop === 1'b1, "com stop nada e alocado");

    $display("\n=== TESTE 10: Commit de 6, depois despacha 6 ===");
    writeback(3'b111, 5'd0,5'd1,5'd2, 32'd1,32'd2,32'd3);
    #2; mostra_estado;
    writeback(3'b111, 5'd3,5'd4,5'd5, 32'd4,32'd5,32'd6);
    #2; mostra_estado;
    checa(stop === 1'b0, "depois de 3 commits, stop cai");

    $display("\n  Stop sumiu, despachando 6 novas com ponteiros diferentes...");
    repeat(2) begin
        despacha_safe(3'b111, 3'b000,3'b010,3'b100, 5'd10,5'd11,5'd12);
        $display("  tail=%0d head=%0d ocupacao=%0d stop=%b",
            U_rob.tail, U_rob.head,
            U_rob.tail - U_rob.head, stop);
    end
    checa(U_rob.head === 6'd6 && U_rob.tail === 6'd36, "6 commitadas e 6 alocadas (head 6, tail 36)");

    // Testes da recuperação
    $display("\n=== TESTE 11: Recuperacao (flush) ===");
    rst = 1; @(posedge clk); #1; rst = 0;
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd1,5'd2,5'd3);   // rob 0,1,2 (2 = desvio B)
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd4,5'd5,5'd6);   // rob 3,4,5 (mais novas)
    writeback(3'b011, 5'd3,5'd4,5'd0, 32'd33,32'd44,32'd0);   // 3 e 4 terminam antes do flush

    // Ciclo do flush: B termina, erra, e o despacho tenta alocar (caminho errado)
    wb = 3'b001; rid1 = 5'd2; r1 = 32'd22;
    flush = 1; flush_rob_id = 5'd2;
    v = 3'b111; {dst1,dst2,dst3} = 9'b0; {rd1,rd2,rd3} = {5'd20,5'd21,5'd22};
    #1;
    checa(flush_ok === 1'b1, "flush de B valido");
    @(posedge clk); #1;
    wb = 0; flush = 0; v = 0;
    checa(U_rob.tail === 6'd3, "tail volta para B+1");
    checa(U_rob.ready[2] === 1'b1, "B recebe o proprio resultado");
    checa(U_rob.ready[3] === 1'b0 && U_rob.ready[4] === 1'b0,
          "entradas mais novas que B limpas");
    checa(U_rob.rd[6] !== 5'd20, "alocacao do ciclo do flush ignorada");

    // Resultados atrasados de instruções descartadas
    writeback(3'b001, 5'd5,5'd0,5'd0, 32'd55,32'd0,32'd0);
    checa(U_rob.ready[5] === 1'b0, "wb atrasado ignorado");
    lb_done = 1; lb_rid = 5'd4; @(posedge clk); #1; lb_done = 0;
    checa(U_rob.ready[4] === 1'b0, "lb_done atrasado ignorado");

    // Flush de um desvio já descartado
    flush = 1; flush_rob_id = 5'd4; #1;
    checa(flush_ok === 1'b0, "flush de desvio descartado ignorado");
    @(posedge clk); #1; flush = 0;
    checa(U_rob.tail === 6'd3, "tail inalterado");

    // O commit não passa do tail
    writeback(3'b011, 5'd0,5'd1,5'd0, 32'd10,32'd11,32'd0);
    @(posedge clk); #1;
    @(posedge clk); #1;
    checa(U_rob.head === 6'd3, "commit para no tail (head = 3)");

    $display("\n=== TESTE 12: wb no mesmo ciclo do flush ===");
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd7,5'd8,5'd9);   // rob 3,4,5
    wb = 3'b011; rid1 = 5'd3; r1 = 32'd1; rid2 = 5'd4; r2 = 32'd2;  // B=3 e a mais nova 4
    flush = 1; flush_rob_id = 5'd3;
    @(posedge clk); #1;
    wb = 0; flush = 0;
    checa(U_rob.ready[3] === 1'b1, "B pronto");
    checa(U_rob.ready[4] === 1'b0, "wb da mais nova perde para a limpeza");
    checa(U_rob.tail === 6'd4, "tail = B+1");

    // O head precisa já ter dado uma volta (bit de volta = 1) para testar a conta do tail
    $display("\n=== TESTE 13: flush com volta do head (31 -> 0) ===");
    rst = 1; @(posedge clk); #1; rst = 0;
    for (k = 0; k < 20; k = k + 1) begin
        despacha(3'b111, 3'b000,3'b000,3'b000, 5'd1,5'd1,5'd1);
        writeback(3'b111, (k*3) % 32, (k*3+1) % 32, (k*3+2) % 32, 32'd0,32'd0,32'd0);
    end
    @(posedge clk); #1;
    checa(U_rob.head === 6'd60 && U_rob.tail === 6'd60, "head e tail em 60 (posicao 28, segunda volta)");
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd1,5'd1,5'd1);   // rob 28,29,30
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd1,5'd1,5'd1);   // rob 31,0,1
    writeback(3'b011, 5'd0,5'd1,5'd0, 32'd0,32'd0,32'd0);     // 0 e 1 (mais novas que B) terminam
    flush = 1; flush_rob_id = 5'd31;
    @(posedge clk); #1; flush = 0;
    checa(U_rob.tail === 6'd0, "tail = 64 -> 0 (posicao 0, bit de volta certo)");
    checa(U_rob.ready[0] === 1'b0 && U_rob.ready[1] === 1'b0,
          "entradas depois da volta limpas");
    checa((U_rob.tail - U_rob.head) === 6'd4,
          "entradas antes de B e B mantidas (28..31)");

    // Commit e flush no mesmo ciclo
    // rob 0..5; 0, 1 e 2 prontos fazem commit no ciclo em que B = 3 erra
    $display("\n=== TESTE 14: commit e flush no mesmo ciclo ===");
    rst = 1; @(posedge clk); #1; rst = 0;
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd1,5'd2,5'd3);   // rob 0,1,2
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd4,5'd5,5'd6);   // rob 3 (B),4,5
    writeback(3'b111, 5'd0,5'd1,5'd2, 32'd10,32'd11,32'd12);  // 0, 1 e 2 prontos
    wb = 3'b011; rid1 = 5'd3; r1 = 32'd33; rid2 = 5'd4; r2 = 32'd44;  // B e a mais nova 4
    flush = 1; flush_rob_id = 5'd3;
    #1;
    checa(flush_ok === 1'b1, "flush valido com commit no mesmo ciclo");
    checa(cr1 === 32'd10 && cr2 === 32'd11 && cr3 === 32'd12, "0, 1 e 2 commitando");
    @(posedge clk); #1;
    wb = 0; flush = 0;
    checa(U_rob.head === 6'd3, "head avanca pelo commit (3)");
    checa(U_rob.tail === 6'd4, "tail = B+1 (4)");
    checa(U_rob.ready[3] === 1'b1, "B pronto");
    checa(U_rob.ready[4] === 1'b0 && U_rob.ready[5] === 1'b0,
          "entradas mais novas que B limpas");
    checa(U_rob.ready[0] === 1'b0 && U_rob.ready[2] === 1'b0,
          "commitadas liberadas");
    @(posedge clk); #1;
    checa(U_rob.head === 6'd4 && U_rob.tail === 6'd4, "B commita e o ROB esvazia");

    // Consulta de operandos
    // rob 0: x6 | rob 1: x5 | rob 2: x5 | rob 3: Store (rd=5, deve ser ignorado)
    // rob 4: Load x8 | rob 5: x9
    // Banco: vb1_1=1001 vb2_1=1002 vb1_2=1003 vb2_2=1004 vb1_3=1005 vb2_3=1006
    $display("\n=== TESTE 15: consulta de operandos ===");
    rst = 1; @(posedge clk); #1; rst = 0;
    despacha(3'b111, 3'b000,3'b000,3'b000, 5'd6,5'd5,5'd5);   // rob 0,1,2
    despacha(3'b111, 3'b100,3'b010,3'b000, 5'd5,5'd8,5'd9);   // rob 3,4,5
    qrid1 = 5'd3; qrs1_1 = 5'd5;  qrs2_1 = 5'd6;   // slot 1: Store
    qrid2 = 5'd4; qrs1_2 = 5'd5;  qrs2_2 = 5'd0;   // slot 2: Load
    qrid3 = 5'd5; qrs1_3 = 5'd10; qrs2_3 = 5'd8;   // slot 3
    #1;
    checa(espera1_1 === 1'b1 && espera2_1 === 1'b1, "slot 1: produtores nao prontos");
    checa(espera1_2 === 1'b1, "slot 2: produtor de x5 nao pronto");
    checa(espera2_2 === 1'b0 && op2_2 === 32'd0, "rs = 0: sem espera, valor 0");
    checa(espera1_3 === 1'b0 && op1_3 === 32'd1005, "sem produtor: valor do banco");
    checa(espera2_3 === 1'b1, "depende do Load: espera");

    writeback(3'b001, 5'd1,5'd0,5'd0, 32'd100,32'd0,32'd0);  // rob 1 (x5) pronto
    checa(espera1_1 === 1'b1, "produtor mais recente (rob 2) nao pronto");
    qrid1 = 5'd2; #1;
    checa(espera1_1 === 1'b0 && op1_1 === 32'd100, "rob 2 le x5 do rob 1 pronto");
    qrid1 = 5'd3; #1;

    writeback(3'b001, 5'd2,5'd0,5'd0, 32'd200,32'd0,32'd0);  // rob 2 (x5) pronto
    checa(espera1_1 === 1'b0 && op1_1 === 32'd200, "o produtor mais recente vence");
    checa(espera1_2 === 1'b0 && op1_2 === 32'd200, "Store (rd=5) nao e produtor");

    writeback(3'b001, 5'd4,5'd0,5'd0, 32'h40,32'd0,32'd0);   // endereço do Load
    checa(espera2_3 === 1'b1, "endereco do Load nao libera o dependente");
    lb_done = 1; lb_rid = 5'd4; lb_dado = 32'd888;
    @(posedge clk); #1;
    lb_done = 0;
    checa(espera2_3 === 1'b0 && op2_3 === 32'd888, "dado do Load entregue ao dependente");

    qrid1 = 5'd0; qrs1_1 = 5'd6; #1;
    checa(espera1_1 === 1'b0 && op1_1 === 32'd1001, "a propria instrucao nao conta");
    qrid1 = 5'd3; qrs1_1 = 5'd5; #1;

    writeback(3'b001, 5'd0,5'd0,5'd0, 32'd60,32'd0,32'd0);   // rob 0 (x6): 0, 1 e 2 commitam
    checa(crid1 === 5'd6 && crid3 === 5'd5, "rob 0, 1 e 2 commitando");
    checa(espera2_1 === 1'b0 && op2_1 === 32'd60, "produtor commitando ainda responde");
    @(posedge clk); #1;
    checa(U_rob.head === 6'd3, "head = 3");
    checa(op1_1 === 32'd1001 && op2_1 === 32'd1002, "depois do commit, valor do banco");

    // Bypass: o resultado que chega pelo wb no ciclo já responde à consulta
    // rob 0: x6 | rob 1: Load x8 | rob 2: x7, consulta x6 e x8
    $display("\n=== TESTE 16: bypass do wb na consulta ===");
    rst = 1; @(posedge clk); #1; rst = 0;
    despacha(3'b111, 3'b000,3'b010,3'b000, 5'd6,5'd8,5'd7);   // rob 0,1,2
    qrid1 = 5'd2; qrs1_1 = 5'd6; qrs2_1 = 5'd8; #1;
    checa(espera1_1 === 1'b1 && espera2_1 === 1'b1, "sem wb: os dois esperam");
    wb = 3'b011; rid1 = 5'd0; r1 = 32'd77; rid2 = 5'd1; r2 = 32'h40; #1;
    checa(espera1_1 === 1'b0 && op1_1 === 32'd77, "wb do produtor no ciclo: sem espera");
    checa(espera2_1 === 1'b1, "wb do Load (endereco) nao libera");
    wb = 3'b100; rid3 = 5'd0; r3 = 32'd55; #1;
    checa(espera1_1 === 1'b0 && op1_1 === 32'd55, "bypass pela porta 3");
    wb = 3'b000; #1;
    checa(espera1_1 === 1'b1, "sem o wb, volta a esperar (ainda nao gravado)");
    writeback(3'b001, 5'd0,5'd0,5'd0, 32'd77,32'd0,32'd0);
    checa(espera1_1 === 1'b0 && op1_1 === 32'd77, "depois da borda, valor gravado");
    qrid1 = 5'd0; qrs1_1 = 5'd0; qrs2_1 = 5'd0;

    if (erros == 0)
        $display("\nTODOS OS TESTES PASSARAM");
    else
        $display("\n%0d ERRO(S)", erros);
    #20;
    $finish;
end

endmodule
