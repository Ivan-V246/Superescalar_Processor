`timescale 1ns / 1ps

//==============================================================================
// Testbench da MED (Memória de Dados)
//
// Escreve com escreve (uma borda de clock com memWrite) e confere cada leitura
// com le (combinacional, com memRead), contando os erros.
//
// Testes:
//   1. SB e leitura com LB (extensão de sinal) e LBU (extensão de zero)
//   2. SH e leitura com LH e LHU
//   3. SW e leitura com LW
//   4. little-endian: cada byte e cada metade da palavra do teste 3
//   5. escrita parcial (SB, SH) preserva os bytes vizinhos
//   6. sem memRead a saída é 0; funct3 inválido não lê nem escreve
//   7. com rst a saída é 0 e a escrita é ignorada
//
// Para gerar formas de onda: vvp ... +vcd (grava tb_MED.vcd).
//==============================================================================
module tb_MED;

    // Sinais de entrada do DUT
    reg clk;
    reg rst;
    reg memRead;
    reg memWrite;
    reg [2:0] funct3;
    reg [31:0] ende_dado;
    reg [31:0] dado_entrada;

    // Saída do DUT
    wire [31:0] dado_saida;

    integer erros = 0;

    // Instanciação do Módulo de Memória de Dados
    MED dut (
        .clk(clk),
        .rst(rst),
        .memRead(memRead),
        .memWrite(memWrite),
        .funct3(funct3),
        .ende_dado(ende_dado),
        .dado_entrada(dado_entrada),
        .dado_saida(dado_saida)
    );

    // Geração de Clock (período de 10ns)
    always #5 clk = ~clk;

    // Escrita: memWrite durante uma borda de subida
    task escreve(input [2:0] f3, input [31:0] addr, input [31:0] dado);
        begin
            @(negedge clk);
            memWrite = 1; funct3 = f3; ende_dado = addr; dado_entrada = dado;
            @(posedge clk); #1;
            memWrite = 0;
        end
    endtask

    // Leitura: confere dado_saida no mesmo ciclo
    task le(input [2:0] f3, input [31:0] addr, input [31:0] esperado, input [8*24-1:0] nome);
        begin
            memRead = 1; funct3 = f3; ende_dado = addr; #1;
            if (dado_saida !== esperado) begin
                $display("FALHOU (%0s): dado_saida=%h, esperado %h", nome, dado_saida, esperado);
                erros = erros + 1;
            end else
                $display("PASSOU: %0s = %h", nome, dado_saida);
            memRead = 0;
        end
    endtask

    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_MED.vcd");
            $dumpvars(0, tb_MED);
        end

        // Inicialização dos sinais
        clk = 0;
        rst = 1;
        memRead = 0;
        memWrite = 0;
        funct3 = 3'b000;
        ende_dado = 32'd0;
        dado_entrada = 32'd0;

        #10;
        rst = 0;

        // -------------------------------------------------------------
        // TESTE 1: Escrita e Leitura de Byte (SB / LB / LBU)
        // -------------------------------------------------------------
        // Escreve Byte (0xAB) no endereço 0
        escreve(3'b000, 32'd0, 32'h000000AB);                 // SB
        // Leitura com Extensão de Sinal (LB - estende o bit 7 de 0xAB -> 0xFFFFFFAB)
        le(3'b000, 32'd0, 32'hFFFFFFAB, "LB 0");
        // Leitura com Extensão de Zero (LBU - preenche com zeros -> 0x000000AB)
        le(3'b100, 32'd0, 32'h000000AB, "LBU 0");

        // -------------------------------------------------------------
        // TESTE 2: Escrita e Leitura de Half-Word (SH / LH / LHU)
        // -------------------------------------------------------------
        // Escreve Half-Word (0x8001) no endereço 4
        escreve(3'b001, 32'd4, 32'h00008001);                 // SH
        // Leitura com Extensão de Sinal (LH -> 0xFFFF8001)
        le(3'b001, 32'd4, 32'hFFFF8001, "LH 4");
        // Leitura com Extensão de Zero (LHU -> 0x00008001)
        le(3'b101, 32'd4, 32'h00008001, "LHU 4");

        // -------------------------------------------------------------
        // TESTE 3: Escrita e Leitura de Word (SW / LW)
        // -------------------------------------------------------------
        // Escreve Word (0x12345678) no endereço 8
        escreve(3'b010, 32'd8, 32'h12345678);                 // SW
        // Leitura de Word (LW -> 0x12345678)
        le(3'b010, 32'd8, 32'h12345678, "LW 8");

        // -------------------------------------------------------------
        // TESTE 4: Little-endian (byte menos significativo no menor endereço)
        // -------------------------------------------------------------
        le(3'b100, 32'd8,  32'h00000078, "LBU 8");
        le(3'b100, 32'd9,  32'h00000056, "LBU 9");
        le(3'b100, 32'd10, 32'h00000034, "LBU 10");
        le(3'b100, 32'd11, 32'h00000012, "LBU 11");
        le(3'b101, 32'd8,  32'h00005678, "LHU 8");
        le(3'b101, 32'd10, 32'h00001234, "LHU 10");

        // -------------------------------------------------------------
        // TESTE 5: Escrita parcial preserva os bytes vizinhos
        // -------------------------------------------------------------
        escreve(3'b000, 32'd9,  32'hFFFFFFCD);                // SB: só o byte 9
        le(3'b010, 32'd8, 32'h1234CD78, "SB 9 na palavra 8");
        escreve(3'b001, 32'd10, 32'hFFFFBEEF);                // SH: só os bytes 10 e 11
        le(3'b010, 32'd8, 32'hBEEFCD78, "SH 10 na palavra 8");

        // -------------------------------------------------------------
        // TESTE 6: Sem memRead e funct3 inválido
        // -------------------------------------------------------------
        memRead = 0; funct3 = 3'b010; ende_dado = 32'd8; #1;
        if (dado_saida !== 32'd0) begin
            $display("FALHOU (sem memRead): dado_saida=%h, esperado 0", dado_saida);
            erros = erros + 1;
        end else
            $display("PASSOU: sem memRead = 0");
        le(3'b011, 32'd8, 32'h00000000, "funct3 011 le 0");
        escreve(3'b011, 32'd8, 32'h00000000);                 // não deve escrever
        le(3'b010, 32'd8, 32'hBEEFCD78, "funct3 011 nao escreve");

        // -------------------------------------------------------------
        // TESTE 7: Reset
        // -------------------------------------------------------------
        rst = 1;
        memRead = 1; funct3 = 3'b010; ende_dado = 32'd8; #1;
        if (dado_saida !== 32'd0) begin
            $display("FALHOU (leitura com rst): dado_saida=%h, esperado 0", dado_saida);
            erros = erros + 1;
        end else
            $display("PASSOU: leitura com rst = 0");
        memRead = 0;
        escreve(3'b010, 32'd8, 32'hDEADBEEF);                 // ignorada com rst
        rst = 0;
        le(3'b010, 32'd8, 32'hBEEFCD78, "escrita com rst ignorada");

        if (erros == 0) $display("\nTODOS OS TESTES PASSARAM");
        else            $display("\n%0d ERRO(S)", erros);
        $finish;
    end

endmodule
