`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
interface pipe_if #(parameter WIDTH = 32)(input logic clk);

    logic rst_n;

    // input side
    logic in_valid;
    logic in_ready;
    logic [WIDTH-1:0] in_data;

    // output side
    logic out_valid;
    logic out_ready;
    logic [WIDTH-1:0] out_data;

endinterface

class transaction;
    rand bit [31:0] data;

    function void display(string tag);
        $display("[%0t] %s data = %0h", $time, tag, data);
    endfunction
endclass

class driver;

    virtual pipe_if vif;
    mailbox #(transaction) gen2drv;

    function new(virtual pipe_if vif,
                 mailbox #(transaction) gen2drv);
        this.vif = vif;
        this.gen2drv = gen2drv;
    endfunction

    task run();
        transaction tr;

        forever begin
            gen2drv.get(tr);

            @(posedge vif.clk);

            // drive input
            vif.in_valid <= 1;
            vif.in_data  <= tr.data;

            // random backpressure
            vif.out_ready <= $urandom_range(0,1);

            // wait until handshake completes
            do @(posedge vif.clk);
            while (!vif.in_ready);

            vif.in_valid <= 0;
        end
    endtask
endclass

class monitor;

    virtual pipe_if vif;
    mailbox #(transaction) mon2scb;

    function new(virtual pipe_if vif,
                 mailbox #(transaction) mon2scb);
        this.vif = vif;
        this.mon2scb = mon2scb;
    endfunction

    task run();
        transaction tr;

        forever begin
            @(posedge vif.clk);

            if (vif.out_valid && vif.out_ready) begin
                tr = new();
                tr.data = vif.out_data;
                mon2scb.put(tr);
            end
        end
    endtask
endclass

class scoreboard;

    mailbox #(transaction) gen2scb;
    mailbox #(transaction) mon2scb;

    bit [31:0] reference_q[$];

    function new(mailbox #(transaction) g2s,
                 mailbox #(transaction) m2s);
        gen2scb = g2s;
        mon2scb = m2s;
    endfunction

    task run();
        transaction tx_in, tx_out;

        fork
            // Reference model
            forever begin
                gen2scb.get(tx_in);
                reference_q.push_back(tx_in.data);
            end

            // Checking
            forever begin
                mon2scb.get(tx_out);

                if (reference_q.size() == 0) begin
                    $error("Unexpected output!");
                end
                else begin
                    bit [31:0] exp = reference_q.pop_front();
                    if (exp !== tx_out.data)
                        $error("Mismatch! Expected=%0h Got=%0h",
                               exp, tx_out.data);
                    else
                        $display("PASS: %0h", tx_out.data);
                end
            end
        join
    endtask
endclass

class generator;

    mailbox #(transaction) gen2drv;
    mailbox #(transaction) gen2scb;

    function new(mailbox #(transaction) g2d,
                 mailbox #(transaction) g2s);
        gen2drv = g2d;
        gen2scb = g2s;
    endfunction

    task run(int count);
        transaction tr;

        repeat(count) begin
            tr = new();
            assert(tr.randomize());

            gen2drv.put(tr);
            gen2scb.put(tr);
        end
    endtask
endclass

class environment;

    generator  gen;
    driver     drv;
    monitor    mon;
    scoreboard scb;

    mailbox #(transaction) g2d = new();
    mailbox #(transaction) g2s = new();
    mailbox #(transaction) m2s = new();

    function new(virtual pipe_if vif);
        gen = new(g2d, g2s);
        drv = new(vif, g2d);
        mon = new(vif, m2s);
        scb = new(g2s, m2s);
    endfunction

    task run();
        fork
            gen.run(50);
            drv.run();
            mon.run();
            scb.run();
        join_none
    endtask
endclass

module tb;

    parameter WIDTH = 32;

    logic clk;
    always #5 clk = ~clk;

    pipe_if #(WIDTH) vif(clk);

    // DUT
    pipeline_reg #(WIDTH) dut (
        .clk        (clk),
        .rst_n      (vif.rst_n),
        .in_valid   (vif.in_valid),
        .in_ready   (vif.in_ready),
        .in_data    (vif.in_data),
        .out_valid  (vif.out_valid),
        .out_ready  (vif.out_ready),
        .out_data   (vif.out_data)
    );

    environment env;

    initial begin
        clk = 0;
        vif.rst_n = 0;
        vif.in_valid = 0;
        vif.out_ready = 0;

        repeat(5) @(posedge clk);
        vif.rst_n = 1;

        env = new(vif);
        env.run();

        #2000;
        $finish;
    end

endmodule

