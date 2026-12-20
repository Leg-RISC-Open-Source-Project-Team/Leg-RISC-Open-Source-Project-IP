// SPDX-License-Identifier: Apache-2.0
module leg_icg(input logic clk_in,en,test_en, output logic clk_out);
    // Simulation contract only. Replace with the target library ICG.
    logic pass;
    always_ff @(negedge clk_in) pass <= en || test_en;
    assign clk_out = clk_in && pass;
endmodule
