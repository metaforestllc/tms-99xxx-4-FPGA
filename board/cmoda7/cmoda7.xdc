## cmoda7.xdc - pins and timing for board/cmoda7/cmoda7_top.v (Cmod A7-35T).
## Pin locations from Digilent's Cmod-A7-Master.xdc (rev. B), checked
## 2026-12-14 (github.com/Digilent/digilent-xdc).

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]

## 12 MHz clock
set_property -dict { PACKAGE_PIN L17 IOSTANDARD LVCMOS33 } [get_ports sysclk]
create_clock -name sysclk -period 83.333 -waveform {0 41.666} [get_ports sysclk]

## Buttons (active high), LEDs, RGB LED (active low)
set_property -dict { PACKAGE_PIN A18 IOSTANDARD LVCMOS33 } [get_ports {btn[0]}]
set_property -dict { PACKAGE_PIN B18 IOSTANDARD LVCMOS33 } [get_ports {btn[1]}]
set_property -dict { PACKAGE_PIN A17 IOSTANDARD LVCMOS33 } [get_ports {led[0]}]
set_property -dict { PACKAGE_PIN C16 IOSTANDARD LVCMOS33 } [get_ports {led[1]}]
set_property -dict { PACKAGE_PIN B17 IOSTANDARD LVCMOS33 } [get_ports led0_b]
set_property -dict { PACKAGE_PIN B16 IOSTANDARD LVCMOS33 } [get_ports led0_g]
set_property -dict { PACKAGE_PIN C17 IOSTANDARD LVCMOS33 } [get_ports led0_r]

## USB-UART (names from the host's side, as Digilent's file)
set_property -dict { PACKAGE_PIN J18 IOSTANDARD LVCMOS33 } [get_ports uart_rxd_out]
set_property -dict { PACKAGE_PIN J17 IOSTANDARD LVCMOS33 } [get_ports uart_txd_in]

## Pmod JA: SD card, PmodMicroSD pinout (JA1 CS, JA2 MOSI, JA3 MISO, JA4 SCLK)
set_property -dict { PACKAGE_PIN G17 IOSTANDARD LVCMOS33 } [get_ports sd_cs_n]
set_property -dict { PACKAGE_PIN G19 IOSTANDARD LVCMOS33 } [get_ports sd_mosi]
set_property -dict { PACKAGE_PIN N18 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports sd_miso]
set_property -dict { PACKAGE_PIN L18 IOSTANDARD LVCMOS33 } [get_ports sd_sclk]

## SRAM, 512K x 8
set_property -dict { PACKAGE_PIN M18 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[0]}]
set_property -dict { PACKAGE_PIN M19 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[1]}]
set_property -dict { PACKAGE_PIN K17 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[2]}]
set_property -dict { PACKAGE_PIN N17 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[3]}]
set_property -dict { PACKAGE_PIN P17 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[4]}]
set_property -dict { PACKAGE_PIN P18 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[5]}]
set_property -dict { PACKAGE_PIN R18 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[6]}]
set_property -dict { PACKAGE_PIN W19 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[7]}]
set_property -dict { PACKAGE_PIN U19 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[8]}]
set_property -dict { PACKAGE_PIN V19 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[9]}]
set_property -dict { PACKAGE_PIN W18 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[10]}]
set_property -dict { PACKAGE_PIN T17 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[11]}]
set_property -dict { PACKAGE_PIN T18 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[12]}]
set_property -dict { PACKAGE_PIN U17 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[13]}]
set_property -dict { PACKAGE_PIN U18 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[14]}]
set_property -dict { PACKAGE_PIN V16 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[15]}]
set_property -dict { PACKAGE_PIN W16 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[16]}]
set_property -dict { PACKAGE_PIN W17 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[17]}]
set_property -dict { PACKAGE_PIN V15 IOSTANDARD LVCMOS33 } [get_ports {MemAdr[18]}]
set_property -dict { PACKAGE_PIN W15 IOSTANDARD LVCMOS33 } [get_ports {MemDB[0]}]
set_property -dict { PACKAGE_PIN W13 IOSTANDARD LVCMOS33 } [get_ports {MemDB[1]}]
set_property -dict { PACKAGE_PIN W14 IOSTANDARD LVCMOS33 } [get_ports {MemDB[2]}]
set_property -dict { PACKAGE_PIN U15 IOSTANDARD LVCMOS33 } [get_ports {MemDB[3]}]
set_property -dict { PACKAGE_PIN U16 IOSTANDARD LVCMOS33 } [get_ports {MemDB[4]}]
set_property -dict { PACKAGE_PIN V13 IOSTANDARD LVCMOS33 } [get_ports {MemDB[5]}]
set_property -dict { PACKAGE_PIN V14 IOSTANDARD LVCMOS33 } [get_ports {MemDB[6]}]
set_property -dict { PACKAGE_PIN U14 IOSTANDARD LVCMOS33 } [get_ports {MemDB[7]}]
set_property -dict { PACKAGE_PIN P19 IOSTANDARD LVCMOS33 } [get_ports RamOEn]
set_property -dict { PACKAGE_PIN R19 IOSTANDARD LVCMOS33 } [get_ports RamWEn]
set_property -dict { PACKAGE_PIN N19 IOSTANDARD LVCMOS33 } [get_ports RamCEn]

## SRAM registers in the I/O blocks, so pad timing is fixed and the same in
## every build. sram16 registers every SRAM output; the SRAM cycle is
## SRAM_WAIT clocks long by design, so the pins are not timed as one-clock
## paths: the build checks report_datasheet's pad delays against SRAM_WAIT
## instead (board/cmoda7/README.md).
set_property IOB TRUE [get_ports {MemAdr[*] RamCEn RamOEn RamWEn}]

## All pins are asynchronous to the core clock or multicycle by design:
## SRAM (above), UART (synchronised, many clocks per bit), SD (SPI clock is
## a register, data many clocks per bit), buttons (synchronised), LEDs.
set_false_path -from [get_ports {btn[*] uart_txd_in MemDB[*] sd_miso}]
set_false_path -to   [get_ports {led[*] led0_r led0_g led0_b uart_rxd_out MemAdr[*] MemDB[*] RamCEn RamOEn RamWEn sd_cs_n sd_mosi sd_sclk}]
