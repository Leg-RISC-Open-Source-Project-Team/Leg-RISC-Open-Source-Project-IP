// SPDX-License-Identifier: Apache-2.0
// One synchronous lookup or fill per edge. Four independent 1RW ways.
// Fill way selection, coherence and miss tracking belong to the controller.
module leg_set4 #(parameter int SET_BITS=9, TAG_BITS=19, DATA_BITS=128) (
    input logic clk, rst_n, invalidate, lookup, fill,
    input logic [SET_BITS-1:0] index,
    input logic [TAG_BITS-1:0] tag,
    input logic [1:0] way,
    input logic [DATA_BITS-1:0] wdata,
    output logic valid, hit,
    output logic [DATA_BITS-1:0] rdata
);
    localparam int TB = 8*((TAG_BITS+7)/8);
    logic [3:0] active, match_way;
    logic [TAG_BITS-1:0] key;
    logic [DATA_BITS-1:0] data[0:3];
    logic [TB-1:0] tags[0:3];
    always_ff @(posedge clk) begin
        valid <= rst_n && lookup && !fill && !invalidate;
        key <= tag;
    end
    for(genvar w=0;w<4;w++) begin : bank
        logic [(1<<SET_BITS)-1:0] occupied;
        wire wr = fill && way==2'(w);
        wire en = wr || (lookup && !fill);
        always_ff @(posedge clk) begin
            if(!rst_n || invalidate) occupied <= '0;
            else if(wr) occupied[index] <= 1;
            active[w] <= occupied[index];
        end
        leg_sram_1rw #(.AW(SET_BITS),.DW(TB)) tag_ram (
            .clk,.en,.we(wr),.addr(index),.be('1),.wdata(TB'(tag)),.rdata(tags[w]));
        leg_sram_1rw #(.AW(SET_BITS),.DW(DATA_BITS)) data_ram (
            .clk,.en,.we(wr),.addr(index),.be('1),.wdata,.rdata(data[w]));
        assign match_way[w] = valid && active[w] && tags[w][TAG_BITS-1:0]==key;
    end
    assign hit = |match_way;
    always_comb begin
        rdata='0;
        for(int w=0;w<4;w++) if(match_way[w]) rdata=data[w];
    end
endmodule
