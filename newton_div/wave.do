onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_newton_div/clk
add wave -noupdate -expand -group {Clock & Reset} /tb_newton_div/rst_n

# Unsigned Divider Stream
add wave -noupdate -expand -group {Unsigned Div (II=1)} /tb_newton_div/u_s_valid
add wave -noupdate -expand -group {Unsigned Div (II=1)} /tb_newton_div/u_s_ready
add wave -noupdate -expand -group {Unsigned Div (II=1)} -radix unsigned /tb_newton_div/u_s_dividend
add wave -noupdate -expand -group {Unsigned Div (II=1)} -radix unsigned /tb_newton_div/u_s_divisor
add wave -noupdate -expand -group {Unsigned Div (II=1)} -radix binary /tb_newton_div/u_div_unsigned/valid_pipe
add wave -noupdate -expand -group {Unsigned Div (II=1)} /tb_newton_div/u_m_valid
add wave -noupdate -expand -group {Unsigned Div (II=1)} /tb_newton_div/u_m_ready
add wave -noupdate -expand -group {Unsigned Div (II=1)} -radix unsigned /tb_newton_div/u_m_quot
add wave -noupdate -expand -group {Unsigned Div (II=1)} -radix unsigned /tb_newton_div/u_m_rem
add wave -noupdate -expand -group {Unsigned Div (II=1)} /tb_newton_div/u_m_div_zero
add wave -noupdate -expand -group {Unsigned Div (II=1)} -radix hexadecimal /tb_newton_div/u_m_user

# Signed Divider Stream
add wave -noupdate -expand -group {Signed Div} /tb_newton_div/s_s_valid
add wave -noupdate -expand -group {Signed Div} -radix decimal /tb_newton_div/s_s_dividend
add wave -noupdate -expand -group {Signed Div} -radix decimal /tb_newton_div/s_s_divisor
add wave -noupdate -expand -group {Signed Div} /tb_newton_div/s_m_valid
add wave -noupdate -expand -group {Signed Div} -radix decimal /tb_newton_div/s_m_quot
add wave -noupdate -expand -group {Signed Div} -radix decimal /tb_newton_div/s_m_rem
add wave -noupdate -expand -group {Signed Div} /tb_newton_div/s_m_div_zero

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
