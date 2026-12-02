use std::arch::global_asm;
use std::time::Instant;

// Cargo links the pinned runtime and its platform dependencies. The local
// runtime build and the entry point use the ABI emitted by the two compilers.
#[used]
static LINK_RUNTIME: extern "sysv64" fn() = lo_runtime::lo_runtime_init;
global_asm!(include_str!(env!("LIVEOAK_BENCH_ASM")), options(raw));

extern "sysv64" {
    fn lo_bench_entry() -> i32;
}

// The native backend emits stderr adapters even for programs without I/O.
// As in the Wasm harness, an unexpected host I/O call invalidates the run.
#[no_mangle]
pub extern "sysv64" fn lo_bench_unexpected_io() -> ! {
    eprintln!("unexpected stderr I/O during generator benchmark");
    std::process::exit(1)
}

fn main() {
    let mut args = std::env::args().skip(1);
    let warmups: usize = args.next().expect("warmup count").parse().unwrap();
    let samples: usize = args.next().expect("sample count").parse().unwrap();
    for _ in 0..warmups {
        unsafe { lo_bench_entry() };
    }
    for _ in 0..samples {
        let start = Instant::now();
        let checksum = unsafe { lo_bench_entry() };
        let ns = start.elapsed().as_nanos();
        println!("{{\"ns\":{},\"checksum\":{}}}", ns, checksum);
    }
}
