A debug build (-g) records a function's declaration line and marks the entry
with initialized parameter and local homes, plus executable statement lines.
Compiler-generated entry and prelude adapters get no statement lines.

  $ cat > counter.lo <<'LO'
  > class Counter(int n;) [
  >   Counter(int start) {
  >     n = start;
  >   }
  > ] {
  >   int next() {
  >     n = (n + 1);
  >     return n;
  >   }
  > }
  > 
  > class Main() {
  >   int main() {
  >     Counter c;
  >     c = new Counter(41);
  >     return c.next();
  >   }
  > }
  > LO
  $ liveoakc native-asm -g counter.lo | grep -E '^(\.file|\.loc|lo\.(user|ctor|start)[^ ]*:)' | sed "s|$PWD|\$PWD|"
  .file 0 "$PWD" "counter.lo"
  lo.user.Input.read_int:
  lo.user.Input.read_bool:
  lo.user.Input.read_string:
  lo.user.Input.eof:
  lo.user.Output.print_int:
  lo.user.Output.print_bool:
  lo.user.Output.print_string:
  lo.user.Output.println:
  lo.start:
  lo.user.Counter.next:
  .loc 0 6 0 is_stmt 0
  .loc 0 7 0 is_stmt 1 prologue_end
  .loc 0 8 0 is_stmt 1
  lo.ctor.Counter.1:
  .loc 0 2 0 is_stmt 0
  .loc 0 3 0 is_stmt 1 prologue_end
  lo.user.Main.main:
  .loc 0 13 0 is_stmt 0
  .loc 0 15 0 is_stmt 1 prologue_end
  .loc 0 16 0 is_stmt 1
  lo.ctor.Main.0:
  .loc 0 12 0 is_stmt 0
  .loc 0 12 0 is_stmt 1 prologue_end

Without -g the assembly carries no line information.

  $ liveoakc native-asm counter.lo | grep -cE '^\.(file|loc)'
  0
  [1]


Without -g there are no unwind rules or debug sections either.

  $ liveoakc native-asm counter.lo | grep -cE '^\.cfi_startproc|^\.pushsection \.debug_'
  0
  [1]

The debug unit describes the classes as types (the directory name is inline, so
entry offsets vary and references are not shown), with each subclass's own fields
after an inheritance entry, the pre-bound in, out and err as references found
at fixed addresses, every source function as a subprogram whose parameters and
locals are found from the frame base, and the C entry as the one external
subprogram.

  $ liveoakc native-asm -g counter.lo > counter.s
  $ as --64 counter.s -o counter.o
  $ readelf --debug-dump=info counter.o | grep -E 'DW_(TAG|AT)' | grep -v DW_AT_comp_dir | sed -E 's/^ *<[0-9a-f]+>(<[0-9a-f]+>:)? *//; s/<0x[0-9a-f]+>/<ref>/'
  Abbrev Number: 1 (DW_TAG_compile_unit)
  DW_AT_producer    : liveoakc
  DW_AT_language    : 12	(ANSI C99)
  DW_AT_name        : counter.lo
  DW_AT_low_pc      : 0
  DW_AT_high_pc     : 0x2ba
  DW_AT_stmt_list   : 0
  Abbrev Number: 2 (DW_TAG_base_type)
  DW_AT_name        : int
  DW_AT_byte_size   : 4
  DW_AT_encoding    : 5	(signed)
  Abbrev Number: 2 (DW_TAG_base_type)
  DW_AT_name        : bool
  DW_AT_byte_size   : 1
  DW_AT_encoding    : 2	(boolean)
  Abbrev Number: 3 (DW_TAG_class_type)
  DW_AT_name        : String
  DW_AT_byte_size   : 16
  Abbrev Number: 4 (DW_TAG_pointer_type)
  DW_AT_byte_size   : 8
  DW_AT_type        : <ref>
  Abbrev Number: 3 (DW_TAG_class_type)
  DW_AT_name        : Input
  DW_AT_byte_size   : 16
  Abbrev Number: 4 (DW_TAG_pointer_type)
  DW_AT_byte_size   : 8
  DW_AT_type        : <ref>
  Abbrev Number: 3 (DW_TAG_class_type)
  DW_AT_name        : Output
  DW_AT_byte_size   : 16
  Abbrev Number: 4 (DW_TAG_pointer_type)
  DW_AT_byte_size   : 8
  DW_AT_type        : <ref>
  Abbrev Number: 5 (DW_TAG_class_type)
  DW_AT_name        : Counter
  DW_AT_byte_size   : 24
  Abbrev Number: 6 (DW_TAG_member)
  DW_AT_name        : n
  DW_AT_type        : <ref>
  DW_AT_data_member_location: 16
  Abbrev Number: 4 (DW_TAG_pointer_type)
  DW_AT_byte_size   : 8
  DW_AT_type        : <ref>
  Abbrev Number: 3 (DW_TAG_class_type)
  DW_AT_name        : Main
  DW_AT_byte_size   : 16
  Abbrev Number: 4 (DW_TAG_pointer_type)
  DW_AT_byte_size   : 8
  DW_AT_type        : <ref>
  Abbrev Number: 7 (DW_TAG_variable)
  DW_AT_name        : in
  DW_AT_type        : <ref>
  DW_AT_location    : 9 byte block: 3 c8 1 0 0 0 0 0 0 	(DW_OP_addr: 1c8)
  Abbrev Number: 7 (DW_TAG_variable)
  DW_AT_name        : out
  DW_AT_type        : <ref>
  DW_AT_location    : 9 byte block: 3 d0 1 0 0 0 0 0 0 	(DW_OP_addr: 1d0)
  Abbrev Number: 7 (DW_TAG_variable)
  DW_AT_name        : err
  DW_AT_type        : <ref>
  DW_AT_location    : 9 byte block: 3 d8 1 0 0 0 0 0 0 	(DW_OP_addr: 1d8)
  Abbrev Number: 8 (DW_TAG_subprogram)
  DW_AT_name        : next
  DW_AT_decl_file   : 0
  DW_AT_decl_line   : 6
  DW_AT_low_pc      : 0x163
  DW_AT_high_pc     : 0x41
  DW_AT_frame_base  : 1 byte block: 9c 	(DW_OP_call_frame_cfa)
  DW_AT_type        : <ref>
  DW_AT_external    : 0
  Abbrev Number: 9 (DW_TAG_formal_parameter)
  DW_AT_name        : this
  DW_AT_decl_line   : 6
  DW_AT_type        : <ref>
  DW_AT_location    : 2 byte block: 91 68 	(DW_OP_fbreg: -24)
  DW_AT_artificial  : 1
  Abbrev Number: 10 (DW_TAG_subprogram)
  DW_AT_name        : Counter
  DW_AT_decl_file   : 0
  DW_AT_decl_line   : 2
  DW_AT_low_pc      : 0x1a4
  DW_AT_high_pc     : 0x1d
  DW_AT_frame_base  : 1 byte block: 9c 	(DW_OP_call_frame_cfa)
  DW_AT_external    : 0
  Abbrev Number: 9 (DW_TAG_formal_parameter)
  DW_AT_name        : this
  DW_AT_decl_line   : 2
  DW_AT_type        : <ref>
  DW_AT_location    : 2 byte block: 91 68 	(DW_OP_fbreg: -24)
  DW_AT_artificial  : 1
  Abbrev Number: 11 (DW_TAG_formal_parameter)
  DW_AT_name        : start
  DW_AT_decl_line   : 2
  DW_AT_type        : <ref>
  DW_AT_location    : 2 byte block: 91 60 	(DW_OP_fbreg: -32)
  Abbrev Number: 8 (DW_TAG_subprogram)
  DW_AT_name        : main
  DW_AT_decl_file   : 0
  DW_AT_decl_line   : 13
  DW_AT_low_pc      : 0x1c1
  DW_AT_high_pc     : 0xeb
  DW_AT_frame_base  : 1 byte block: 9c 	(DW_OP_call_frame_cfa)
  DW_AT_type        : <ref>
  DW_AT_external    : 0
  Abbrev Number: 9 (DW_TAG_formal_parameter)
  DW_AT_name        : this
  DW_AT_decl_line   : 13
  DW_AT_type        : <ref>
  DW_AT_location    : 3 byte block: 91 a0 7f 	(DW_OP_fbreg: -96)
  DW_AT_artificial  : 1
  Abbrev Number: 12 (DW_TAG_variable)
  DW_AT_name        : c
  DW_AT_decl_line   : 14
  DW_AT_type        : <ref>
  DW_AT_location    : 3 byte block: 91 a8 7f 	(DW_OP_fbreg: -88)
  Abbrev Number: 10 (DW_TAG_subprogram)
  DW_AT_name        : Main
  DW_AT_decl_file   : 0
  DW_AT_decl_line   : 12
  DW_AT_low_pc      : 0x2ac
  DW_AT_high_pc     : 0xe
  DW_AT_frame_base  : 1 byte block: 9c 	(DW_OP_call_frame_cfa)
  DW_AT_external    : 0
  Abbrev Number: 9 (DW_TAG_formal_parameter)
  DW_AT_name        : this
  DW_AT_decl_line   : 12
  DW_AT_type        : <ref>
  DW_AT_location    : 2 byte block: 91 68 	(DW_OP_fbreg: -24)
  DW_AT_artificial  : 1
  Abbrev Number: 13 (DW_TAG_subprogram)
  DW_AT_name        : main
  DW_AT_low_pc      : 0x144
  DW_AT_high_pc     : 0x1f
  DW_AT_frame_base  : 1 byte block: 9c 	(DW_OP_call_frame_cfa)
  DW_AT_type        : <ref>
  DW_AT_external    : 1

Every function, the ones the compiler makes up included, has the same three
unwind rules: one after each instruction that sets up the frame pointer.

  $ readelf --debug-dump=frames counter.o | grep -E ' FDE |DW_CFA_(def|offset)' | sed -E 's/^[0-9a-f]+ .* FDE .*/FDE/; s/^ +//'
  DW_CFA_def_cfa: r7 (rsp) ofs 8
  DW_CFA_offset: r16 (rip) at cfa-8
  FDE
  DW_CFA_def_cfa_offset: 16
  DW_CFA_offset: r6 (rbp) at cfa-16
  DW_CFA_def_cfa_register: r6 (rbp)
  FDE
  DW_CFA_def_cfa_offset: 16
  DW_CFA_offset: r6 (rbp) at cfa-16
  DW_CFA_def_cfa_register: r6 (rbp)
  FDE
  DW_CFA_def_cfa_offset: 16
  DW_CFA_offset: r6 (rbp) at cfa-16
  DW_CFA_def_cfa_register: r6 (rbp)
  FDE
  DW_CFA_def_cfa_offset: 16
  DW_CFA_offset: r6 (rbp) at cfa-16
  DW_CFA_def_cfa_register: r6 (rbp)
  FDE
  DW_CFA_def_cfa_offset: 16
  DW_CFA_offset: r6 (rbp) at cfa-16
  DW_CFA_def_cfa_register: r6 (rbp)
  FDE
  DW_CFA_def_cfa_offset: 16
  DW_CFA_offset: r6 (rbp) at cfa-16
  DW_CFA_def_cfa_register: r6 (rbp)
