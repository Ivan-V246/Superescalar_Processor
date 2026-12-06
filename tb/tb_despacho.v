`timescale 1ns/1ps

//==============================================================================
// Testbench do despacho fora de ordem
//
// O ROB é simulado aqui: o rob_tail avança com as alocações e volta no
// descarte, e a consulta de operandos responde pelos vetores pronto (os dois
// operandos) e pronto2 (só o rs2), indexados por rob_id. O valor devolvido
// identifica o rob_id e o operando (0x100 + rob_id no rs1, 0x200 + rob_id no rs2).
// Caminhos sempre livres (path*_ready = 1).
//
// Testes:
//    1. alocação na entrada, consulta ao ROB e envio de ADD, LW e BEQ
//    2. ULA passa na frente da mais antiga que espera
//    3. loads e stores em ordem entre si; dado do Store vai ao Store Buffer
//    4. desvios em ordem entre si; ULA passa o desvio que espera
//    5. parada (ECALL) segura as mais novas
//    6. descarte remove só as mais novas que o desvio
//    7. fila cheia (16 posições), mei_stop e esvaziamento em ordem
//    8. bloqueio da entrada pelo Load Buffer cheio
//    9. operando não usado vai com rs = 0 e não segura a instrução
//   10. salto previsto pelo BTB corta o grupo e redireciona a busca; previu,
//       alvo e pc do desvio chegam ao caminho 3
//==============================================================================
module tb_despacho;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg  [2:0]  mei_valid = 0;
    reg  [31:0] mei_instr0 = 0, mei_instr1 = 0, mei_instr2 = 0;
    reg  [9:0]  mei_pc0 = 0, mei_pc1 = 0, mei_pc2 = 0;
    reg         mei_previu0 = 0, mei_previu1 = 0, mei_previu2 = 0;
    reg  [9:0]  mei_alvo0 = 0, mei_alvo1 = 0, mei_alvo2 = 0;
    wire        mei_stop, pc_advance;
    wire [4:0]  ocupacao;
    wire        redir_busca;
    wire [9:0]  alvo_busca;

    reg         stop = 0, load_buffer_stop = 0, store_buffer_stop = 0;
    reg  [4:0]  rob_tail = 0;
    wire [2:0]  v, dst1, dst2, dst3;
    wire [4:0]  rd1, rd2, rd3, rob_id1, rob_id2, rob_id3;

    // Consulta de operandos
    wire [4:0]  qrid1, qrid2, qrid3, qrs1_1, qrs1_2, qrs1_3, qrs2_1, qrs2_2, qrs2_3;
    wire        espera1_1, espera1_2, espera1_3, espera2_1, espera2_2, espera2_3;
    wire [31:0] op1_1, op1_2, op1_3, op2_1, op2_2, op2_3;
    wire [31:0] p1d1, p1d2, p2d1, p2d2, p3d1, p3d2;

    reg  [31:0] pronto  = 32'hFFFFFFFF;  // produtor dos dois operandos pronto, por rob_id
    reg  [31:0] pronto2 = 32'hFFFFFFFF;  // só o produtor do rs2 pronto, por rob_id
    reg         flush_ok = 0;
    reg  [4:0]  flush_rob_id = 0, rob_head = 0;

    wire        p1v, p2v, p3v;
    wire [31:0] p1i, p2i, p3i;
    wire [4:0]  p1rob, p2rob, p3rob;
    wire [9:0]  p1pc, p2pc, p3pc, p3alvo;
    wire        p3prev;
    wire        st1v, st2v;
    wire [4:0]  st1rob, st2rob;
    wire [31:0] st1d, st2d;

    despacho dut (
        .clk(clk), .rst(rst),
        .mei_valid(mei_valid), .mei_instr0(mei_instr0), .mei_instr1(mei_instr1), .mei_instr2(mei_instr2),
        .mei_pc0(mei_pc0), .mei_pc1(mei_pc1), .mei_pc2(mei_pc2),
        .previu0(mei_previu0), .previu1(mei_previu1), .previu2(mei_previu2),
        .alvo0(mei_alvo0), .alvo1(mei_alvo1), .alvo2(mei_alvo2),
        .redir_busca(redir_busca), .alvo_busca(alvo_busca),
        .mei_stop(mei_stop), .pc_advance(pc_advance), .ocupacao(ocupacao),
        .stop(stop), .rob_tail(rob_tail), .load_buffer_stop(load_buffer_stop), .store_buffer_stop(store_buffer_stop),
        .v(v), .dst1(dst1), .dst2(dst2), .dst3(dst3), .rd1(rd1), .rd2(rd2), .rd3(rd3),
        .rob_id1(rob_id1), .rob_id2(rob_id2), .rob_id3(rob_id3),
        .funct3_1(), .funct3_2(), .funct3_3(),
        .qrid1(qrid1), .qrid2(qrid2), .qrid3(qrid3),
        .qrs1_1(qrs1_1), .qrs1_2(qrs1_2), .qrs1_3(qrs1_3),
        .qrs2_1(qrs2_1), .qrs2_2(qrs2_2), .qrs2_3(qrs2_3),
        .espera1_1(espera1_1), .espera1_2(espera1_2), .espera1_3(espera1_3),
        .espera2_1(espera2_1), .espera2_2(espera2_2), .espera2_3(espera2_3),
        .op1_1(op1_1), .op1_2(op1_2), .op1_3(op1_3),
        .op2_1(op2_1), .op2_2(op2_2), .op2_3(op2_3),
        .flush_ok(flush_ok), .flush_rob_id(flush_rob_id), .rob_head(rob_head),
        .path1_ready(1'b1), .path2_ready(1'b1),
        .path1_valid(p1v), .path2_valid(p2v), .path1_instr(p1i), .path2_instr(p2i),
        .path1_pc(p1pc), .path2_pc(p2pc),
        .path1_rob_id(p1rob), .path2_rob_id(p2rob),
        .path1_rs1_data(p1d1), .path1_rs2_data(p1d2), .path2_rs1_data(p2d1), .path2_rs2_data(p2d2),
        .store1_valid(st1v), .store2_valid(st2v), .store1_rob_id(st1rob), .store2_rob_id(st2rob),
        .store1_dado(st1d), .store2_dado(st2d),
        .path3_ready(1'b1), .path3_valid(p3v), .path3_instr(p3i), .path3_pc(p3pc),
        .path3_rob_id(p3rob),
        .path3_previu(p3prev), .path3_alvo(p3alvo),
        .path3_rs1_data(p3d1), .path3_rs2_data(p3d2)
    );

    // Consulta simulada: rs = 0 nunca espera; o valor identifica o rob_id e o operando
    assign espera1_1 = (qrs1_1 != 0) && !pronto[qrid1];
    assign espera1_2 = (qrs1_2 != 0) && !pronto[qrid2];
    assign espera1_3 = (qrs1_3 != 0) && !pronto[qrid3];
    assign espera2_1 = (qrs2_1 != 0) && !(pronto[qrid1] && pronto2[qrid1]);
    assign espera2_2 = (qrs2_2 != 0) && !(pronto[qrid2] && pronto2[qrid2]);
    assign espera2_3 = (qrs2_3 != 0) && !(pronto[qrid3] && pronto2[qrid3]);
    assign op1_1 = 32'h100 + qrid1;  assign op2_1 = 32'h200 + qrid1;
    assign op1_2 = 32'h100 + qrid2;  assign op2_2 = 32'h200 + qrid2;
    assign op1_3 = 32'h100 + qrid3;  assign op2_3 = 32'h200 + qrid3;

    // ROB simulado: o tail avança com as alocações e volta no descarte
    always @(posedge clk)
        if (rst) rob_tail <= 0;
        else if (flush_ok) rob_tail <= flush_rob_id + 5'd1;
        else rob_tail <= rob_tail + v[0] + v[1] + v[2];

    // Instruções
    function [31:0] ADD(input [4:0] rd, rs1, rs2); ADD = {7'd0, rs2, rs1, 3'b000, rd, 7'b0110011}; endfunction
    function [31:0] SUB(input [4:0] rd, rs1, rs2); SUB = {7'b0100000, rs2, rs1, 3'b000, rd, 7'b0110011}; endfunction
    function [31:0] ADDI(input [4:0] rd, rs1, input [11:0] im); ADDI = {im, rs1, 3'b000, rd, 7'b0010011}; endfunction
    function [31:0] LW(input [4:0] rd, rs1); LW = {12'd0, rs1, 3'b010, rd, 7'b0000011}; endfunction
    function [31:0] SW(input [4:0] rs2, rs1); SW = {7'd0, rs2, rs1, 3'b010, 5'd0, 7'b0100011}; endfunction
    function [31:0] BEQ(input [4:0] rs1, rs2); BEQ = {1'b0, 6'd0, rs2, rs1, 3'b000, 4'b0100, 1'b0, 7'b1100011}; endfunction
    localparam [31:0] ECALL = 32'h00000073, NOP = 32'h00000013;
    localparam [31:0] LE1 = {12'd0, 5'd1, 3'b000, 5'd0, 7'b0010011};   // ADDI x0, x1, 0

    integer erros = 0;
    task falha(input [8*60-1:0] msg);
        begin $display("FALHOU: %0s (t=%0t)", msg, $time); erros = erros + 1; end
    endtask

    task reinicia;
        begin
            @(negedge clk); rst = 1; pronto = 32'hFFFFFFFF; pronto2 = 32'hFFFFFFFF; flush_ok = 0; mei_valid = 0;
            mei_previu0 = 0; mei_previu1 = 0; mei_previu2 = 0;
            @(negedge clk); @(negedge clk); rst = 0;
        end
    endtask

    // Coloca um grupo na entrada; as instruções ficam na fila após a borda
    task entra(input [2:0] val, input [31:0] i0, i1, i2);
        begin
            @(negedge clk);
            mei_valid = val; mei_instr0 = i0; mei_instr1 = i1; mei_instr2 = i2;
            mei_pc0 = 10'd100; mei_pc1 = 10'd104; mei_pc2 = 10'd108;
            @(posedge clk); #1;
            mei_valid = 0; #1;
        end
    endtask

    integer k, esperado;
    initial begin
        $display("INICIO DOS TESTES DO DESPACHO");
        reinicia;

        // 1) Alocação na entrada
        @(negedge clk);
        mei_valid = 3'b111; mei_instr0 = ADD(5'd3, 5'd1, 5'd2); mei_instr1 = LW(5'd4, 5'd3); mei_instr2 = BEQ(5'd4, 5'd5);
        #1;
        if (v !== 3'b111 || rob_id1 !== 0 || rob_id2 !== 1 || rob_id3 !== 2) falha("alocacao: v/rob_id");
        if (dst1 !== 3'b000 || dst2 !== 3'b010 || rd1 !== 3 || rd2 !== 4 || rd3 !== 0) falha("alocacao: dst/rd");
        if (!pc_advance) falha("alocacao: pc_advance");
        @(posedge clk); #1; mei_valid = 0; #1;
        // Consulta ao ROB: as 3 da janela, com o rs2 do LW zerado
        if (qrid1 !== 0 || qrid2 !== 1 || qrid3 !== 2) falha("consulta: qrid");
        if (qrs1_1 !== 1 || qrs2_1 !== 2 || qrs1_2 !== 3 || qrs2_2 !== 0 || qrs1_3 !== 4 || qrs2_3 !== 5)
            falha("consulta: qrs");
        // Tudo pronto: ADD e LW nos caminhos 1 e 2, BEQ no 3
        if (!p1v || p1rob !== 0 || !p2v || p2rob !== 1 || !p3v || p3rob !== 2) falha("envio do trio");
        if (p1i !== ADD(5'd3, 5'd1, 5'd2) || p3i !== BEQ(5'd4, 5'd5)) falha("campos enviados");
        // Valores dos operandos vindos do ROB, cada um no seu caminho
        if (p1d1 !== 32'h100 || p1d2 !== 32'h200 || p2d1 !== 32'h101 || p3d1 !== 32'h102 || p3d2 !== 32'h202)
            falha("operandos do ROB nos caminhos");
        @(posedge clk); #1;
        if (ocupacao !== 0) falha("fila deveria esvaziar");
        $display("PASSOU: alocacao e envio de ADD, LW e BEQ");

        // 2) Fora de ordem: a mais antiga espera, as seguintes passam
        reinicia;
        pronto = ~32'd1;   // rob 0 não pronto
        entra(3'b111, ADD(5'd1, 5'd9, 5'd9), ADD(5'd2, 5'd8, 5'd8), ADDI(5'd3, 5'd0, 12'd5));
        if (!p1v || p1rob !== 1 || !p2v || p2rob !== 2) falha("ULA mais novas nao passaram na frente");
        @(posedge clk); #1;
        if (dut.cnt_fora_de_ordem !== 2) falha("contador fora_de_ordem");
        if (p1v || p2v) falha("enviou a nao pronta");
        pronto = 32'hFFFFFFFF; #1;
        if (!p1v || p1rob !== 0) falha("a antiga nao saiu depois de pronta");
        @(posedge clk); #1;
        if (ocupacao !== 0) falha("fila deveria esvaziar (buracos)");
        $display("PASSOU: instrucoes de ULA passam na frente");

        // 3) Memória em ordem entre si: o store não passa o load que espera; a ULA passa
        reinicia;
        pronto = ~32'd1;   // o load (rob 0) espera
        entra(3'b111, LW(5'd1, 5'd9), SW(5'd2, 5'd8), ADDI(5'd3, 5'd0, 12'd1));
        if (!p1v || p1rob !== 2 || p2v) falha("so a ADDI deveria sair");
        @(posedge clk); #1;
        pronto = 32'hFFFFFFFF; #1;
        if (!p1v || p1rob !== 0 || !p2v || p2rob !== 1) falha("LW e SW deveriam sair em ordem");
        if (!st2v || st2rob !== 1 || st2d !== 32'h201) falha("dado do store (op2 do ROB)");
        @(posedge clk); #1;
        $display("PASSOU: loads e stores em ordem entre si");

        // 4) Desvios em ordem entre si; ULA passa o desvio que espera
        reinicia;
        pronto = ~32'd1;   // o primeiro BEQ (rob 0) espera
        entra(3'b111, BEQ(5'd1, 5'd2), BEQ(5'd3, 5'd4), ADD(5'd5, 5'd6, 5'd7));
        if (p3v) falha("o segundo desvio passou o primeiro");
        if (!p1v || p1rob !== 2) falha("a ADD deveria passar os desvios");
        @(posedge clk); #1;
        pronto = 32'hFFFFFFFF; #1;
        if (!p3v || p3rob !== 0) falha("primeiro desvio");
        @(posedge clk); #1;
        if (!p3v || p3rob !== 1) falha("segundo desvio");
        @(posedge clk); #1;
        $display("PASSOU: desvios em ordem entre si");

        // 5) Parada: nada mais novo sai
        reinicia;
        entra(3'b111, ADD(5'd1, 5'd2, 5'd3), ECALL, ADD(5'd4, 5'd2, 5'd3));
        if (!p1v || p1rob !== 0 || p2v) falha("so a ADD antes do ECALL sai");
        @(posedge clk); #1;
        for (k = 0; k < 3; k = k + 1) begin
            if (p1v || p2v || p3v) falha("enviou depois do ECALL");
            @(posedge clk); #1;
        end
        if (dut.cnt_parado_fim < 3) falha("contador parado_fim");
        $display("PASSOU: parada segura as mais novas");

        // 6) Descarte: remove só as mais novas que o desvio, mesmo com envio fora de ordem
        reinicia;
        pronto = ~32'd5;   // rob 0 e 2 esperam; o BEQ (rob 1) sai antes
        entra(3'b111, ADD(5'd1, 5'd9, 5'd9), BEQ(5'd1, 5'd2), ADD(5'd3, 5'd9, 5'd9));
        if (!p3v || p3rob !== 1 || p1v) falha("o BEQ deveria sair sozinho");
        @(posedge clk); #1;
        // O BEQ errou: chega o descarte, com um grupo novo na entrada
        @(negedge clk);
        flush_ok = 1; flush_rob_id = 1; rob_head = 0; pronto = 32'hFFFFFFFF;
        mei_valid = 3'b111; mei_instr0 = NOP; mei_instr1 = NOP; mei_instr2 = NOP;
        #1;
        if (p1v || p2v || p3v) falha("enviou no ciclo do descarte");
        if (v !== 0 || pc_advance) falha("alocou no ciclo do descarte");
        @(posedge clk); #1;
        flush_ok = 0; mei_valid = 0; #1;
        if (ocupacao !== 2) falha("deveria manter a posicao da ADD antiga (e o buraco do BEQ)");
        if (!p1v || p1rob !== 0 || p2v) falha("so a ADD mais antiga que o desvio deveria restar");
        @(posedge clk); #1;
        if (ocupacao !== 0) falha("fila deveria esvaziar apos o descarte");
        $display("PASSOU: descarte remove so as mais novas que o desvio");

        // 7) Fila cheia (16 posições) e esvaziamento em ordem
        // Usa ADDI x0, x1, 0: lê x1, então espera enquanto o vetor pronto for 0 (o NOP não espera)
        reinicia;
        pronto = 32'd0;
        for (k = 0; k < 4; k = k + 1) entra(3'b111, LE1, LE1, LE1);
        entra(3'b001, LE1, LE1, LE1);
        if (ocupacao !== 13) falha("ocupacao 13");
        entra(3'b111, LE1, LE1, LE1);
        if (ocupacao !== 16) falha("ocupacao 16 (cheia)");
        if (!mei_stop) falha("mei_stop com a fila cheia");
        pronto = 32'hFFFFFFFF; #1;
        esperado = 0;
        for (k = 0; k < 8; k = k + 1) begin
            if (!p1v || p1rob !== esperado || !p2v || p2rob !== esperado + 1) falha("ordem de saida da fila cheia");
            esperado = esperado + 2;
            @(posedge clk); #1;
        end
        if (ocupacao !== 0) falha("fila cheia deveria esvaziar");
        $display("PASSOU: fila cheia (16 posicoes)");

        // 8) Bloqueio de entrada pelo load buffer
        reinicia;
        @(negedge clk);
        load_buffer_stop = 1; mei_valid = 3'b001; mei_instr0 = LW(5'd1, 5'd2); #1;
        if (v !== 0 || pc_advance) falha("load alocado com o load buffer cheio");
        @(posedge clk); #1;
        if (dut.cnt_entrada_bloqueada !== 1) falha("contador entrada_bloqueada");
        load_buffer_stop = 0; mei_valid = 0;
        $display("PASSOU: bloqueio de entrada e contador");

        // 9) Operando não usado vai com rs = 0 e não segura a instrução
        //   Só o produtor do rs2 de cada uma espera: a ADD (usa rs2) fica, a ADDI
        //   (bits [24:20] = imediato 5) e o LW saem
        reinicia;
        pronto2 = ~32'd7;   // rob 0, 1 e 2: rs2 em espera
        entra(3'b111, ADD(5'd1, 5'd2, 5'd3), ADDI(5'd4, 5'd6, 12'd5), LW(5'd7, 5'd8));
        if (qrs2_2 !== 0 || qrs2_3 !== 0) falha("rs2 nao usado deveria ir com 0");
        if (qrs1_2 !== 6 || qrs1_3 !== 8) falha("rs1 da ADDI e do LW");
        if (!espera2_1 || espera1_1) falha("so o rs2 da ADD deveria esperar");
        if (!p1v || p1rob !== 1 || !p2v || p2rob !== 2) falha("ADDI e LW deveriam sair");
        @(posedge clk); #1;
        if (p1v || p2v) falha("a ADD saiu com o rs2 em espera");
        pronto2 = 32'hFFFFFFFF; #1;
        if (!p1v || p1rob !== 0) falha("a ADD deveria sair com o rs2 pronto");
        @(posedge clk); #1;
        $display("PASSOU: operando nao usado nao segura a instrucao");

        // 10) Salto previsto pelo BTB: o grupo é cortado depois dele e a busca é redirecionada
        reinicia;
        @(negedge clk);
        mei_valid = 3'b111; mei_instr0 = NOP; mei_instr1 = BEQ(5'd1, 5'd2); mei_instr2 = NOP;
        mei_previu1 = 1; mei_alvo1 = 10'd200;
        stop = 1; #1;   // ROB cheio: o grupo não entra, então a busca não é redirecionada
        if (pc_advance || redir_busca) falha("BTB: redir_busca com o grupo recusado");
        stop = 0; #1;
        if (v !== 3'b011 || !pc_advance) falha("BTB: so as 2 primeiras deveriam entrar");
        if (!redir_busca || alvo_busca !== 10'd200) falha("BTB: redirecionamento da busca");
        @(posedge clk); #1; mei_valid = 0; mei_previu1 = 0; #1;
        if (redir_busca) falha("BTB: redir_busca sem grupo aceito");
        // O BEQ sai pelo caminho 3 com a previsão e o pc que entraram com ele
        if (!p3v || p3rob !== 1 || !p3prev || p3alvo !== 10'd200 || p3pc !== 10'd104)
            falha("BTB: previu/alvo/pc do desvio no caminho 3");
        $display("PASSOU: salto previsto corta o grupo e redireciona a busca");

        if (erros == 0) $display("TODOS OS TESTES PASSARAM");
        else $display("%0d ERRO(S)", erros);
        $finish;
    end

    initial begin #20000; $display("FALHOU: timeout"); $finish; end
endmodule
