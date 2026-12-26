onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_axis_gearbox/aclk
add wave -noupdate -expand -group {Clock & Reset} /tb_axis_gearbox/aresetn

# 64b (8B) -> 24b (3B) Down-Gearbox
add wave -noupdate -expand -group {8B -> 3B Gearbox} /tb_axis_gearbox/dn_s_tvalid
add wave -noupdate -expand -group {8B -> 3B Gearbox} /tb_axis_gearbox/dn_s_tready
add wave -noupdate -expand -group {8B -> 3B Gearbox} -radix hexadecimal /tb_axis_gearbox/dn_s_tdata
add wave -noupdate -expand -group {8B -> 3B Gearbox} /tb_axis_gearbox/dn_s_tlast
add wave -noupdate -expand -group {8B -> 3B Gearbox} -radix unsigned /tb_axis_gearbox/u_dn_8to3/g_gearbox/cnt
add wave -noupdate -expand -group {8B -> 3B Gearbox} /tb_axis_gearbox/dn_m_tvalid
add wave -noupdate -expand -group {8B -> 3B Gearbox} /tb_axis_gearbox/dn_m_tready
add wave -noupdate -expand -group {8B -> 3B Gearbox} -radix hexadecimal /tb_axis_gearbox/dn_m_tdata
add wave -noupdate -expand -group {8B -> 3B Gearbox} -radix binary /tb_axis_gearbox/dn_m_tkeep
add wave -noupdate -expand -group {8B -> 3B Gearbox} /tb_axis_gearbox/dn_m_tlast

# 24b (3B) -> 64b (8B) Up-Gearbox
add wave -noupdate -expand -group {3B -> 8B Gearbox} /tb_axis_gearbox/up_s_tvalid
add wave -noupdate -expand -group {3B -> 8B Gearbox} /tb_axis_gearbox/up_s_tready
add wave -noupdate -expand -group {3B -> 8B Gearbox} -radix hexadecimal /tb_axis_gearbox/up_s_tdata
add wave -noupdate -expand -group {3B -> 8B Gearbox} /tb_axis_gearbox/up_s_tlast
add wave -noupdate -expand -group {3B -> 8B Gearbox} -radix unsigned /tb_axis_gearbox/u_up_3to8/g_gearbox/cnt
add wave -noupdate -expand -group {3B -> 8B Gearbox} /tb_axis_gearbox/up_m_tvalid
add wave -noupdate -expand -group {3B -> 8B Gearbox} /tb_axis_gearbox/up_m_tready
add wave -noupdate -expand -group {3B -> 8B Gearbox} -radix hexadecimal /tb_axis_gearbox/up_m_tdata
add wave -noupdate -expand -group {3B -> 8B Gearbox} -radix binary /tb_axis_gearbox/up_m_tkeep
add wave -noupdate -expand -group {3B -> 8B Gearbox} /tb_axis_gearbox/up_m_tlast

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
