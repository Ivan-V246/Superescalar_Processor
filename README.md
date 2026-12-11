# Processador Superescalar RV32I

Processador RISC-V de 32 bits (RV32I) superescalar de 3 vias, com execução
fora de ordem e especulação de desvios, descrito em Verilog e sintetizado com
LibreLane (SKY130).

- Busca, alocação e commit de até **3 instruções por ciclo**
- **Previsão de desvios** com BTB de 32 entradas (contador de 2 bits)
- **Envio fora de ordem** a partir de uma janela de 3 instruções da fila do despacho
- **3 caminhos de execução**: 2 gerais (ULA e endereços) e 1 de desvios
- **ROB de 32 entradas**, com consulta de operandos e bypass
- **Load Buffer e Store Buffer** de 16 entradas, com forwarding de Store para Load
- **Recuperação de desvio errado** (flush) assim que o desvio é resolvido

O diagrama de blocos está em [`docs/diagrama_processador.pdf`](docs/diagrama_processador.pdf).

## Módulos

| Arquivo | Módulo |
|---|---|
| `src/processador.v` | Topo: PC, seleção do próximo PC e ligação entre os módulos |
| `src/MEI.v` | Memória de instruções (256 instruções, 3 por leitura) |
| `src/btb.v` | Branch Target Buffer |
| `src/despacho.v` | Fila de 16 instruções, alocação e envio fora de ordem |
| `src/decodificacao.v` | Decodificador (instanciado dentro do despacho) |
| `src/banco_registradores.v` | Banco de 32 registradores (6 leituras, 3 escritas) |
| `src/caminho.v` | Caminho geral: ULA e cálculo de endereço |
| `src/caminho_desvio.v` | Caminho de desvios: resolve o desvio e detecta erro de previsão |
| `src/rob.v` | Reorder Buffer: operandos, commit em ordem e flush |
| `src/load_buffer.v` | Load Buffer: um Load por vez, em ordem |
| `src/store_buffer.v` | Store Buffer: escrita após o commit e forwarding |
| `src/MED.v` | Memória de dados (2 KB; byte, meia palavra e palavra) |

## Estrutura

```
src/    código sintetizável, um módulo por arquivo
tb/     testbenches (tb_<módulo>.v) e o programa do tb_processador
docs/   relatórios, diagrama e resultados de síntese
```

## Simulação

Requer o [Icarus Verilog](https://steveicarus.github.io/iverilog/).
Rode de dentro de `tb/` (o `tb_processador` lê o `programa_02` por caminho relativo):

```sh
cd tb
iverilog -g2012 -o tb_rob.out tb_rob.v ../src/*.v
vvp tb_rob.out
```

Cada testbench termina com `TODOS OS TESTES PASSARAM` ou com o número de erros.
Para gerar as formas de onda (`.vcd`), acrescente `+vcd`: `vvp tb_rob.out +vcd`.

| Testbench | O que testa |
|---|---|
| `tb_processador` | Processador completo com o `programa_02` (ordem entre Loads e Stores) |
| `tb_<módulo>` | Cada módulo isolado |

## Documentação

- [`docs/relatorio_tecnico.pdf`](docs/relatorio_tecnico.pdf): microarquitetura, verificação e desempenho
- [`docs/relatorio_sintese.pdf`](docs/relatorio_sintese.pdf): área, timing e potência no LibreLane (SKY130)
- [`docs/diagrama_processador.pdf`](docs/diagrama_processador.pdf): diagrama de blocos
- [`docs/sintese/`](docs/sintese/): imagens de layout e métricas (`metrics.json`) de cada módulo

## Equipe

| Integrante | Responsabilidade |
|---|---|
| João | Topo (`processador.v`) |
| Marcos | MEI e MED |
| Pedro | Decodificador |
| S0breira | Caminhos de execução |
| Mayra | Despacho |
| Ivan | BTB, ROB, Load Buffer, Store Buffer e recuperação de desvio |
