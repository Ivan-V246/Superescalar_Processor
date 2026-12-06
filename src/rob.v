//==============================================================================
// ROB — Reorder Buffer
//
// Guarda as instruções desde a alocação até o commit, em ordem de programa, e
// as aposenta em ordem: até 3 por ciclo, a partir do head, enquanto estiverem
// prontas.
//
//   - Alocação (em ordem, na entrada da fila do despacho): até 3 por ciclo, nas
//     posições tail, tail+1, tail+2. O rob_id de cada instrução é a sua posição
//     (o despacho o calcula a partir de rob_tail).
//   - Resultado: chega pelo wb dos caminhos, identificado pelo rob_id.
//     Loads: o wb traz o endereço (addr_ready); o Load Buffer lê esse endereço
//     (lrid/laddr) e, quando termina, entrega o dado (lb_done/lb_dado), que
//     substitui o endereço em result; só então o Load fica pronto.
//   - Commit: expõe destino, rd e resultado das instruções que saem (c*).
//   - Consulta de operandos: o despacho apresenta as 3 instruções mais antigas
//     da fila (qrid, qrs1, qrs2). Para cada operando, o ROB procura entre head
//     e qrid-1 o produtor mais recente (escreve rd == rs) e responde:
//       rs = 0                 → espera 0, op = 0
//       sem produtor           → espera 0, op = valor do banco (vb)
//       produtor pronto        → espera 0, op = result do produtor
//       produtor não pronto    → espera 1 (op sem valor)
//     Bypass: um produtor cujo resultado chega no ciclo pelo wb já responde
//     com esse valor (exceto o Load, cujo wb traz o endereço: o dado só vale
//     depois do lb_done, no ciclo seguinte). Um produtor que faz commit no
//     ciclo ainda responde por result; no seguinte, o valor já está no banco.
//   - Recuperação: quando o caminho de desvio erra (flush), valida o desvio B
//     (ainda ocupado?), volta o tail para B+1 e limpa as entradas mais novas.
//     Repassa flush_ok e rob_head para as outras unidades.
//
// Ponteiros (6 bits: o bit extra distingue cheio de vazio; 32 posições):
//   head → próxima instrução a commitar
//   tail → próxima posição livre
//   [head, tail) → ocupadas
//
// Idade: as unidades medem a idade de uma entrada pela distância ao head:
//   uma entrada é mais nova que B se (rob_id - rob_head) > (flush_rob_id - rob_head)
//
// Resultados que chegam para posições livres (instruções já descartadas) são
// ignorados. Premissa: uma posição liberada não é realocada antes de o
// resultado atrasado chegar (os caminhos levam 1 ciclo; a realocação leva mais).
//
// stop: mais de 29 posições ocupadas, porque até 3 instruções podem ser
// alocadas no mesmo ciclo.
//
// Premissa: o despacho entrega os slots válidos em sequência (v = 001, 011 ou
// 111) e o slot k recebe o rob_id tail + k - 1; a alocação aqui não é compactada.
//==============================================================================

module rob(
    input wire clk, rst,

    //---- Alocação: despacho, até 3 instruções por ciclo ----
    input  wire [2:0]  v,                            // Slots válidos
    input  wire [2:0]  dst1, dst2, dst3,             // Destino (000 banco, 010 Load, 100 Store)
    input  wire [4:0]  rd1, rd2, rd3,                // Registrador de destino
    output wire [4:0]  rob_tail,                     // Posição da próxima alocação (rob_id)

    //---- Resultado: caminhos ----
    input  wire [2:0]  wb,                           // Resultado válido em cada porta
    input  wire [4:0]  rid1, rid2, rid3,             // rob_id do resultado
    input  wire [31:0] r1, r2, r3,                   // Resultado (endereço, no Load)

    //---- Load Buffer ----
    input  wire [4:0]  lrid,                         // rob_id do Load em execução
    output wire        lready,                       // O endereço dele já chegou
    output wire [31:0] laddr,                        // Endereço do Load
    input  wire        lb_done,                      // Um Load terminou: pode commitar
    input  wire [4:0]  lb_rid,                       // rob_id desse Load
    input  wire [31:0] lb_dado,                      // Dado desse Load

    //---- Consulta de operandos: despacho (3 mais antigas da fila) e banco ----
    input  wire [4:0]  qrid1, qrid2, qrid3,          // rob_id de cada instrução
    input  wire [4:0]  qrs1_1, qrs1_2, qrs1_3,       // rs1 (0 se não usa)
    input  wire [4:0]  qrs2_1, qrs2_2, qrs2_3,       // rs2 (0 se não usa)
    input  wire [31:0] vb1_1, vb1_2, vb1_3,          // Valor de rs1 lido do banco
    input  wire [31:0] vb2_1, vb2_2, vb2_3,          // Valor de rs2 lido do banco
    output reg         espera1_1, espera1_2, espera1_3, // rs1 ainda não disponível
    output reg         espera2_1, espera2_2, espera2_3, // rs2 ainda não disponível
    output reg  [31:0] op1_1, op1_2, op1_3,          // Valor de rs1
    output reg  [31:0] op2_1, op2_2, op2_3,          // Valor de rs2

    //---- Commit: banco e buffers (0 quando a instrução não sai) ----
    output wire [2:0]  cdst1, cdst2, cdst3,          // Destino
    output wire [4:0]  crid1, crid2, crid3,          // Registrador escrito
    output wire [31:0] cr1, cr2, cr3,                // Resultado

    //---- Recuperação ----
    input  wire        flush,                        // O caminho de desvio errou a previsão
    input  wire [4:0]  flush_rob_id,                 // rob_id do desvio que errou (B)
    output wire        flush_ok,                     // B ainda está no ROB: flush válido
    output wire [4:0]  rob_head,                     // Head: referência de idade

    //---- Controle ----
    output wire        stop                          // ROB quase cheio: o despacho para
);

    // Entradas (a ocupação é dada por head e tail: [head, tail))
    reg        addr_ready [0:31];   // Load: endereço pronto, o Load Buffer pode ler
    reg        ready      [0:31];   // Resultado pronto: pode commitar
    reg [2:0]  dst        [0:31];   // Destino (banco, Load, Store)
    reg [4:0]  rd         [0:31];   // Registrador de destino
    reg [31:0] result     [0:31];   // Resultado (no Load, primeiro o endereço, depois o dado)
    reg [5:0] head, tail;

    // Controle do head: committed = instruções que saem neste ciclo
    // (também lido pelo tb_desempenho)
    wire [5:0] committed;
    wire [5:0] head2 = head + 1;
    wire [5:0] head3 = head + 2;

    // Controle do tail: dispatched = instruções alocadas neste ciclo
    wire [5:0] dispatched;
    wire [5:0] tail2 = tail + 1;
    wire [5:0] tail3 = tail + 2;

    // Commit em ordem: a 2ª e a 3ª só saem se as anteriores saem
    wire c1 = ready[head[4:0]];
    wire c2 = ready[head2[4:0]] & c1;
    wire c3 = ready[head3[4:0]] & c2;

    // Expõe os campos de cada instrução que sai; senão, 0
    assign {cdst1, crid1, cr1} = c1 ? {dst[head[4:0]],  rd[head[4:0]],  result[head[4:0]]}  : 40'b0;
    assign {cdst2, crid2, cr2} = c2 ? {dst[head2[4:0]], rd[head2[4:0]], result[head2[4:0]]} : 40'b0;
    assign {cdst3, crid3, cr3} = c3 ? {dst[head3[4:0]], rd[head3[4:0]], result[head3[4:0]]} : 40'b0;

    // Quantas instruções foram alocadas e quantas saem
    assign dispatched = v[0] + v[1] + v[2];
    assign committed  = c1 + c2 + c3;

    // Endereço do Load em execução, para o Load Buffer
    assign lready = addr_ready[lrid];
    assign laddr  = result[lrid];

    // ROB quase cheio: menos de 3 posições livres (até 3 alocações por ciclo)
    assign stop = ((tail - head) > 6'd29);

    // Tail: rob_id da próxima alocação
    assign rob_tail = tail[4:0];

    // Recuperação: o flush só vale se B ainda está no ROB
    assign rob_head = head[4:0];

    wire [5:0] ocupadas = tail - head;
    wire [4:0] dist_B   = flush_rob_id - head[4:0];
    assign flush_ok = flush && ({1'b0, dist_B} < ocupadas);

    wire [4:0] dist_r1 = rid1   - head[4:0];
    wire [4:0] dist_r2 = rid2   - head[4:0];
    wire [4:0] dist_r3 = rid3   - head[4:0];
    wire [4:0] dist_lb = lb_rid - head[4:0];
    // Um resultado só é aceito se a sua posição está ocupada: resultados de
    // instruções já descartadas são ignorados
    wire aceita1  = ({1'b0, dist_r1} < ocupadas);
    wire aceita2  = ({1'b0, dist_r2} < ocupadas);
    wire aceita3  = ({1'b0, dist_r3} < ocupadas);
    wire aceita_lb = ({1'b0, dist_lb} < ocupadas);

    // Consulta de operandos: 6 buscas (3 instruções x 2 operandos).
    // O laço vai do head para frente; a última correspondência é o produtor
    // mais recente. Store não escreve registrador; desvios condicionais chegam
    // com rd = 0. JAL e JALR são produtores normais (rd = pc + 4).
    reg [4:0]  c_rid [0:5];
    reg [4:0]  c_rs  [0:5];
    reg [31:0] c_vb  [0:5];
    reg        c_esp [0:5];
    reg [31:0] c_val [0:5];
    reg        achou, prod_pronto;
    reg [31:0] prod_val;
    reg [4:0]  prod_pos, pos_c, dist_x;
    integer q, k;

    always @(*) begin
        c_rid[0] = qrid1; c_rs[0] = qrs1_1; c_vb[0] = vb1_1;
        c_rid[1] = qrid1; c_rs[1] = qrs2_1; c_vb[1] = vb2_1;
        c_rid[2] = qrid2; c_rs[2] = qrs1_2; c_vb[2] = vb1_2;
        c_rid[3] = qrid2; c_rs[3] = qrs2_2; c_vb[3] = vb2_2;
        c_rid[4] = qrid3; c_rs[4] = qrs1_3; c_vb[4] = vb1_3;
        c_rid[5] = qrid3; c_rs[5] = qrs2_3; c_vb[5] = vb2_3;

        for (q = 0; q < 6; q = q + 1) begin
            achou = 1'b0; prod_pronto = 1'b0; prod_val = 32'b0; prod_pos = 5'b0;
            dist_x = c_rid[q] - head[4:0];      // entradas mais antigas que a instrução
            for (k = 0; k < 32; k = k + 1) begin
                pos_c = head[4:0] + k[4:0];
                if (k < dist_x && dst[pos_c] != 3'b100 && rd[pos_c] == c_rs[q]) begin
                    achou       = 1'b1;
                    prod_pronto = ready[pos_c];
                    prod_val    = result[pos_c];
                    prod_pos    = pos_c;
                end
            end
            // Bypass: produtor não pronto cujo resultado chega neste ciclo pelo wb.
            // Não vale para o Load, cujo wb traz o endereço (o dado vem pelo lb_done)
            if (achou && !prod_pronto && dst[prod_pos] != 3'b010) begin
                if      (wb[0] && rid1 == prod_pos) begin prod_pronto = 1'b1; prod_val = r1; end
                else if (wb[1] && rid2 == prod_pos) begin prod_pronto = 1'b1; prod_val = r2; end
                else if (wb[2] && rid3 == prod_pos) begin prod_pronto = 1'b1; prod_val = r3; end
            end
            if (c_rs[q] == 5'd0) begin c_esp[q] = 1'b0;         c_val[q] = 32'b0;   end
            else if (!achou)     begin c_esp[q] = 1'b0;         c_val[q] = c_vb[q]; end
            else                 begin c_esp[q] = !prod_pronto; c_val[q] = prod_val; end
        end

        {espera1_1, espera2_1, espera1_2, espera2_2, espera1_3, espera2_3} =
            {c_esp[0], c_esp[1], c_esp[2], c_esp[3], c_esp[4], c_esp[5]};
        {op1_1, op2_1, op1_2, op2_2, op1_3, op2_3} =
            {c_val[0], c_val[1], c_val[2], c_val[3], c_val[4], c_val[5]};
    end

    reg [4:0] dist_i;

    integer i;
    always @(posedge clk) begin
        if (rst) begin
            head <= 6'd0;
            tail <= 6'd0;
            for (i = 0; i < 32; i = i + 1) begin
                addr_ready[i] <= 1'b0;
                ready[i]      <= 1'b0;
            end
        end else begin
            head <= head + committed;

            if (flush_ok)
                tail <= head + {1'b0, dist_B} + 6'd1;
            else
                tail <= tail + dispatched;

            // Se a instrução vem do despacho de forma válida, guarda ela
            if(v[0] && !flush_ok) begin
                dst[tail[4:0]] <= dst1; rd[tail[4:0]] <= rd1; result[tail[4:0]] <= 32'b0;
                addr_ready[tail[4:0]] <= 1'b0; ready[tail[4:0]] <= 1'b0;
            end
            if(v[1] && !flush_ok) begin
                dst[tail2[4:0]] <= dst2; rd[tail2[4:0]] <= rd2; result[tail2[4:0]] <= 32'b0;
                addr_ready[tail2[4:0]] <= 1'b0; ready[tail2[4:0]] <= 1'b0;
            end
            if(v[2] && !flush_ok) begin
                dst[tail3[4:0]] <= dst3; rd[tail3[4:0]] <= rd3; result[tail3[4:0]] <= 32'b0;
                addr_ready[tail3[4:0]] <= 1'b0; ready[tail3[4:0]] <= 1'b0;
            end

            // Se a instrução foi resolvida, guarda o resultado; no Load é o endereço
            // (addr_ready), nas outras o resultado final (ready)
            if(wb[0] && aceita1) begin
                result[rid1] <= r1;
                if(dst[rid1] == 3'b010) addr_ready[rid1] <= 1'b1;
                else                    ready[rid1]      <= 1'b1;
            end

            if(wb[1] && aceita2) begin
                result[rid2] <= r2;
                if(dst[rid2] == 3'b010) addr_ready[rid2] <= 1'b1;
                else                    ready[rid2]      <= 1'b1;
            end

            if(wb[2] && aceita3) begin
                result[rid3] <= r3;
                if(dst[rid3] == 3'b010) addr_ready[rid3] <= 1'b1;
                else                    ready[rid3]      <= 1'b1;
            end

            // Load Buffer entrega o dado — pode commitar. O endereço não é mais
            // usado (o LB já leu), então o dado o substitui e sai no commit.
            if(lb_done && aceita_lb) begin
                result[lb_rid] <= lb_dado;
                ready[lb_rid]  <= 1'b1;
            end

            // Se foi commitada, deixa de estar pronta (a posição fica livre)
            if(c1) begin addr_ready[head[4:0]]  <= 1'b0; ready[head[4:0]]  <= 1'b0; end
            if(c2) begin addr_ready[head2[4:0]] <= 1'b0; ready[head2[4:0]] <= 1'b0; end
            if(c3) begin addr_ready[head3[4:0]] <= 1'b0; ready[head3[4:0]] <= 1'b0; end

            // Limpeza das entradas mais novas que B.
            // Fica por último para vencer os wb do mesmo ciclo (vale a última atribuição).
            if (flush_ok) begin
                for (i = 0; i < 32; i = i + 1) begin
                    dist_i = i[4:0] - head[4:0];
                    if (dist_i > dist_B) begin
                        addr_ready[i] <= 1'b0;
                        ready[i]      <= 1'b0;
                    end
                end
            end
        end
    end
endmodule
