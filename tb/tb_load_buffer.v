//==============================================================================
// Testbench do Load Buffer
//
// O despacho (despacha), o ROB (lready) e a memória (mem_data / mem_done) são
// simulados aqui. executa_load entrega o endereço e depois o dado da memória, e
// confere lb_done, lb_rid e lb_dado. A consulta ao Store Buffer (q_espera,
// q_hit, q_dado) é controlada por cada teste.
//
// Testes:
//   1.  1 Load no slot 1
//   2.  ADD no slot 1 e Load no slot 2
//   3.  Loads nos slots 1 e 3, com ADD no meio (alocação compactada)
//   4.  3 Loads no mesmo grupo, executados em ordem
//   4b. idade de cada Load (tail do Store Buffer + Stores anteriores do grupo)
//       e q_espera bloqueando o mem_req
//   4c. forwarding: o Load termina no mesmo ciclo com o dado do Store Buffer,
//       sem acessar a memória; q_espera tem prioridade sobre q_hit
//   4d. recuperação: corte pelos rob_ids, Load já terminado e descartado,
//       resposta da memória de Load descartado ignorada, forwarding de Load
//       descartado e Load antigo terminando no ciclo do flush
//   4e. funct3 de cada Load segue a posição compactada
//   4f. flush com Loads já terminados à frente do corte
//   5.  stop com 14 posições ocupadas
//   6.  reset esvazia o buffer
//
// Para gerar formas de onda: vvp ... +vcd (grava load_buffer.vcd).
//==============================================================================
module tb_load_buffer();

reg clk, rst;

reg [2:0] v;
reg [2:0] dst1, dst2, dst3;
reg [4:0] rob_id1, rob_id2, rob_id3;

reg        lready;
reg [31:0] mem_data;
reg        mem_done;

reg [4:0]  sb_tail;
reg        q_espera;

// recuperação
reg        flush_ok;
reg  [4:0] flush_rob_id, rob_head;
reg  [4:0] p0;
reg        q_hit;
reg [31:0] q_dado;
wire [4:0] q_idade;

integer erros = 0;

wire [4:0]  lrid;
wire        mem_req;
wire        lb_done;
wire [4:0]  lb_rid;
wire [31:0] lb_dado;
wire        stop;

// tamanho dos acessos (padrão: palavra)
reg  [2:0] f3_1 = 3'b010, f3_2 = 3'b010, f3_3 = 3'b010;
wire [2:0] q_funct3, mem_funct3;

load_buffer U_lb (
    .clk(clk), .rst(rst),
    .v(v),
    .dst1(dst1), .dst2(dst2), .dst3(dst3),
    .rob_id1(rob_id1), .rob_id2(rob_id2), .rob_id3(rob_id3),
    .lrid(lrid), .lready(lready),
    .sb_tail(sb_tail), .q_idade(q_idade), .q_espera(q_espera),
    .q_hit(q_hit), .q_dado(q_dado),
    .flush_ok(flush_ok), .flush_rob_id(flush_rob_id), .rob_head(rob_head),
    .mem_req(mem_req), .mem_data(mem_data), .mem_done(mem_done),
    .lb_done(lb_done), .lb_rid(lb_rid), .lb_dado(lb_dado),
    .stop(stop),
    // tamanho dos acessos
    .funct3_1(f3_1), .funct3_2(f3_2), .funct3_3(f3_3),
    .q_funct3(q_funct3), .mem_funct3(mem_funct3)
);

always #5 clk = ~clk;

always @(posedge mem_done) begin
    $display("  [MEM_DONE] lb_rid=%0d", lb_rid);
end

always @(posedge lb_done) begin
    $display("  [LB_DONE] rob_id=%0d", lb_rid);
end

// ─── Tasks ───────────────────────────────────────────────

task despacha;
    input [2:0]  _v;
    input [2:0]  _dst1, _dst2, _dst3;
    input [4:0]  _rob_id1, _rob_id2, _rob_id3;
    begin
        $display("  [DESPACHO] v=%03b dst=%03b/%03b/%03b rob_ids=%0d/%0d/%0d is_load=%b%b%b",
            _v, _dst1, _dst2, _dst3, _rob_id1, _rob_id2, _rob_id3,
            _v[0]&(_dst1==3'b010), _v[1]&(_dst2==3'b010), _v[2]&(_dst3==3'b010));
        v = _v; dst1 = _dst1; dst2 = _dst2; dst3 = _dst3;
        rob_id1 = _rob_id1; rob_id2 = _rob_id2; rob_id3 = _rob_id3;
        @(posedge clk); #1;
        v = 3'b0;
    end
endtask

// Endereço pronto depois de addr_ciclos; dado da memória depois de mem_ciclos.
// Confere que o Load de lrid termina com o dado entregue.
task executa_load;
    input [31:0] _addr;
    input [31:0] _data;
    input integer addr_ciclos;
    input integer mem_ciclos;
    reg   [4:0]  rid_esp;
    begin
        repeat(addr_ciclos) @(posedge clk);
        #1;
        lready = 1;
        rid_esp = lrid;
        $display("  [ROB] lrid=%0d endereço pronto: 0x%08h", lrid, _addr);
        repeat(mem_ciclos) @(posedge clk);
        #1;
        mem_data = _data;
        mem_done = 1;
        $display("  [MEM] dado=%0d", _data);
        #1;
        checa(lb_done === 1'b1 && lb_rid === rid_esp && lb_dado === _data, "executa_load: lb_done, lb_rid e lb_dado");
        @(posedge clk); #1;
        mem_done = 0;
        lready   = 0;
    end
endtask

task mostra_estado;
    begin
        $display("  LB: mem_ptr=%0d tail=%0d stop=%b",
            U_lb.mem_ptr, U_lb.tail, stop);
        $display("  lrid=%0d lready=%b mem_req=%b lb_done=%b lb_rid=%0d",
            lrid, lready, mem_req, lb_done, lb_rid);
        $display("  lb_dado=%0d", lb_dado);
        $display("  is_load=%b%b%b dispatched=%0d",
            U_lb.is_load1, U_lb.is_load2, U_lb.is_load3, U_lb.dispatched);
    end
endtask

task checa;
    input cond;
    input [8*40-1:0] nome;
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
        $dumpfile("load_buffer.vcd");
        $dumpvars(0, tb_load_buffer);
    end

    clk = 0; rst = 1;
    v = 3'b0; {dst1,dst2,dst3} = 9'b0;
    {rob_id1,rob_id2,rob_id3} = 15'b0;
    lready = 0; mem_data = 32'b0; mem_done = 0;
    sb_tail = 5'd0; q_espera = 1'b0; q_hit = 1'b0; q_dado = 32'd0;
    flush_ok = 1'b0; flush_rob_id = 5'd0; rob_head = 5'd0;
    @(posedge clk); #1;
    rst = 0;

    // ── Teste 1: 1 Load no slot 1 ──
    // rob_id=0: Load
    $display("\n=== TESTE 1: 1 Load no slot 1 (rob_id=0) ===");
    despacha(3'b001, 3'b010, 3'b000, 3'b000, 5'd0, 5'd0, 5'd0);
    mostra_estado;
    executa_load(32'hAAAA0000, 32'd100, 1, 2);
    checa(U_lb.mem_ptr === U_lb.tail, "teste 1: posicao liberada no termino");

    // ── Teste 2: ADD no slot 1, Load no slot 2 ──
    // rob_id=1: ADD
    // rob_id=2: Load
    $display("\n=== TESTE 2: ADD slot1 + Load slot2 (rob_ids 1,2) ===");
    despacha(3'b011, 3'b001, 3'b010, 3'b000, 5'd1, 5'd2, 5'd0);
    mostra_estado;
    executa_load(32'hBBBB0002, 32'd200, 1, 3);
    mostra_estado;

    // ── Teste 3: Load slot1 + ADD slot2 + Load slot3 ──
    // rob_id=3: Load
    // rob_id=4: ADD
    // rob_id=5: Load
    $display("\n=== TESTE 3: Load+ADD+Load (rob_ids 3,4,5) ===");
    despacha(3'b111, 3'b010, 3'b001, 3'b010, 5'd3, 5'd4, 5'd5);
    mostra_estado;

    // Load rob_id=3
    executa_load(32'hCCCC0003, 32'd300, 1, 2);
    mostra_estado;
    // Load rob_id=5
    executa_load(32'hCCCC0005, 32'd500, 1, 2);
    mostra_estado;

    // ── Teste 4: 3 Loads simultaneos ──
    // rob_id=6,7,8: Loads
    $display("\n=== TESTE 4: 3 Loads simultaneos (rob_ids 6,7,8) ===");
    despacha(3'b111, 3'b010, 3'b010, 3'b010, 5'd6, 5'd7, 5'd8);
    mostra_estado;
    executa_load(32'hDDDD0006, 32'd400, 1, 3);
    mostra_estado;
    executa_load(32'hDDDD0007, 32'd500, 1, 3);
    mostra_estado;
    executa_load(32'hDDDD0008, 32'd600, 1, 3);
    checa(U_lb.mem_ptr === U_lb.tail, "testes 2 a 4: buffer vazio");

    // ── Teste 4b: idade dos Loads e espera pelo Store Buffer ──
    // A idade é o tail do Store Buffer mais os Stores dos slots anteriores do mesmo grupo
    $display("\n=== TESTE 4b: idade e espera (rob_ids 20-28) ===");
    sb_tail = 5'd7;
    despacha(3'b111, 3'b100, 3'b010, 3'b010, 5'd20, 5'd21, 5'd22);  // Store, Load, Load
    despacha(3'b111, 3'b010, 3'b100, 3'b010, 5'd23, 5'd24, 5'd25);  // Load, Store, Load
    despacha(3'b111, 3'b100, 3'b100, 3'b010, 5'd26, 5'd27, 5'd28);  // Store, Store, Load
    checa(U_lb.idade[7]  === 5'd8, "Store, Load: Load no slot 2");
    checa(U_lb.idade[8]  === 5'd8, "Store, Load, Load: Load no slot 3");
    checa(U_lb.idade[9]  === 5'd7, "Load no slot 1");
    checa(U_lb.idade[10] === 5'd8, "Load, Store, Load: Load no slot 3");
    checa(U_lb.idade[11] === 5'd9, "Store, Store, Load: Load no slot 3");

    // O Load mais antigo (rob_id=21) consulta com a própria idade
    checa(q_idade === 5'd8, "q_idade do Load mais antigo");
    lready = 1; q_espera = 1; #1;
    checa(mem_req === 1'b0, "q_espera bloqueia o mem_req");
    q_espera = 0; #1;
    checa(mem_req === 1'b1, "sem q_espera, mem_req ativo");
    lready = 0;

    executa_load(32'h00000100, 32'd21, 0, 1);
    executa_load(32'h00000104, 32'd22, 0, 1);
    executa_load(32'h00000108, 32'd23, 0, 1);
    executa_load(32'h0000010C, 32'd25, 0, 1);
    executa_load(32'h00000110, 32'd28, 0, 1);
    checa(U_lb.mem_ptr === U_lb.tail, "Loads do teste 4b liberados");

    // ── Teste 4c: forwarding ──
    // Load rob_id=29 recebe o dado do Store Buffer; Load rob_id=30 vai à memória
    $display("\n=== TESTE 4c: forwarding (rob_ids 29,30) ===");
    despacha(3'b011, 3'b010, 3'b010, 3'b000, 5'd29, 5'd30, 5'd0);
    lready = 1; q_hit = 1; q_dado = 32'd777; q_espera = 1; #1;
    checa(lb_done === 1'b0 && mem_req === 1'b0, "q_espera tem prioridade sobre q_hit");
    q_espera = 0; #1;
    checa(lb_done === 1'b1 && lb_rid === 5'd29, "forwarding termina no mesmo ciclo");
    checa(lb_dado === 32'd777, "lb_dado: dado do forwarding");
    checa(mem_req === 1'b0, "forwarding nao acessa a memoria");
    @(posedge clk); #1;
    q_hit = 0; q_dado = 32'd0; lready = 0;
    checa(lrid === 5'd30, "mem_ptr avancou para o proximo Load");

    lready = 1; #1;
    checa(mem_req === 1'b1 && lb_done === 1'b0, "sem q_hit, o Load vai a memoria");
    @(posedge clk); #1;
    mem_data = 32'd888; mem_done = 1; #1;
    checa(lb_done === 1'b1 && lb_rid === 5'd30, "lb_rid correto na resposta da memoria");
    checa(lb_dado === 32'd888, "lb_dado: dado da memoria");
    @(posedge clk); #1;
    mem_done = 0; lready = 0;

    checa(U_lb.mem_ptr === U_lb.tail, "Loads do teste 4c liberados");

    // ── Teste 4d: recuperação (flush de desvio) ──
    // rob_head = 10; Loads por rob_id; B é o desvio que errou
    $display("\n=== TESTE 4d: recuperacao ===");
    rob_head = 5'd10;
    p0 = U_lb.tail;
    despacha(3'b011, 3'b010, 3'b010, 3'b000, 5'd11, 5'd13, 5'd0);
    despacha(3'b011, 3'b010, 3'b010, 3'b000, 5'd15, 5'd17, 5'd0);
    executa_load(32'h100, 32'd111, 0, 1);                   // Load 11 termina

    // Flush com B = 14: mantém 11 e 13, descarta 15 e 17; alocação do ciclo ignorada
    flush_ok = 1; flush_rob_id = 5'd14;
    v = 3'b001; dst1 = 3'b010; rob_id1 = 5'd25;
    @(posedge clk); #1;
    flush_ok = 0; v = 3'b0;
    checa(U_lb.tail === p0 + 5'd2, "corte: tail depois dos Loads 11 e 13");
    checa(U_lb.mem_ptr === p0 + 5'd1, "mem_ptr mantido (antes do corte)");

    // Load que já terminou e é descartado: a posição já foi liberada (o ROB o descarta)
    executa_load(32'h104, 32'd113, 0, 1);                   // Load 13 termina
    despacha(3'b011, 3'b010, 3'b010, 3'b000, 5'd18, 5'd19, 5'd0);
    executa_load(32'h108, 32'd118, 0, 1);                   // Load 18 termina (descartado depois)
    flush_ok = 1; flush_rob_id = 5'd17;
    @(posedge clk); #1;
    flush_ok = 0;
    checa(U_lb.tail === p0 + 5'd3 && U_lb.mem_ptr === p0 + 5'd3, "terminado descartado: corte no mem_ptr");

    // Resposta da memória de um Load descartado é ignorada
    despacha(3'b001, 3'b010, 3'b000, 3'b000, 5'd20, 5'd0, 5'd0);
    lready = 1; #1;
    checa(mem_req === 1'b1, "Load 20 pede a memoria");
    flush_ok = 1; flush_rob_id = 5'd19;
    @(posedge clk); #1;
    flush_ok = 0;
    mem_data = 32'd999; mem_done = 1; #1;
    checa(lb_done === 1'b0, "resposta do Load descartado ignorada");
    @(posedge clk); #1;
    mem_done = 0; lready = 0;
    checa(U_lb.mem_ptr === p0 + 5'd3 && U_lb.tail === p0 + 5'd3, "mem_ptr e tail no corte");
    checa(U_lb.descarta_resposta === 1'b0, "descarte vale so um ciclo");

    // Load descartado terminando por forwarding no ciclo do flush
    despacha(3'b001, 3'b010, 3'b000, 3'b000, 5'd21, 5'd0, 5'd0);
    lready = 1; q_hit = 1; q_dado = 32'd777;
    flush_ok = 1; flush_rob_id = 5'd20;
    @(posedge clk); #1;
    flush_ok = 0; q_hit = 0; lready = 0;
    checa(U_lb.mem_ptr === p0 + 5'd3 && U_lb.tail === p0 + 5'd3, "fwd do descartado nao avanca mem_ptr");

    // Load antigo terminando pela memória no ciclo do flush segue normalmente
    despacha(3'b011, 3'b010, 3'b010, 3'b000, 5'd22, 5'd24, 5'd0);
    lready = 1;
    @(posedge clk); #1;                                     // Load 22 pede a memória
    mem_data = 32'd55; mem_done = 1;
    flush_ok = 1; flush_rob_id = 5'd23;                     // 22 é mais antigo, 24 mais novo
    #1;
    checa(lb_done === 1'b1 && lb_rid === 5'd22, "Load antigo termina no ciclo do flush");
    checa(lb_dado === 32'd55, "lb_dado do Load antigo");
    @(posedge clk); #1;
    mem_done = 0; flush_ok = 0; lready = 0;
    checa(U_lb.mem_ptr === p0 + 5'd4 && U_lb.tail === p0 + 5'd4, "mantem 22, descarta 24; buffer vazio");
    rob_head = 5'd0;

    // ── Teste 4e: tamanho do acesso (funct3) ──
    // Load (lb) + ADD + Load (lhu): o funct3 segue a posição compactada de cada Load
    $display("\n=== TESTE 4e: funct3 ===");
    p0 = U_lb.tail;
    f3_1 = 3'b000; f3_2 = 3'b111; f3_3 = 3'b101;
    despacha(3'b111, 3'b010, 3'b000, 3'b010, 5'd1, 5'd2, 5'd3);
    f3_1 = 3'b010; f3_2 = 3'b010; f3_3 = 3'b010;
    checa(U_lb.f3[p0[3:0]] === 3'b000, "lb guardado no slot 1");
    p0 = p0 + 5'd1;
    checa(U_lb.f3[p0[3:0]] === 3'b101, "lhu (slot 3) compactado logo depois");
    checa(q_funct3 === 3'b000 && mem_funct3 === 3'b000, "funct3 do Load em mem_ptr (lb)");
    executa_load(32'h10, 32'd5, 0, 1);
    checa(q_funct3 === 3'b101 && mem_funct3 === 3'b101, "funct3 do proximo Load (lhu)");
    executa_load(32'h14, 32'd6, 0, 1);
    checa(U_lb.mem_ptr === U_lb.tail, "Loads do teste 4e liberados");

    // ── Teste 4f: flush com Loads já terminados ──
    // rob_head = 1; Loads 1, 2, 3, 5, 6; B = 4. Os Loads 1 e 2 já terminaram (posições
    // liberadas); o 3 é mantido sem ter executado; 5 e 6 são descartados
    $display("\n=== TESTE 4f: flush com Loads ja terminados ===");
    rob_head = 5'd1;
    p0 = U_lb.tail;
    despacha(3'b111, 3'b010, 3'b010, 3'b010, 5'd1, 5'd2, 5'd3);
    despacha(3'b011, 3'b010, 3'b010, 3'b000, 5'd5, 5'd6, 5'd0);
    executa_load(32'h20, 32'd71, 0, 1);                     // Load 1
    executa_load(32'h24, 32'd72, 0, 1);                     // Load 2
    flush_ok = 1; flush_rob_id = 5'd4;
    @(posedge clk); #1;
    flush_ok = 0;
    checa(U_lb.tail === p0 + 5'd3, "tail depois do Load 3");
    checa(U_lb.mem_ptr === p0 + 5'd2, "mem_ptr no Load 3");
    checa(lrid === 5'd3, "proximo Load a executar e o 3");
    // Load 3, pela memória
    lready = 1;
    @(posedge clk); #1;
    mem_data = 32'd73; mem_done = 1; #1;
    checa(lb_done === 1'b1 && lb_rid === 5'd3 && lb_dado === 32'd73, "lb_dado do Load 3");
    @(posedge clk); #1;
    mem_done = 0; lready = 0;
    checa(U_lb.mem_ptr === U_lb.tail, "Load 3 terminado, buffer vazio");
    rob_head = 5'd0;

    // ── Teste 5: Enche até stop ──
    $display("\n=== TESTE 5: Enchendo LB ate stop ===");
    begin : enche
        integer j;
        for(j = 0; j < 6; j = j + 1) begin
            despacha(3'b011, 3'b010, 3'b010, 3'b000,
                     5'd9+j*2, 5'd10+j*2, 5'd0);
            $display("  mem_ptr=%0d tail=%0d stop=%b",
                U_lb.mem_ptr, U_lb.tail, stop);
        end
    end
    despacha(3'b001, 3'b010, 3'b000, 3'b000, 5'd21, 5'd0, 5'd0);
    checa(U_lb.tail - U_lb.mem_ptr === 5'd13 && stop === 1'b0, "13 ocupadas: sem stop");
    despacha(3'b001, 3'b010, 3'b000, 3'b000, 5'd22, 5'd0, 5'd0);
    checa(U_lb.tail - U_lb.mem_ptr === 5'd14 && stop === 1'b1, "14 ocupadas: stop");

    // ── Teste 6: Reset ──
    $display("\n=== TESTE 6: Reset ===");
    mostra_estado;
    rst = 1;
    @(posedge clk); #1;
    rst = 0;
    mostra_estado;
    checa(U_lb.mem_ptr === 5'd0 && U_lb.tail === 5'd0 && stop === 1'b0, "reset esvazia o buffer");

    if (erros == 0)
        $display("\nTODOS OS TESTES PASSARAM");
    else
        $display("\n%0d ERRO(S)", erros);
    #20;
    $finish;
end

endmodule
