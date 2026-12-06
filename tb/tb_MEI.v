`timescale 1ns/1ps

//==============================================================================
// Testbench da MEI (Memória de Instruções)
//
// A memória é preenchida com um padrão claro (palavra k = 0xA000_0000 + k), e
// cada grupo lido é conferido com checa_bloco: as 3 instruções (pc, pc+4, pc+8)
// e o pc de cada uma.
//
// Testes:
//   1. reset zera saídas e pcs
//   2. grupos válidos (pc = 0, 12, 40)
//   3. último grupo dentro da memória (pc = 1012, palavras 253 a 255)
//   4. leitura registrada: mudar o pc no meio do ciclo não muda a saída antes
//      da borda (o topo depende disso para a busca sem bolha)
//   5. grupos seguidos: um pc por ciclo, cada grupo no ciclo seguinte
//   6. reset durante a operação
//
// Para gerar formas de onda: vvp ... +vcd (grava tb_MEI.vcd).
//==============================================================================
module tb_MEI;

    localparam TAMANHO = 256;

    reg        clk;
    reg        rst;
    reg  [9:0] pc;

    wire [31:0] saida0;
    wire [31:0] saida1;
    wire [31:0] saida2;

    wire  [9:0] pc0, pc1, pc2;

    // Instancia o DUT
    MEI #(
        .TAMANHO(TAMANHO)
    ) uut (
        .clk(clk),
        .rst(rst),
        .pc(pc),
        .saida0(saida0),
        .saida1(saida1),
        .saida2(saida2),
        .pc0(pc0),
        .pc1(pc1),
        .pc2(pc2)
    );

    // Clock de 10ns (100 MHz)
    always #5 clk = ~clk;

    integer i;
    integer erros;

    // Task auxiliar para esperar 1 borda de subida do clock e dar tempo de estabilizar
    task passo_clock;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    // Task de verificacao para ciclos ativos (fora do reset)
    task checa_bloco;
        input [9:0]  pc_esperado;
        input [31:0] exp0, exp1, exp2;
        reg          falhou;
        begin
            falhou = (saida0 !== exp0) ||
                     (saida1 !== exp1) ||
                     (saida2 !== exp2) ||
                     (pc0    !== pc_esperado) ||
                     (pc1    !== (pc_esperado + 10'd4)) ||
                     (pc2    !== (pc_esperado + 10'd8));

            if (falhou) begin
                erros = erros + 1;
                $display("[ERRO @ t=%0t] pc=%0d | obtido=(%h, %h, %h) pcs=(%0d,%0d,%0d) | esperado=(%h, %h, %h) pcs=(%0d,%0d,%0d)",
                         $time, pc, saida0, saida1, saida2, pc0, pc1, pc2,
                         exp0, exp1, exp2, pc_esperado, pc_esperado+10'd4, pc_esperado+10'd8);
            end else begin
                $display("[OK @ t=%0t] pc=%0d -> saidas=(%h, %h, %h), pcs=(%0d, %0d, %0d)",
                         $time, pc0, saida0, saida1, saida2, pc0, pc1, pc2);
            end
        end
    endtask

    // Saídas e pcs zerados (reset)
    task checa_zerado;
        input [8*24-1:0] nome;
        begin
            if ((saida0 !== 32'h0) || (saida1 !== 32'h0) || (saida2 !== 32'h0) ||
                (pc0    !== 10'd0) || (pc1    !== 10'd0) || (pc2    !== 10'd0)) begin
                erros = erros + 1;
                $display("[ERRO @ t=%0t] %0s: saidas=(%h,%h,%h) pcs=(%0d,%0d,%0d)",
                         $time, nome, saida0, saida1, saida2, pc0, pc1, pc2);
            end else begin
                $display("[OK @ t=%0t] %0s: saidas e pcs zerados", $time, nome);
            end
        end
    endtask

    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_MEI.vcd");
            $dumpvars(0, tb_MEI);
        end

        clk = 1'b0;
        rst = 1'b1;
        pc  = 10'd0;
        erros = 0;

        // Inicializa memoria com padrao claro: palavra[k] = 32'hA000_0000 + k
        for (i = 0; i < TAMANHO; i = i + 1) begin
            uut.memoria[i] = 32'hA000_0000 + i;
        end

        // ---------------------------------------------------------
        // 1. Teste de Reset (todos os PCs e saidas zerados)
        // ---------------------------------------------------------
        passo_clock();
        checa_zerado("reset");

        // Libera o reset para iniciar a operacao normal
        rst = 1'b0;

        // ---------------------------------------------------------
        // 2. Casos validos
        // ---------------------------------------------------------
        // pc = 0 -> indices de palavra 0, 1, 2
        pc = 10'd0;
        passo_clock();
        checa_bloco(10'd0, 32'hA000_0000, 32'hA000_0001, 32'hA000_0002);

        // pc = 12 (0x0C) -> indices de palavra 3, 4, 5
        pc = 10'd12;
        passo_clock();
        checa_bloco(10'd12, 32'hA000_0003, 32'hA000_0004, 32'hA000_0005);

        // pc = 40 -> indices de palavra 10, 11, 12
        pc = 10'd40;
        passo_clock();
        checa_bloco(10'd40, 32'hA000_000A, 32'hA000_000B, 32'hA000_000C);

        // ---------------------------------------------------------
        // 3. Ultimo grupo dentro da memoria: palavras 253, 254, 255
        // ---------------------------------------------------------
        pc = 10'd1012;
        passo_clock();
        checa_bloco(10'd1012, 32'hA000_00FD, 32'hA000_00FE, 32'hA000_00FF);

        // ---------------------------------------------------------
        // 4. Leitura registrada: o pc muda no meio do ciclo, a saida so na borda
        // ---------------------------------------------------------
        @(negedge clk);
        pc = 10'd20;
        #2;
        checa_bloco(10'd1012, 32'hA000_00FD, 32'hA000_00FE, 32'hA000_00FF);  // ainda o grupo anterior
        passo_clock();
        checa_bloco(10'd20, 32'hA000_0005, 32'hA000_0006, 32'hA000_0007);

        // ---------------------------------------------------------
        // 5. Grupos seguidos: um pc por ciclo (pc = 24, 36, 48)
        // ---------------------------------------------------------
        for (i = 0; i < 3; i = i + 1) begin
            pc = 10'd24 + 12*i;
            passo_clock();
            checa_bloco(10'd24 + 12*i, 32'hA000_0006 + 3*i, 32'hA000_0007 + 3*i, 32'hA000_0008 + 3*i);
        end

        // ---------------------------------------------------------
        // 6. Reset durante a operacao
        // ---------------------------------------------------------
        rst = 1'b1;
        pc = 10'd100;
        passo_clock();
        checa_zerado("reset durante a operacao");
        rst = 1'b0;
        passo_clock();
        checa_bloco(10'd100, 32'hA000_0019, 32'hA000_001A, 32'hA000_001B);

        if (erros == 0) $display("\nTODOS OS TESTES PASSARAM");
        else            $display("\n%0d ERRO(S)", erros);
        $finish;
    end

endmodule
