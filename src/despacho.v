//Despacho com envio fora de ordem
//
//Entrada (em ordem): até 3 instruções por ciclo vindas da MEI entram na fila. Nesse
//momento cada uma reserva sua posição no ROB (rob_id) e, se for load ou store, no
//Load ou Store Buffer.
//
//Envio (fora de ordem, numa janela de 3): a cada ciclo o despacho pega as 3 instruções
//mais antigas ainda não enviadas da fila (slot 1 = a mais antiga) e consulta o ROB com
//o rob_id, o rs1 e o rs2 de cada uma. O ROB responde, no mesmo ciclo, um bit de espera
//e o valor de cada operando. Um slot pode sair se for válido, se nenhum dos seus
//operandos estiver em espera e se não houver flush_ok:
//  - caminho 1 e 2: o primeiro e o segundo slot comum escolhidos;
//  - caminho 3: o desvio escolhido (BEQ..BGEU, JAL, JALR).
//Os valores op1/op2 do slot escolhido vão para path*_rs*_data (no Store, op2 é o dado).
//Um operando que a instrução não usa vai ao ROB com rs = 0.
//Regras de ordem (aplicadas aos 3 slots, do mais antigo para o mais novo):
//  - instruções de ULA passam na frente de qualquer outra;
//  - loads e stores saem em ordem entre si (nenhum passa na frente de outro mais antigo);
//  - desvios saem em ordem entre si;
//  - nada passa na frente de uma instrução de parada (ECALL, EBREAK, toda zero).
//
//As posições da fila continuam em ordem de programa. Uma instrução enviada deixa um
//"buraco" (vivo = 0), e o head avança quando a posição da frente fica vazia.
//
//Descarte (flush_ok): as instruções mais novas que o desvio B que errou são removidas.
//A idade é medida pela distância ao head do ROB, como no ROB e nos buffers. No ciclo
//do descarte nada é enviado nem alocado.
//
//Contadores de desempenho: ver o fim do arquivo.
module despacho(
    input wire clk, rst,

    //Instruções enviadas pela MEI
    input  wire [2:0]  mei_valid,
    input  wire [31:0] mei_instr0, mei_instr1, mei_instr2,
    input  wire [31:0] mei_ordem0, mei_ordem1, mei_ordem2,
    input  wire [9:0]  mei_pc0, mei_pc1, mei_pc2,

    output wire        mei_stop,       //Fila quase cheia
    output reg         pc_advence,     //O grupo foi aceito: a busca pode avançar
    output wire [4:0]  ocupacao,       //Posições ocupadas da fila

    //Alocação no ROB e nos buffers (na entrada da fila)
    input  wire        stop,           //ROB cheio
    input  wire [4:0]  Rob_tail,
    input  wire        load_buffer_stop,
    input  wire        store_buffer_stop,
    input  wire [4:0]  sb_tail, lb_tail,  //Pontos de corte dos buffers
    output reg  [2:0]  v,
    output reg  [2:0]  dst1, dst2, dst3,
    output reg  [4:0]  rd1, rd2, rd3,
    output reg  [4:0]  rob_id1, rob_id2, rob_id3,
    output wire [31:0] dado1, dado2, dado3,   //Não usados (o dado do store vai no envio)

    //IVAN FEATURE: Tamanho do acesso (funct3) de cada slot alocado, para os Load/Store Buffers
    output reg  [2:0]  funct3_1, funct3_2, funct3_3,

    //Consulta de operandos ao ROB: as 3 instruções mais antigas ainda não enviadas
    //(slot 1 = a mais antiga). rs = 0 quando a instrução não usa o operando ou o slot está vazio.
    output reg  [4:0]  qrid1, qrid2, qrid3,
    output reg  [4:0]  qrs1_1, qrs1_2, qrs1_3,
    output reg  [4:0]  qrs2_1, qrs2_2, qrs2_3,
    //Resposta do ROB, no mesmo ciclo (combinacional)
    input  wire        espera1_1, espera1_2, espera1_3,   //operando 1 do slot k ainda não disponível
    input  wire        espera2_1, espera2_2, espera2_3,   //operando 2 do slot k ainda não disponível
    input  wire [31:0] op1_1, op1_2, op1_3,
    input  wire [31:0] op2_1, op2_2, op2_3,

    //Descarte
    input  wire        flush_ok,
    input  wire [4:0]  flush_rob_id,
    input  wire [4:0]  rob_head,

    //Caminhos 1 e 2 (instruções comuns)
    input  wire        path1_ready, path2_ready,
    output reg         path1_valid, path2_valid,
    output reg  [31:0] path1_instr, path2_instr,
    output reg  [31:0] path1_ordem, path2_ordem,
    output reg  [9:0]  path1_pc, path2_pc,
    output reg  [4:0]  path1_rs1_addr, path1_rs2_addr,
    output reg  [4:0]  path2_rs1_addr, path2_rs2_addr,
    output reg  [4:0]  path1_rob_id, path2_rob_id,
    output reg         path1_previu, path2_previu,
    output reg  [9:0]  path1_alvo, path2_alvo,
    output reg  [4:0]  path1_sb_tail, path2_sb_tail,
    output reg  [4:0]  path1_lb_tail, path2_lb_tail,
    output reg  [3:0]  path1_alu_op, path2_alu_op,
    output reg  [31:0] path1_imm, path2_imm,
    output reg  [31:0] path1_rs1_data, path1_rs2_data,   //Valores dos operandos (vindos do ROB)
    output reg  [31:0] path2_rs1_data, path2_rs2_data,

    //Dado do store, para o Store Buffer, no envio
    output reg         store1_valid, store2_valid,
    output reg  [4:0]  store1_rob_id, store2_rob_id,
    output reg  [31:0] store1_dado, store2_dado,

    //Caminho 3 (desvios)
    input  wire        path3_ready,
    output reg         path3_valid,
    output reg  [31:0] path3_instr,
    output reg  [31:0] path3_ordem,
    output reg  [9:0]  path3_pc,
    output reg  [4:0]  path3_rs1_addr, path3_rs2_addr,
    output reg  [4:0]  path3_rob_id,
    output reg         path3_previu,
    output reg  [9:0]  path3_alvo,
    output reg  [4:0]  path3_sb_tail, path3_lb_tail,
    output reg  [31:0] path3_imm,
    output reg  [31:0] path3_rs1_data, path3_rs2_data,   //Valores dos operandos (vindos do ROB)

    //Sinais enviados pela BTB
    input wire previu0, previu1, previu2,
    input wire [9:0] alvo0, alvo1, alvo2
);
    localparam [2:0] DST_REG   = 3'b000;
    localparam [2:0] DST_LOAD  = 3'b010;
    localparam [2:0] DST_STORE = 3'b100;

    assign dado1 = 32'd0; assign dado2 = 32'd0; assign dado3 = 32'd0;

    //------------------------------------------------------------------
    //Fila
    //Layout de cada posição:
    // [102] parada [101] desvio [100] memória
    // [99:95] lb_tail  [94:90] sb_tail  [89:80] alvo  [79] previu
    // [78:74] rob_id   [73:64] pc       [63:32] ordem [31:0] instr
    //------------------------------------------------------------------
    reg [102:0] buffer [0:15];
    reg [15:0]  vivo;          //posição com instrução ainda não enviada
    //Cópias pequenas dos campos que a seleção da janela e o descarte examinam em todas as
    //posições. Assim a memória da fila só é lida nas 3 posições da janela, o que mantém a
    //síntese viável.
    reg [15:0]  q_par, q_desv, q_mem;
    reg [79:0]  q_rob;         //16 posições x 5 bits
    reg [4:0]   head, tail;    //5 bits: o bit extra distingue fila cheia de vazia
    wire [4:0]  count = tail - head;   //posições entre head e tail (vivas ou buracos)

    assign ocupacao = count;
    assign mei_stop = (count >= 5'd14);

    //------------------------------------------------------------------
    //Operandos usados, pelo opcode (o não usado vai ao ROB com rs = 0)
    //------------------------------------------------------------------
    function usa_rs1;
        input [6:0] opc;
        usa_rs1 = (opc == 7'b0110011) ||   //tipo R
                  (opc == 7'b0010011) ||   //tipo I (ULA)
                  (opc == 7'b0000011) ||   //Load
                  (opc == 7'b0100011) ||   //Store
                  (opc == 7'b1100011) ||   //Branch
                  (opc == 7'b1100111);     //JALR
    endfunction

    function usa_rs2;
        input [6:0] opc;
        usa_rs2 = (opc == 7'b0110011) ||   //tipo R
                  (opc == 7'b0100011) ||   //Store (dado)
                  (opc == 7'b1100011);     //Branch
    endfunction

    //------------------------------------------------------------------
    //Decodificação na entrada
    //------------------------------------------------------------------
    wire [2:0] e_dst  [0:2];
    wire [4:0] e_rd   [0:2];
    wire       e_desv [0:2];
    wire       e_par  [0:2];
    wire [2:0] e_f3   [0:2];   //IVAN FEATURE: funct3 de memória de cada slot da entrada

    //IVAN FEATURE: .mem_funct3 ligado em e_f3
    decoder decE0 (.instr(mei_instr0), .instr_valid(), .parada(e_par[0]), .ilegal(), .desvio(e_desv[0]),
        .dst(e_dst[0]), .rs1(), .rs2(), .rd(e_rd[0]), .alu_op(), .mem_funct3(e_f3[0]), .imm());
    decoder decE1 (.instr(mei_instr1), .instr_valid(), .parada(e_par[1]), .ilegal(), .desvio(e_desv[1]),
        .dst(e_dst[1]), .rs1(), .rs2(), .rd(e_rd[1]), .alu_op(), .mem_funct3(e_f3[1]), .imm());
    decoder decE2 (.instr(mei_instr2), .instr_valid(), .parada(e_par[2]), .ilegal(), .desvio(e_desv[2]),
        .dst(e_dst[2]), .rs1(), .rs2(), .rd(e_rd[2]), .alu_op(), .mem_funct3(e_f3[2]), .imm());

    //------------------------------------------------------------------
    //Pulos previstos pela BTB
    //------------------------------------------------------------------

    reg [2:0] ent_valid;     //instruções do grupo que realmente podem entrar
    reg       redir;         //este grupo termina em salto previsto
    reg [9:0] alvo_redir;    //para onde a busca deve ir

    always @* begin
        ent_valid = 3'b000; redir = 0; alvo_redir = 10'd0;

        ent_valid[0] = mei_valid[0];
        if (mei_valid[0] && e_desv[0] && previu0) begin
            redir = 1; alvo_redir = alvo0;
        end else begin
            ent_valid[1] = mei_valid[1];
            if (mei_valid[1] && e_desv[1] && previu1) begin
                redir = 1; alvo_redir = alvo1;
            end else begin
                ent_valid[2] = mei_valid[2];
                if (mei_valid[2] && e_desv[2] && previu2) begin
                    redir = 1; alvo_redir = alvo2;
                end
            end
        end
    end

    //------------------------------------------------------------------
    //Entrada na fila e alocação
    //------------------------------------------------------------------
    reg [2:0] n_in;
    reg [4:0] free_slots;
    reg       ent_load, ent_store, accept_in;
    reg [1:0] k_aloc;
    integer   j;

    always @* begin
        n_in = {2'b00, ent_valid[0]} + {2'b00, ent_valid[1]} + {2'b00, ent_valid[2]};
        free_slots = 5'd16 - count;

        ent_load  = (ent_valid[0] && e_dst[0] == DST_LOAD)  || (ent_valid[1] && e_dst[1] == DST_LOAD)  ||
                    (ent_valid[2] && e_dst[2] == DST_LOAD);
        ent_store = (ent_valid[0] && e_dst[0] == DST_STORE) || (ent_valid[1] && e_dst[1] == DST_STORE) ||
                    (ent_valid[2] && e_dst[2] == DST_STORE);

        //No ciclo do descarte, o que chega da MEI é do caminho errado
        accept_in = !mei_stop && (n_in <= free_slots) && !stop && !flush_ok &&
                    !(ent_load && load_buffer_stop) && !(ent_store && store_buffer_stop);
        pc_advence = accept_in && (n_in != 0);

        v = 3'b000;
        dst1 = DST_REG; dst2 = DST_REG; dst3 = DST_REG;
        rd1 = 5'd0; rd2 = 5'd0; rd3 = 5'd0;
        rob_id1 = Rob_tail; rob_id2 = Rob_tail + 5'd1; rob_id3 = Rob_tail + 5'd2;
        funct3_1 = 3'b010; funct3_2 = 3'b010; funct3_3 = 3'b010;  //IVAN FEATURE

        //O k-ésimo válido usa o slot k e o rob_id Rob_tail + k
        k_aloc = 2'd0;
        if (accept_in) begin
            for (j = 0; j < 3; j = j + 1) begin
                if (ent_valid[j]) begin
                    case (k_aloc)
                        2'd0: begin
                            v[0] = 1'b1; dst1 = e_dst[j]; rd1 = e_rd[j];
                            funct3_1 = e_f3[j];  //IVAN FEATURE
                        end
                        2'd1: begin
                            v[1] = 1'b1; dst2 = e_dst[j]; rd2 = e_rd[j];
                            funct3_2 = e_f3[j];  //IVAN FEATURE
                        end
                        default: begin
                            v[2] = 1'b1; dst3 = e_dst[j]; rd3 = e_rd[j];
                            funct3_3 = e_f3[j];  //IVAN FEATURE
                        end
                    endcase
                    k_aloc = k_aloc + 2'd1;
                end
            end
        end
    end

    assign redir_busca = pc_advence && redir;
    assign alvo_busca  = alvo_redir;

    //------------------------------------------------------------------
    //Janela: as 3 instruções mais antigas ainda não enviadas (slot 1 = a mais antiga)
    //------------------------------------------------------------------
    reg [3:0] w_pos0, w_pos1, w_pos2;  //posição na fila de cada slot
    reg [2:0] w_ok;                    //slot ocupado
    reg [1:0] n_w;
    reg [3:0] pos_w;
    integer   i;

    always @* begin
        w_pos0 = 4'd0; w_pos1 = 4'd0; w_pos2 = 4'd0;
        w_ok = 3'b000; n_w = 2'd0;
        for (i = 0; i < 16; i = i + 1) begin
            pos_w = head[3:0] + i[3:0];
            if (i < count && vivo[pos_w] && n_w != 2'd3) begin
                case (n_w)
                    2'd0:    begin w_pos0 = pos_w; w_ok[0] = 1'b1; end
                    2'd1:    begin w_pos1 = pos_w; w_ok[1] = 1'b1; end
                    default: begin w_pos2 = pos_w; w_ok[2] = 1'b1; end
                endcase
                n_w = n_w + 2'd1;
            end
        end
    end

    //Só as 3 posições da janela são lidas da memória da fila
    wire [102:0] win0 = buffer[w_pos0];
    wire [102:0] win1 = buffer[w_pos1];
    wire [102:0] win2 = buffer[w_pos2];

    wire [2:0]  w_dst0, w_dst1, w_dst2;
    wire [3:0]  w_alu0, w_alu1, w_alu2;
    wire [31:0] w_imm0, w_imm1, w_imm2;

    decoder decW0 (.instr(win0[31:0]), .instr_valid(), .parada(), .ilegal(), .desvio(),
        .dst(w_dst0), .rs1(), .rs2(), .rd(), .alu_op(w_alu0), .mem_funct3(), .imm(w_imm0));
    decoder decW1 (.instr(win1[31:0]), .instr_valid(), .parada(), .ilegal(), .desvio(),
        .dst(w_dst1), .rs1(), .rs2(), .rd(), .alu_op(w_alu1), .mem_funct3(), .imm(w_imm1));
    decoder decW2 (.instr(win2[31:0]), .instr_valid(), .parada(), .ilegal(), .desvio(),
        .dst(w_dst2), .rs1(), .rs2(), .rd(), .alu_op(w_alu2), .mem_funct3(), .imm(w_imm2));

    //------------------------------------------------------------------
    //Consulta ao ROB
    //------------------------------------------------------------------
    always @* begin
        qrid1  = w_ok[0] ? q_rob[w_pos0*5 +: 5] : 5'd0;
        qrid2  = w_ok[1] ? q_rob[w_pos1*5 +: 5] : 5'd0;
        qrid3  = w_ok[2] ? q_rob[w_pos2*5 +: 5] : 5'd0;

        qrs1_1 = (w_ok[0] && usa_rs1(win0[6:0])) ? win0[19:15] : 5'd0;
        qrs1_2 = (w_ok[1] && usa_rs1(win1[6:0])) ? win1[19:15] : 5'd0;
        qrs1_3 = (w_ok[2] && usa_rs1(win2[6:0])) ? win2[19:15] : 5'd0;

        qrs2_1 = (w_ok[0] && usa_rs2(win0[6:0])) ? win0[24:20] : 5'd0;
        qrs2_2 = (w_ok[1] && usa_rs2(win1[6:0])) ? win1[24:20] : 5'd0;
        qrs2_3 = (w_ok[2] && usa_rs2(win2[6:0])) ? win2[24:20] : 5'd0;
    end

    //Slot pronto: válido, sem operando em espera e fora do ciclo de descarte
    wire [2:0] w_pr;
    assign w_pr[0] = w_ok[0] && !espera1_1 && !espera2_1 && !flush_ok;
    assign w_pr[1] = w_ok[1] && !espera1_2 && !espera2_2 && !flush_ok;
    assign w_pr[2] = w_ok[2] && !espera1_3 && !espera2_3 && !flush_ok;

    //------------------------------------------------------------------
    //Seleção fora de ordem, entre os 3 slots
    //------------------------------------------------------------------
    reg        s1_ok, s2_ok, s3_ok;    //caminho recebeu instrução neste ciclo
    reg [1:0]  s1_k, s2_k, s3_k;       //slot escolhido para cada caminho
    reg [3:0]  s1_pos, s2_pos, s3_pos; //posição na fila do slot escolhido
    reg        mem_bloq, desv_bloq, barreira, antiga_esperando;
    reg [3:0]  pos;
    reg        pr, escolhida;
    reg [1:0]  n_out;
    reg [1:0]  n_fora;                 //quantas das escolhidas passaram na frente de alguém
    reg        alguma_viva, alguma_pronta, fim_na_frente;
    integer    k;

    always @* begin
        s1_ok = 0; s2_ok = 0; s3_ok = 0;
        s1_k = 0; s2_k = 0; s3_k = 0;
        s1_pos = 0; s2_pos = 0; s3_pos = 0;
        mem_bloq = 0; desv_bloq = 0; barreira = 0; antiga_esperando = 0;
        n_out = 0; n_fora = 0;
        alguma_viva = 0; alguma_pronta = 0; fim_na_frente = 0;

        for (k = 0; k < 3; k = k + 1) begin
            case (k)
                0:       pos = w_pos0;
                1:       pos = w_pos1;
                default: pos = w_pos2;
            endcase
            if (w_ok[k] && !barreira) begin
                if (!alguma_viva && q_par[pos]) fim_na_frente = 1'b1;
                alguma_viva = 1'b1;
                pr = w_pr[k];
                if (pr && !q_par[pos]) alguma_pronta = 1'b1;
                escolhida = 1'b0;

                if (q_par[pos]) begin
                    //Parada: nada mais novo sai
                    barreira = 1'b1;
                end else if (q_desv[pos]) begin
                    //Desvio: caminho 3, em ordem entre desvios
                    if (!desv_bloq && pr && !s3_ok && path3_ready) begin
                        s3_ok = 1'b1; s3_k = k[1:0]; s3_pos = pos; escolhida = 1'b1;
                    end else
                        desv_bloq = 1'b1;
                end else begin
                    //Comum: caminho 1 ou 2; memória em ordem entre loads e stores
                    if (pr && !(q_mem[pos] && mem_bloq)) begin
                        if (!s1_ok && path1_ready) begin
                            s1_ok = 1'b1; s1_k = k[1:0]; s1_pos = pos; escolhida = 1'b1;
                        end else if (!s2_ok && path2_ready) begin
                            s2_ok = 1'b1; s2_k = k[1:0]; s2_pos = pos; escolhida = 1'b1;
                        end
                    end
                    if (q_mem[pos] && !escolhida) mem_bloq = 1'b1;
                end

                if (escolhida) begin
                    n_out = n_out + 2'd1;
                    if (antiga_esperando) n_fora = n_fora + 2'd1;
                end else
                    antiga_esperando = 1'b1;
            end
        end
    end

    //------------------------------------------------------------------
    //Saídas para os caminhos
    //------------------------------------------------------------------
    reg [102:0] e1, e2, e3;
    reg [2:0]   d1_dst, d2_dst;
    reg [4:0]   r1_rs1, r1_rs2, r2_rs1, r2_rs2, r3_rs1, r3_rs2;

    always @* begin
        //Caminho 1
        case (s1_k)
            2'd0: begin e1 = win0; d1_dst = w_dst0; path1_alu_op = w_alu0; path1_imm = w_imm0;
                        r1_rs1 = qrs1_1; r1_rs2 = qrs2_1; path1_rs1_data = op1_1; path1_rs2_data = op2_1; end
            2'd1: begin e1 = win1; d1_dst = w_dst1; path1_alu_op = w_alu1; path1_imm = w_imm1;
                        r1_rs1 = qrs1_2; r1_rs2 = qrs2_2; path1_rs1_data = op1_2; path1_rs2_data = op2_2; end
            default: begin e1 = win2; d1_dst = w_dst2; path1_alu_op = w_alu2; path1_imm = w_imm2;
                        r1_rs1 = qrs1_3; r1_rs2 = qrs2_3; path1_rs1_data = op1_3; path1_rs2_data = op2_3; end
        endcase
        //Caminho 2
        case (s2_k)
            2'd0: begin e2 = win0; d2_dst = w_dst0; path2_alu_op = w_alu0; path2_imm = w_imm0;
                        r2_rs1 = qrs1_1; r2_rs2 = qrs2_1; path2_rs1_data = op1_1; path2_rs2_data = op2_1; end
            2'd1: begin e2 = win1; d2_dst = w_dst1; path2_alu_op = w_alu1; path2_imm = w_imm1;
                        r2_rs1 = qrs1_2; r2_rs2 = qrs2_2; path2_rs1_data = op1_2; path2_rs2_data = op2_2; end
            default: begin e2 = win2; d2_dst = w_dst2; path2_alu_op = w_alu2; path2_imm = w_imm2;
                        r2_rs1 = qrs1_3; r2_rs2 = qrs2_3; path2_rs1_data = op1_3; path2_rs2_data = op2_3; end
        endcase
        //Caminho 3
        case (s3_k)
            2'd0: begin e3 = win0; path3_imm = w_imm0;
                        r3_rs1 = qrs1_1; r3_rs2 = qrs2_1; path3_rs1_data = op1_1; path3_rs2_data = op2_1; end
            2'd1: begin e3 = win1; path3_imm = w_imm1;
                        r3_rs1 = qrs1_2; r3_rs2 = qrs2_2; path3_rs1_data = op1_2; path3_rs2_data = op2_2; end
            default: begin e3 = win2; path3_imm = w_imm2;
                        r3_rs1 = qrs1_3; r3_rs2 = qrs2_3; path3_rs1_data = op1_3; path3_rs2_data = op2_3; end
        endcase

        path1_valid = s1_ok;
        path1_instr = s1_ok ? e1[31:0] : 32'd0;  path1_ordem = e1[63:32];  path1_pc = e1[73:64];
        path1_rob_id = e1[78:74];  path1_previu = e1[79];  path1_alvo = e1[89:80];
        path1_sb_tail = e1[94:90]; path1_lb_tail = e1[99:95];
        path1_rs1_addr = s1_ok ? r1_rs1 : 5'd0;  path1_rs2_addr = s1_ok ? r1_rs2 : 5'd0;

        path2_valid = s2_ok;
        path2_instr = s2_ok ? e2[31:0] : 32'd0;  path2_ordem = e2[63:32];  path2_pc = e2[73:64];
        path2_rob_id = e2[78:74];  path2_previu = e2[79];  path2_alvo = e2[89:80];
        path2_sb_tail = e2[94:90]; path2_lb_tail = e2[99:95];
        path2_rs1_addr = s2_ok ? r2_rs1 : 5'd0;  path2_rs2_addr = s2_ok ? r2_rs2 : 5'd0;

        path3_valid = s3_ok;
        path3_instr = s3_ok ? e3[31:0] : 32'd0;  path3_ordem = e3[63:32];  path3_pc = e3[73:64];
        path3_rob_id = e3[78:74];  path3_previu = e3[79];  path3_alvo = e3[89:80];
        path3_sb_tail = e3[94:90]; path3_lb_tail = e3[99:95];
        path3_rs1_addr = s3_ok ? r3_rs1 : 5'd0;  path3_rs2_addr = s3_ok ? r3_rs2 : 5'd0;

        //Dado do store (op2 do slot) vai ao Store Buffer pelo rob_id
        store1_valid = s1_ok && (d1_dst == DST_STORE);
        store1_rob_id = e1[78:74];  store1_dado = path1_rs2_data;
        store2_valid = s2_ok && (d2_dst == DST_STORE);
        store2_rob_id = e2[78:74];  store2_dado = path2_rs2_data;
    end

    //------------------------------------------------------------------
    //Descarte: primeira posição mais nova que B (as seguintes também são)
    //------------------------------------------------------------------
    wire [4:0] dist_B = flush_rob_id - rob_head;
    reg  [4:0] dist_p;
    reg  [4:0] pos_corte;
    reg        achou_corte;
    reg  [3:0] pos_f;
    integer    f;

    always @* begin
        achou_corte = 1'b0;
        pos_corte = tail;
        for (f = 0; f < 16; f = f + 1) begin
            pos_f = head[3:0] + f[3:0];
            dist_p = q_rob[pos_f*5 +: 5] - rob_head;
            if (f < count && !achou_corte && dist_p > dist_B) begin
                achou_corte = 1'b1;
                pos_corte = head + f[4:0];
            end
        end
    end

    //------------------------------------------------------------------
    //Atualização da fila
    //------------------------------------------------------------------
    reg [15:0] vivo_n;
    reg [4:0]  head_n, tail_n, w;
    reg [4:0]  sb_corte, lb_corte;
    reg        parou;
    reg [102:0] nova;
    reg [4:0]  n_rem;
    integer    q;

    always @(posedge clk) begin
        if (rst) begin
            head <= 5'd0; tail <= 5'd0; vivo <= 16'd0;
            q_par <= 16'd0; q_desv <= 16'd0; q_mem <= 16'd0; q_rob <= 80'd0;
            for (q = 0; q < 16; q = q + 1) buffer[q] <= 103'd0;
        end else begin
            vivo_n = vivo;
            tail_n = tail;

            //Enviadas viram buracos
            if (s1_ok) vivo_n[s1_pos] = 1'b0;
            if (s2_ok) vivo_n[s2_pos] = 1'b0;
            if (s3_ok) vivo_n[s3_pos] = 1'b0;

            if (flush_ok) begin
                //Remove as mais novas que B
                if (achou_corte) begin
                    tail_n = pos_corte;
                    //Posições removidas: de pos_corte até o fim da fila
                    n_rem = tail - pos_corte;
                    for (q = 0; q < 16; q = q + 1)
                        if (q < n_rem) vivo_n[pos_corte[3:0] + q[3:0]] = 1'b0;
                end
            end else if (accept_in) begin
                //Entrada em ordem; loads e stores desta entrada ficam antes do corte das seguintes
                w = tail;
                sb_corte = sb_tail;
                lb_corte = lb_tail;
                for (q = 0; q < 3; q = q + 1) begin
                    if (ent_valid[q]) begin
                        case (q)
                            0: nova = {e_par[0], e_desv[0], (e_dst[0] == DST_LOAD || e_dst[0] == DST_STORE),
                                       lb_corte, sb_corte, alvo0, previu0, Rob_tail + (w - tail),
                                       mei_pc0, mei_ordem0, mei_instr0};
                            1: nova = {e_par[1], e_desv[1], (e_dst[1] == DST_LOAD || e_dst[1] == DST_STORE),
                                       lb_corte, sb_corte, alvo1, previu1, Rob_tail + (w - tail),
                                       mei_pc1, mei_ordem1, mei_instr1};
                            default: nova = {e_par[2], e_desv[2], (e_dst[2] == DST_LOAD || e_dst[2] == DST_STORE),
                                       lb_corte, sb_corte, alvo2, previu2, Rob_tail + (w - tail),
                                       mei_pc2, mei_ordem2, mei_instr2};
                        endcase
                        buffer[w[3:0]] <= nova;
                        q_par[w[3:0]]  <= nova[102];
                        q_desv[w[3:0]] <= nova[101];
                        q_mem[w[3:0]]  <= nova[100];
                        q_rob[w[3:0]*5 +: 5] <= nova[78:74];
                        vivo_n[w[3:0]] = 1'b1;
                        if (nova[100] && e_dst[q] == DST_STORE) sb_corte = sb_corte + 5'd1;
                        if (nova[100] && e_dst[q] == DST_LOAD)  lb_corte = lb_corte + 5'd1;
                        w = w + 5'd1;
                    end
                end
                tail_n = w;
            end

            //O head avança sobre os buracos da frente
            head_n = head;
            parou = 1'b0;
            for (q = 0; q < 16; q = q + 1) begin
                if (!parou && head_n != tail_n && !vivo_n[head_n[3:0]]) head_n = head_n + 5'd1;
                else parou = 1'b1;
            end
            head  <= head_n;
            tail  <= tail_n;
            vivo  <= vivo_n;
        end
    end

    //------------------------------------------------------------------
    //Contadores de desempenho (só leitura pelos testbenches, sem portas)
    //  ciclos            -> ciclos desde o reset
    //  enviadas          -> instruções enviadas aos caminhos
    //  fora_de_ordem     -> enviadas passando na frente de uma mais antiga que esperava
    //  envio_1/2/3       -> ciclos em que saíram 1, 2 ou 3 instruções
    //  parado_vazia      -> nada saiu: fila sem instruções a enviar
    //  parado_operandos  -> nada saiu: nenhum dos 3 slots com operandos prontos
    //  parado_estrutura  -> nada saiu: havia pronta, mas caminho ocupado ou ordem a respeitar
    //  parado_descarte   -> ciclo de descarte
    //  parado_fim        -> nada saiu: a mais antiga é uma parada (fim do programa)
    //  entrada_bloqueada -> havia grupo da MEI e ele não entrou (fila, ROB ou buffers cheios),
    //                       sem contar depois do fim do programa
    //------------------------------------------------------------------
    reg [31:0] cnt_ciclos, cnt_enviadas, cnt_fora_de_ordem;
    reg [31:0] cnt_envio_1, cnt_envio_2, cnt_envio_3;
    reg [31:0] cnt_parado_vazia, cnt_parado_operandos, cnt_parado_estrutura;
    reg [31:0] cnt_parado_descarte, cnt_parado_fim, cnt_entrada_bloqueada;

    always @(posedge clk) begin
        if (rst) begin
            cnt_ciclos <= 0; cnt_enviadas <= 0; cnt_fora_de_ordem <= 0;
            cnt_envio_1 <= 0; cnt_envio_2 <= 0; cnt_envio_3 <= 0;
            cnt_parado_vazia <= 0; cnt_parado_operandos <= 0; cnt_parado_estrutura <= 0;
            cnt_parado_descarte <= 0; cnt_parado_fim <= 0; cnt_entrada_bloqueada <= 0;
        end else begin
            cnt_ciclos        <= cnt_ciclos + 1;
            cnt_enviadas      <= cnt_enviadas + n_out;
            cnt_fora_de_ordem <= cnt_fora_de_ordem + n_fora;
            if (n_out == 2'd1) cnt_envio_1 <= cnt_envio_1 + 1;
            if (n_out == 2'd2) cnt_envio_2 <= cnt_envio_2 + 1;
            if (n_out == 2'd3) cnt_envio_3 <= cnt_envio_3 + 1;
            if (n_out == 2'd0) begin
                if (flush_ok)            cnt_parado_descarte  <= cnt_parado_descarte + 1;
                else if (!alguma_viva)   cnt_parado_vazia     <= cnt_parado_vazia + 1;
                else if (fim_na_frente)  cnt_parado_fim       <= cnt_parado_fim + 1;
                else if (!alguma_pronta) cnt_parado_operandos <= cnt_parado_operandos + 1;
                else                     cnt_parado_estrutura <= cnt_parado_estrutura + 1;
            end
            if (mei_valid != 3'b000 && !accept_in && !flush_ok && !fim_na_frente)
                cnt_entrada_bloqueada <= cnt_entrada_bloqueada + 1;
        end
    end

endmodule
