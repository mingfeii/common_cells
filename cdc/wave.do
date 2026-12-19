onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_cdc/arst_n
add wave -noupdate -expand -group {Clock & Reset} /tb_cdc/wrst_n
add wave -noupdate -expand -group {Clock & Reset} /tb_cdc/rrst_n
add wave -noupdate -expand -group {Clock & Reset} /tb_cdc/wclk
add wave -noupdate -expand -group {Clock & Reset} /tb_cdc/rclk
add wave -noupdate -expand -group {Clock & Reset} -radix unsigned /tb_cdc/epoch
add wave -noupdate -expand -group {Clock & Reset} -radix unsigned /tb_cdc/phase
add wave -noupdate -expand -group {Clock & Reset} -radix binary /tb_cdc/drained

# MCP Mailbox (a)
add wave -noupdate -expand -group {MCP Mailbox (a)} /tb_cdc/a/wvalid
add wave -noupdate -expand -group {MCP Mailbox (a)} /tb_cdc/a/wready
add wave -noupdate -expand -group {MCP Mailbox (a)} -radix hexadecimal /tb_cdc/a/wdata
add wave -noupdate -expand -group {MCP Mailbox (a)} /tb_cdc/a/rvalid
add wave -noupdate -expand -group {MCP Mailbox (a)} /tb_cdc/a/rready
add wave -noupdate -expand -group {MCP Mailbox (a)} -radix hexadecimal /tb_cdc/a/rdata

# 1-Deep FIFO (b)
add wave -noupdate -expand -group {1-Deep FIFO (b)} /tb_cdc/b/wvalid
add wave -noupdate -expand -group {1-Deep FIFO (b)} /tb_cdc/b/wready
add wave -noupdate -expand -group {1-Deep FIFO (b)} -radix hexadecimal /tb_cdc/b/wdata
add wave -noupdate -expand -group {1-Deep FIFO (b)} /tb_cdc/b/rvalid
add wave -noupdate -expand -group {1-Deep FIFO (b)} /tb_cdc/b/rready
add wave -noupdate -expand -group {1-Deep FIFO (b)} -radix hexadecimal /tb_cdc/b/rdata

# Async FIFO (c)
add wave -noupdate -expand -group {Async FIFO (c)} /tb_cdc/c/wvalid
add wave -noupdate -expand -group {Async FIFO (c)} /tb_cdc/c/wready
add wave -noupdate -expand -group {Async FIFO (c)} -radix hexadecimal /tb_cdc/c/wdata
add wave -noupdate -expand -group {Async FIFO (c)} /tb_cdc/c/rvalid
add wave -noupdate -expand -group {Async FIFO (c)} /tb_cdc/c/rready
add wave -noupdate -expand -group {Async FIFO (c)} -radix hexadecimal /tb_cdc/c/rdata

# Reg Slice (d)
add wave -noupdate -expand -group {Reg Slice (d)} /tb_cdc/d/wvalid
add wave -noupdate -expand -group {Reg Slice (d)} /tb_cdc/d/wready
add wave -noupdate -expand -group {Reg Slice (d)} -radix hexadecimal /tb_cdc/d/wdata
add wave -noupdate -expand -group {Reg Slice (d)} /tb_cdc/d/rvalid
add wave -noupdate -expand -group {Reg Slice (d)} /tb_cdc/d/rready
add wave -noupdate -expand -group {Reg Slice (d)} -radix hexadecimal /tb_cdc/d/rdata

# Pulse Handshake
add wave -noupdate -expand -group {Pulse Handshake} /tb_cdc/event_valid
add wave -noupdate -expand -group {Pulse Handshake} /tb_cdc/event_ready
add wave -noupdate -expand -group {Pulse Handshake} /tb_cdc/event_pulse
add wave -noupdate -expand -group {Pulse Handshake} -radix unsigned /tb_cdc/events_sent
add wave -noupdate -expand -group {Pulse Handshake} -radix unsigned /tb_cdc/events_received

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
