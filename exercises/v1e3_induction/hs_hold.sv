// Exercise 3 (doc/verification/01-formal.md): make this property pass k-induction.
// A valid/ready source that keeps a second copy of its state. The property is true, but it is not
// inductive on its own: the checker can start the induction step in a state the design never reaches.
module hs_hold (input clk, input ready, input req, input [7:0] din);
	reg       v1 = 0, nv2 = 1;          // two copies of "a beat is on offer" (the second one inverted)
	reg [7:0] d1 = 0, nd2 = 8'hff;      // and of its data (inverted)
	wire      valid = v1;
	wire [7:0] data = d1;
	always @(posedge clk)
		if (!(!nv2 && !ready)) begin        // not waiting for ready: take the next beat
			v1 <= req; nv2 <= !req; d1 <= din; nd2 <= ~din;
		end

	reg p_valid = 0, p_ready = 0; reg [7:0] p_data = 0;
	always @(posedge clk) begin p_valid <= valid; p_ready <= ready; p_data <= data; end

	// The property: VALID stays up, with the same data, until READY
	always @(posedge clk)
		if (p_valid && !p_ready) assert (valid && data == p_data);

	// TODO: add the lemmas that make the property inductive. First run `python -m pytest exercises/v1e3_induction -q`,
	// read the induction counterexample (sby prints its path), and ask which state it starts in that the design
	// cannot reach. State that fact as an assert.
endmodule
