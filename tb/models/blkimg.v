`timescale 1ns / 1ps
// blkimg.v - testbench block device for disk.v: a sim990 disk image file.
//
// open(name) reads the 16-byte sim990 header (cylinders, heads,
// overhead << 8 | sectors per track, sector length; 4 bytes each, MSB
// first) and drives g_*. Block n is the sector at byte 16 + n x (sector length +
// overhead) of the file (sector length 288, or 512 for a block volume,
// decision 80, which moves all 256 words), the order of sim990's dskseek, so the image needs no
// conversion; on the card each sector has a 512-byte block of its own
// (decision 52). Writes go to the file, so give the model a copy.
//
// Timing: LAT clocks after b_req before the first word (an SD card takes
// longer; the controller must not care), then words at most one per clock.
// b_done is held from the end of the block until b_req drops.

module blkimg #(
    parameter integer LAT = 40
) (
    input  wire        clk,
    output reg         g_ok,
    output reg  [10:0] g_cyls,
    output reg  [4:0]  g_heads,
    output reg  [7:0]  g_spt,
    output reg  [9:0]  g_ovh,
    output reg         g_blk,
    input  wire        b_req,
    input  wire        b_we,
    input  wire [31:0] b_lba,
    output reg         b_rvalid,
    output reg  [15:0] b_rdata,
    input  wire        b_rready,
    input  wire        b_wvalid,
    input  wire [15:0] b_wdata,
    output reg         b_wready,
    output reg         b_done,
    output reg         b_err
);

    integer fd, wait_n, wn, r, nblk, reads, writes, slen, nw;
    reg [7:0] hdr [0:15];
    reg       busy;
    reg [15:0] sbuf [0:255];

    initial begin
        fd = 0; g_ok = 0; g_blk = 0; slen = 288; nw = 144; g_cyls = 0; g_heads = 0; g_spt = 0; g_ovh = 0;
        b_rvalid = 0; b_rdata = 0; b_wready = 0; b_done = 0; b_err = 0;
        busy = 0; nblk = 0; reads = 0; writes = 0;
    end

    task open;
        input [1023:0] name;
        integer i;
        begin
            fd = $fopen(name, "r+b");
            if (fd == 0) begin
                $display("blkimg: cannot open %0s", name);
            end else begin
                for (i = 0; i < 16; i = i + 1) hdr[i] = $fgetc(fd);
                g_cyls  = {hdr[2], hdr[3]};
                g_heads = hdr[7];
                g_spt   = hdr[11];
                g_ovh   = {hdr[9][1:0], hdr[10]};
                slen    = {hdr[14], hdr[15]};
                nblk    = g_cyls * g_heads * g_spt;
                g_blk   = (slen == 512);
                nw      = slen / 2;
                if (slen != 288 && slen != 512) begin
                    $display("blkimg: %0s: sector length %0d, need 288 or 512", name, slen);
                    $fclose(fd); fd = 0;
                end else begin
                    g_ok = 1;
                    $display("blkimg: %0s: %0d cylinders, %0d heads, %0d sectors/track, overhead %0d",
                             name, g_cyls, g_heads, g_spt, g_ovh);
                end
            end
        end
    endtask

    function integer offs;
        input [31:0] lba;
        offs = 16 + lba * (slen + g_ovh);
    endfunction

    always @(posedge clk) begin
        if (!b_req) begin
            busy     <= 0;
            b_done   <= 0;
            b_err    <= 0;
            b_rvalid <= 0;
            b_wready <= 0;
        end else if (!busy && !b_done) begin
            busy   <= 1;
            wait_n = LAT;
            wn     = 0;
            if (!g_ok || b_lba >= nblk) begin
                busy   <= 0;
                b_done <= 1;
                b_err  <= 1;
            end else if (!b_we) begin
                r = $fseek(fd, offs(b_lba), 0);
                for (wn = 0; wn < nw; wn = wn + 1) begin
                    sbuf[wn][15:8] = $fgetc(fd);
                    sbuf[wn][7:0]  = $fgetc(fd);
                end
                wn = 0;
                reads = reads + 1;
            end
        end else if (busy) begin
            if (wait_n > 0)
                wait_n = wait_n - 1;
            else if (!b_we) begin
                if (b_rvalid && b_rready) begin
                    wn = wn + 1;
                    b_rvalid <= 0;
                    if (wn == nw) begin
                        busy   <= 0;
                        b_done <= 1;
                    end
                end else if (!b_rvalid) begin
                    b_rvalid <= 1;
                    b_rdata  <= sbuf[wn];
                end
            end else begin
                b_wready <= 1;
                if (b_wvalid && b_wready) begin
                    sbuf[wn] = b_wdata;
                    wn = wn + 1;
                    if (wn == nw) begin
                        b_wready <= 0;
                        r = $fseek(fd, offs(b_lba), 0);
                        for (wn = 0; wn < nw; wn = wn + 1)
                            $fwrite(fd, "%c%c", sbuf[wn][15:8], sbuf[wn][7:0]);
                        $fflush(fd);
                        writes = writes + 1;
                        busy   <= 0;
                        b_done <= 1;
                    end
                end
            end
        end
    end

endmodule
