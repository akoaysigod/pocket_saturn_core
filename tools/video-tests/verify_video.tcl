# SPDX-License-Identifier: GPL-3.0-or-later
# Run on a disposable copy of the routed ap_core project. Do not add exceptions.
package require ::quartus::project
package require ::quartus::sta
project_open ap_core
create_timing_netlist
read_sdc
update_timing_netlist
set tests {
    {bridge0 {*|iset|s0[25]} {*|iset|s1[25]}}
    {bridge1 {*|iset|s0[26]} {*|iset|s1[26]}}
    {bridge2 {*|iset|s0[27]} {*|iset|s1[27]}}
    {bridge3 {*|iset|s0[28]} {*|iset|s1[28]}}
    {bridge4 {*|iset|s0[29]} {*|iset|s1[29]}}
    {field0 {*|iset|blend_low[0]} {*|ivid|blend_field[0]}}
    {field1 {*|iset|blend_low[1]} {*|ivid|blend_field[1]}}
    {pixel {*|ivid|prev_dot[*]} {*|ivid|early_rgb[*]}}
    {precise {*|iset|transparency[0]} {*|VDP1|DRAW_PRECISE}}
    {mesh {*|iset|transparency[1]} {*|VDP1|DRAW_MESH}}
    {spritemode {*|VDP2|DIRECT_RGB} {*|VDP1|DRAW_PRECISE}}
    {blend {*|VDP1|DRAW_PRECISE} {*|VDP1|FB_D[*]}}
    {meshcolor {*|VDP1|DRAW_MESH} {*|VDP1|FB_D[*]}}
    {validcolor {*|VDP1|RGB_FETCHED} {*|VDP1|FB_D[*]}}
    {validwrite {*|VDP1|RGB_FETCHED} {*|VDP1|FB_WE[*]}}
    {fetch {*|iset|transparency[1]} {*|VDP1|FB_READ_PEND}}
    {fieldsoft {*|iset|soft_mesh} {*|ivid|soft_field}}
    {format {*|VDP1|VOUT_HIGH} {*|VDP2|ORIGIN_MODE}}
    {mode {*|VDP2|ORIGIN_MODE} {*|VDP2|ORIGIN_SORT[1]}}
    {origin {*|VDP2|ORIGIN_SORT[*]} {*|VDP2|ORIGIN_FST[*]}}
    {calc {*|VDP2|ORIGIN_FST[*]} {*|VDP2|ORIGIN_CALC[*]}}
    {originout {*|VDP2|ORIGIN_CALC[*]} {*|VDP2|DOT_ORIGIN[*]}}
    {originin {*|VDP2|DOT_ORIGIN[*]} {*|ivid|s_origin[*]}}
    {fieldorigin {*|ivid|s_origin[0]} {*|ivid|prev_sprite}}
    {fieldrgb {*|ivid|s_origin[*]} {*|ivid|region_hit}}
    {abab {*|ivid|prev_aba} {*|ivid|region_hit}}
    {average {*|ivid|prev_dot[*]} {*|ivid|region_color[*]}}
    {window {*|ivid|region_hit} {*|ivid|widen|*}}
    {endpoint {*|ivid|region_sprite} {*|ivid|widen|*}}
    {meanout {*|ivid|region_color[*]} {*|ivid|widen|*}}
    {bypass {*|ivid|early_rgb[*]} {*|ivid|widen|*}}
    {enable {*|ivid|early_de} {*|ivid|widen|*}}
    {windowpipe {*|ivid|widen|*} {*|ivid|widen|*}}
    {ramctl0 {*|iset|transparency[0]} {*|ifb|ahead_enable}}
    {ramctl1 {*|iset|transparency[1]} {*|ifb|ahead_enable}}
    {fetchflush {*|ifb|ahead_enable} {*|ifb|ahead_valid[*]}}
    {fetchstride {*|ifb|ahead_prev[*]} {*|ifb|ahead_history[*]}}
    {fetchdir {*|ifb|ahead_reverse} {*|ifb|ahead_new[*]}}
    {fetchstart {*|ifb|ahead_new[*]} {*|ifb|ahead_base[*]}}
    {fetchgroup {*|ifb|ahead_line[*]} {*|ifb|rd_pend}}
    {fetchlane {*|ifb|ahead_base[*]} {*|ifb|rd_pend}}
    {fetchhit {*|ifb|ahead_valid[*]} {*|ifb|FBD_Q[*]}}
    {fetchbeat {*|ifb|ahead_read[*]} {*|ifb|FBD_Q[*]}}
    {fetchtarget {*|ifb|ahead_target[*]} {*|ifb|FBD_Q[*]}}
    {fetchdata {*|ifb|*ahead_words*|*|dataout_reg[*]} {*|ifb|FBD_Q[*]}}
    {fetchqueue {*|ifb|ahead_valid[*]} {*|ifb|*|rv}}
    {fetchsize {*|ifb|ahead_history[*]} {*|ifb|*|rlen[*]}}
    {fetchaddr {*|ifb|ahead_new[*]} {*|ifb|*|raddr[*]}}
}
set corners 0
foreach_in_collection condition [get_available_operating_conditions] {
    set_operating_conditions $condition
    update_timing_netlist
    set corner [string map {" " _} [get_operating_conditions_info -display_name $condition]]
    foreach test $tests {
        lassign $test label launch latch
        set a [get_registers $launch]
        set b [get_registers $latch]
        foreach check {setup hold} {
            set paths [get_timing_paths -$check -from $a -to $b -npaths 1]
            if {[get_collection_size $paths]!=1} {error "Missing $label $check path"}
            foreach_in_collection path $paths {
                set slack [get_path_info -slack $path]
                set f [get_clock_info -name [get_path_info -from_clock $path]]
                set t [get_clock_info -name [get_path_info -to_clock $path]]
                puts "VIDEO_PATH $corner $check $label $slack $f -> $t"
                if {$slack<0} {error "Failed $label $check path"}
                if {([string match field* $label] || [string match ramctl* $label]) != ($f ne $t)} {error "Unexpected domain $f -> $t"}
            }
        }
    }
    incr corners
}
if {$corners!=4} {error "Unexpected number of timing corners"}
puts "VIDEO_ALL_CORNERS $corners"
delete_timing_netlist
project_close -dont_export_assignments
