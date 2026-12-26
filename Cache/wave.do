onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_cache/clk
add wave -noupdate -expand -group {Clock & Reset} /tb_cache/rst_n

# Shared CPU Interface
add wave -noupdate -expand -group {CPU Request} /tb_cache/cpu_req_valid
add wave -noupdate -expand -group {CPU Request} /tb_cache/cpu_req_we
add wave -noupdate -expand -group {CPU Request} -radix hexadecimal /tb_cache/cpu_req_addr
add wave -noupdate -expand -group {CPU Request} -radix hexadecimal /tb_cache/cpu_req_wdata
add wave -noupdate -expand -group {CPU Request} -radix binary /tb_cache/cpu_req_wstrb

# Direct-Mapped Cache (1-Way)
add wave -noupdate -expand -group {DM Cache (1-Way)} -radix unsigned /tb_cache/u_dm/state
add wave -noupdate -expand -group {DM Cache (1-Way)} /tb_cache/dm_req_ready
add wave -noupdate -expand -group {DM Cache (1-Way)} /tb_cache/dm_rsp_valid
add wave -noupdate -expand -group {DM Cache (1-Way)} -radix hexadecimal /tb_cache/dm_rsp_rdata
add wave -noupdate -expand -group {DM Cache (1-Way)} /tb_cache/dm_mem_req_valid
add wave -noupdate -expand -group {DM Cache (1-Way)} /tb_cache/dm_mem_req_we
add wave -noupdate -expand -group {DM Cache (1-Way)} -radix hexadecimal /tb_cache/dm_mem_req_addr
add wave -noupdate -expand -group {DM Cache (1-Way)} -radix unsigned /tb_cache/dm_hits
add wave -noupdate -expand -group {DM Cache (1-Way)} -radix unsigned /tb_cache/dm_misses
add wave -noupdate -expand -group {DM Cache (1-Way)} -radix unsigned /tb_cache/dm_wbs

# 2-Way Set-Associative Cache (LRU)
add wave -noupdate -expand -group {2-Way Cache (LRU)} -radix unsigned /tb_cache/u_sa/state
add wave -noupdate -expand -group {2-Way Cache (LRU)} /tb_cache/sa_req_ready
add wave -noupdate -expand -group {2-Way Cache (LRU)} /tb_cache/sa_rsp_valid
add wave -noupdate -expand -group {2-Way Cache (LRU)} -radix hexadecimal /tb_cache/sa_rsp_rdata
add wave -noupdate -expand -group {2-Way Cache (LRU)} /tb_cache/sa_mem_req_valid
add wave -noupdate -expand -group {2-Way Cache (LRU)} /tb_cache/sa_mem_req_we
add wave -noupdate -expand -group {2-Way Cache (LRU)} -radix hexadecimal /tb_cache/sa_mem_req_addr
add wave -noupdate -expand -group {2-Way Cache (LRU)} -radix unsigned /tb_cache/sa_hits
add wave -noupdate -expand -group {2-Way Cache (LRU)} -radix unsigned /tb_cache/sa_misses
add wave -noupdate -expand -group {2-Way Cache (LRU)} -radix unsigned /tb_cache/sa_wbs

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
